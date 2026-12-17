#include "store.h"

#include <cstdio>
#include <cstring>

namespace {

void SetErr(std::string* err, sqlite3* db, const char* what) {
  if (!err) return;
  *err = what;
  if (db) {
    *err += ": ";
    *err += sqlite3_errmsg(db);
  }
}

bool Exec(sqlite3* db, const char* sql, std::string* err) {
  char* msg = nullptr;
  if (sqlite3_exec(db, sql, nullptr, nullptr, &msg) != SQLITE_OK) {
    if (err) {
      *err = sql ? sql : "";
      *err += " -> ";
      *err += msg ? msg : "unknown";
    }
    sqlite3_free(msg);
    return false;
  }
  return true;
}

}  // namespace

FaceStore::~FaceStore() { Close(); }

bool FaceStore::Open(const std::string& path, std::string* err) {
  std::lock_guard<std::mutex> lock(mu_);
  if (db_) return true;
  const int rc = sqlite3_open_v2(
      path.c_str(), &db_,
      SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nullptr);
  if (rc != SQLITE_OK) {
    SetErr(err, db_, "打开人脸索引库失败");
    Close();
    return false;
  }
  // WAL 让读写不互相阻塞；NORMAL 在崩溃时最多丢最后一个事务，够用且快
  Exec(db_, "PRAGMA journal_mode=WAL", nullptr);
  Exec(db_, "PRAGMA synchronous=NORMAL", nullptr);
  Exec(db_, "PRAGMA temp_store=MEMORY", nullptr);
  Exec(db_, "PRAGMA cache_size=-32000", nullptr);
  return true;
}

void FaceStore::Close() {
  if (db_) {
    sqlite3_close(db_);
    db_ = nullptr;
  }
}

bool FaceStore::EnsureSchema(std::string* err) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!db_) return false;
  const char* sql = R"SQL(
CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE IF NOT EXISTS faces(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  rel_path TEXT NOT NULL,
  bbox TEXT NOT NULL DEFAULT '',
  score REAL NOT NULL DEFAULT 0,
  embedding BLOB,
  cluster_id INTEGER,
  verified INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_faces_rel ON faces(rel_path);
CREATE TABLE IF NOT EXISTS clusters(
  id INTEGER PRIMARY KEY,
  label TEXT,
  count INTEGER DEFAULT 0
);
)SQL";
  if (!Exec(db_, sql, err)) return false;
  // 旧库补列：加过 verified 之后才需要，已存在会报错，忽略即可
  Exec(db_, "ALTER TABLE faces ADD COLUMN verified INTEGER NOT NULL DEFAULT 0",
       nullptr);
  return true;
}

bool FaceStore::LoadScanned(std::unordered_set<std::string>* out,
                            std::string* err) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!db_) return false;
  sqlite3_stmt* st = nullptr;
  if (sqlite3_prepare_v2(db_, "SELECT DISTINCT rel_path FROM faces", -1, &st,
                         nullptr) != SQLITE_OK) {
    SetErr(err, db_, "读取已扫描列表失败");
    return false;
  }
  while (sqlite3_step(st) == SQLITE_ROW) {
    const unsigned char* t = sqlite3_column_text(st, 0);
    if (t) out->insert(reinterpret_cast<const char*>(t));
  }
  sqlite3_finalize(st);
  return true;
}

bool FaceStore::LoadRows(std::vector<FaceRow>* out, std::string* err) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!db_) return false;
  sqlite3_stmt* st = nullptr;
  if (sqlite3_prepare_v2(db_,
                         "SELECT id, rel_path, embedding, verified, bbox, score, COALESCE(cluster_id,-1) FROM faces ORDER BY id",
                         -1, &st, nullptr) != SQLITE_OK) {
    SetErr(err, db_, "读取人脸记录失败");
    return false;
  }
  while (sqlite3_step(st) == SQLITE_ROW) {
    FaceRow r;
    r.id = sqlite3_column_int64(st, 0);
    const unsigned char* t = sqlite3_column_text(st, 1);
    if (t) r.rel_path = reinterpret_cast<const char*>(t);
    r.verified = sqlite3_column_int(st, 3) != 0;
    if (const unsigned char* bb = sqlite3_column_text(st, 4))
      r.bbox = reinterpret_cast<const char*>(bb);
    r.score = static_cast<float>(sqlite3_column_double(st, 5));
    r.cluster_id = sqlite3_column_int(st, 6);
    const void* blob = sqlite3_column_blob(st, 2);
    const int bytes = sqlite3_column_bytes(st, 2);
    if (blob && bytes == kEmbDim * static_cast<int>(sizeof(float))) {
      r.emb.resize(kEmbDim);
      memcpy(r.emb.data(), blob, bytes);
    }
    out->push_back(std::move(r));
  }
  sqlite3_finalize(st);
  return true;
}

bool FaceStore::ExecSql(const char* sql, std::string* err) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!db_ || !sql) return false;
  char* msg = nullptr;
  if (sqlite3_exec(db_, sql, nullptr, nullptr, &msg) != SQLITE_OK) {
    if (err) *err = msg ? msg : "执行 SQL 失败";
    if (msg) sqlite3_free(msg);
    return false;
  }
  return true;
}

bool FaceStore::InsertBatch(const std::vector<PendingFace>& items,
                            std::vector<int64_t>* ids, std::string* err) {
  if (items.empty()) return true;
  std::lock_guard<std::mutex> lock(mu_);
  if (!db_) return false;
  if (!Exec(db_, "BEGIN IMMEDIATE", err)) return false;

  sqlite3_stmt* st = nullptr;
  if (sqlite3_prepare_v2(
          db_,
          "INSERT INTO faces(rel_path, bbox, score, embedding, verified) VALUES(?,?,?,?,?)",
          -1, &st, nullptr) != SQLITE_OK) {
    SetErr(err, db_, "准备写入语句失败");
    Exec(db_, "ROLLBACK", nullptr);
    return false;
  }
  for (const auto& it : items) {
    sqlite3_bind_text(st, 1, it.rel_path.c_str(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(st, 2, it.bbox.c_str(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_double(st, 3, it.score);
    sqlite3_bind_int(st, 5, it.verified ? 1 : 0);
    if (it.emb.empty()) {
      sqlite3_bind_null(st, 4);
    } else {
      sqlite3_bind_blob(st, 4, it.emb.data(),
                        static_cast<int>(it.emb.size() * sizeof(float)),
                        SQLITE_TRANSIENT);
    }
    if (sqlite3_step(st) != SQLITE_DONE) {
      SetErr(err, db_, "写入人脸失败");
      sqlite3_finalize(st);
      Exec(db_, "ROLLBACK", nullptr);
      return false;
    }
    if (ids) ids->push_back(sqlite3_last_insert_rowid(db_));
    sqlite3_reset(st);
    sqlite3_clear_bindings(st);
  }
  sqlite3_finalize(st);
  return Exec(db_, "COMMIT", err);
}

bool FaceStore::ApplyClusters(
    const std::vector<std::pair<int64_t, int>>& updates, std::string* err) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!db_) return false;
  if (!Exec(db_, "BEGIN IMMEDIATE", err)) return false;
  if (!Exec(db_, "DELETE FROM clusters", err)) {
    Exec(db_, "ROLLBACK", nullptr);
    return false;
  }
  // 先把上一轮的归属清空：否则这次被判为“不参与认人”的脸会留在旧簇里
  if (!Exec(db_, "UPDATE faces SET cluster_id=NULL", err)) {
    Exec(db_, "ROLLBACK", nullptr);
    return false;
  }

  // 每个人物的人数
  std::vector<std::pair<int, int>> counts;
  for (const auto& u : updates) {
    if (u.second < 0) continue;
    bool found = false;
    for (auto& c : counts) {
      if (c.first == u.second) {
        c.second++;
        found = true;
        break;
      }
    }
    if (!found) counts.emplace_back(u.second, 1);
  }

  sqlite3_stmt* ins = nullptr;
  sqlite3_prepare_v2(db_, "INSERT INTO clusters(id,label,count) VALUES(?,?,?)",
                     -1, &ins, nullptr);
  for (const auto& c : counts) {
    sqlite3_bind_int(ins, 1, c.first);
    char label[64];
    snprintf(label, sizeof(label), "人物 %d (%d 张)", c.first + 1, c.second);
    sqlite3_bind_text(ins, 2, label, -1, SQLITE_TRANSIENT);
    sqlite3_bind_int(ins, 3, c.second);
    if (sqlite3_step(ins) != SQLITE_DONE) break;
    sqlite3_reset(ins);
  }
  sqlite3_finalize(ins);

  sqlite3_stmt* up = nullptr;
  if (sqlite3_prepare_v2(db_, "UPDATE faces SET cluster_id=? WHERE id=?", -1, &up,
                         nullptr) != SQLITE_OK) {
    SetErr(err, db_, "准备更新聚类失败");
    Exec(db_, "ROLLBACK", nullptr);
    return false;
  }
  for (const auto& u : updates) {
    if (u.second < 0) {
      sqlite3_bind_null(up, 1);
    } else {
      sqlite3_bind_int(up, 1, u.second);
    }
    sqlite3_bind_int64(up, 2, u.first);
    sqlite3_step(up);
    sqlite3_reset(up);
  }
  sqlite3_finalize(up);
  return Exec(db_, "COMMIT", err);
}

int64_t FaceStore::CountFaces(std::string* err) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!db_) return -1;
  sqlite3_stmt* st = nullptr;
  if (sqlite3_prepare_v2(
          db_, "SELECT COUNT(*) FROM faces WHERE length(embedding)>0", -1, &st,
          nullptr) != SQLITE_OK) {
    SetErr(err, db_, "统计失败");
    return -1;
  }
  int64_t n = 0;
  if (sqlite3_step(st) == SQLITE_ROW) n = sqlite3_column_int64(st, 0);
  sqlite3_finalize(st);
  return n;
}

bool FaceStore::ReadMeta(const char* key, std::string* value) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!db_) return false;
  sqlite3_stmt* st = nullptr;
  if (sqlite3_prepare_v2(db_, "SELECT value FROM meta WHERE key=?", -1, &st,
                         nullptr) != SQLITE_OK) {
    return false;
  }
  sqlite3_bind_text(st, 1, key, -1, SQLITE_TRANSIENT);
  bool ok = false;
  if (sqlite3_step(st) == SQLITE_ROW) {
    const unsigned char* t = sqlite3_column_text(st, 0);
    if (t) {
      *value = reinterpret_cast<const char*>(t);
      ok = true;
    }
  }
  sqlite3_finalize(st);
  return ok;
}

bool FaceStore::WriteMeta(const char* key, const std::string& value) {
  std::lock_guard<std::mutex> lock(mu_);
  if (!db_) return false;
  sqlite3_stmt* st = nullptr;
  if (sqlite3_prepare_v2(db_,
                         "INSERT INTO meta(key,value) VALUES(?,?) "
                         "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                         -1, &st, nullptr) != SQLITE_OK) {
    return false;
  }
  sqlite3_bind_text(st, 1, key, -1, SQLITE_TRANSIENT);
  sqlite3_bind_text(st, 2, value.c_str(), -1, SQLITE_TRANSIENT);
  const bool ok = sqlite3_step(st) == SQLITE_DONE;
  sqlite3_finalize(st);
  return ok;
}
