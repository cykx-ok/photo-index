#include "photocore.h"

#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <unordered_set>
#include <vector>

#include "cluster.h"
#include "dhash.h"
#include "face.h"
#include "image.h"
#include "ocr.h"
#include "pool.h"
#include "store.h"

#include <unordered_map>

namespace fs = std::filesystem;

// 检测阈值 0.6：实测 250 张真实照片，显著人脸召回 96%、背景小脸 74%；
// 调到 0.85 时分别掉到 88% 和 40%（人脸页会明显缺人）。宁多勿漏。
static constexpr float kFaceScore = 0.6f;

// 聚类相似度阈值。0.796 是旧 ArcFace 调的；SFace 的特征分布更松，
// 用 0.796 只会有 20% 的脸入组（人物页严重漏人），实测放到 0.70 纯度依然很好。
inline float EnvFloat(const char* name, float dflt, float lo, float hi) {
  if (const char* e = getenv(name)) {
    const float v = static_cast<float>(atof(e));
    if (v > lo && v < hi) return v;
  }
  return dflt;
}

inline float ClusterSim() { return EnvFloat("PHOTOCORE_CLUSTER_SIM", 0.70f, 0.3f, 0.99f); }

// 平均链接的“距离”阈值（1 - 余弦相似度）：0.865 = 相似度 0.135 以上就合并。
// ArcFace R50 在真实相册里同一人跨年份 / 发型 / 角度差异很大（同人不同时期平均
// 相似度只有 0.5 上下，还会按时期碎成好几簇），0.45/0.55 会把人拆成多“位”。
// 在 18,893 张真实相册上逐档实测（top1/top2）：
//   0.55 → 1185 / 349，0.83 → 1418 / 482，0.865 → 1608 / 486，0.88 → 1655 / 501，
//   0.90 → 1847 / 529，0.95 → 2209 / 593（人物总数掉到 41，开始乱并）。
// 0.865 最贴近人工核对的人数分布（约 1600 / 600），再往上第二个人涨得慢、其他人先被并。
// PHOTOCORE_CLUSTER_CUT 可临时改。
inline float ClusterCut() { return EnvFloat("PHOTOCORE_CLUSTER_CUT", 0.865f, 0.1f, 1.2f); }

// 余量扩张：没进种子的人，至少要有这么像才归队。
inline float ClusterExpand() { return EnvFloat("PHOTOCORE_CLUSTER_EXPAND", 0.50f, 0.2f, 0.95f); }

// 归队还要求“比第二像的簇高出这个余量”，防止两个人各占一半的脸被乱分。
inline float ClusterMargin() { return EnvFloat("PHOTOCORE_CLUSTER_MARGIN", 0.10f, 0.0f, 0.5f); }

// 人脸 ONNX 会话的 intra 线程数：并发度与单次推理线程数的乘积应贴着物理核数。
inline int FaceIntra() {
  static int v = [] {
    const char* e = getenv("PHOTOCORE_FACE_INTRA");
    int x = e ? atoi(e) : 1;
    return x < 1 ? 1 : (x > 8 ? 8 : x);
  }();
  return v;
}

struct pc_ctx {
  std::string model_dir;
  int threads = 4;
  std::atomic<bool> stop{false};
  std::mutex engine_mu;
  std::unique_ptr<FaceEngine> engine;
  std::string engine_err;
};

namespace {

bool IsImage(const fs::path& p) {
  std::string e = p.extension().string();
  std::transform(e.begin(), e.end(), e.begin(), ::tolower);
  static const std::set<std::string> ok = {
      ".jpg", ".jpeg", ".png", ".heic", ".heif",
      ".webp", ".bmp", ".tif", ".tiff"};
  return ok.count(e) > 0;
}

// 截图判定：按路径和小写文件名匹配，覆盖 iOS/Android/Windows 常见命名。
bool IsScreenshotPath(const std::string& rel) {
  std::string s = rel;
  std::transform(s.begin(), s.end(), s.begin(), ::tolower);
  static const char* kMarks[] = {"screenshot", "screen shot", "screencapture",
                                 "截图", "截屏", "屏幕快照"};
  for (const char* m : kMarks) {
    if (s.find(m) != std::string::npos) return true;
  }
  return false;
}

void EscapeJson(const std::string& in, std::string* out) {
  out->push_back('"');
  for (unsigned char c : in) {
    switch (c) {
      case '"': *out += "\\\""; break;
      case '\\': *out += "\\\\"; break;
      case '\n': *out += "\\n"; break;
      case '\r': *out += "\\r"; break;
      case '\t': *out += "\\t"; break;
      default:
        if (c < 0x20) {
          char buf[8];
          snprintf(buf, sizeof(buf), "\\u%04x", c);
          *out += buf;
        } else {
          out->push_back(static_cast<char>(c));
        }
    }
  }
  out->push_back('"');
}

struct ClusterView {
  int id = 0;
  int faces = 0;
  std::vector<std::string> files;  // 绝对路径，去重
  std::string cover;               // 裁出来的头像 JPEG 绝对路径（可能为空）
};

// 把 labels 整理成“人物 → 照片”的视图，并写出 JSON。
// 少于 minPhotos 张照片的不单列，放进 others（路人、误检、截图表情）。
bool ExportJson(const std::string& out_path, const std::string& root,
                const std::vector<FaceRow>& rows, const std::vector<int>& labels,
                const ClusterOutput& stats, int min_photos, int* out_people,
                int* out_faces) {
  std::map<int, std::set<std::string>> grouped;
  for (size_t i = 0; i < rows.size() && i < labels.size(); ++i) {
    if (labels[i] < 0) continue;
    grouped[labels[i]].insert(root + "/" + rows[i].rel_path);
  }

  std::vector<ClusterView> clusters;
  std::vector<std::string> others;
  for (auto& kv : grouped) {
    if (static_cast<int>(kv.second.size()) < min_photos) {
      others.insert(others.end(), kv.second.begin(), kv.second.end());
      continue;
    }
    ClusterView v;
    v.id = kv.first;
    v.files.assign(kv.second.begin(), kv.second.end());
    // count = 该人物的所有人脸数
    for (size_t i = 0; i < rows.size() && i < labels.size(); ++i) {
      if (labels[i] == kv.first) v.faces++;
    }
    clusters.push_back(std::move(v));
  }
  std::sort(clusters.begin(), clusters.end(), [](const ClusterView& a,
                                                 const ClusterView& b) {
    if (a.files.size() != b.files.size()) return a.files.size() > b.files.size();
    return a.faces > b.faces;
  });

  // ---- 封面：每簇挑“检测分 × 人脸边长”最大的一张脸，按脸裁成 256 头像 ----
  // 用整张照片缩略图当封面会出现“被子/路灯当人脸”的观感，裁到脸就干净了。
  std::map<int, size_t> best_of;
  std::map<int, double> best_q;
  // 同一张照片里还有几张脸：合影当封面会裁出半张别人的脸，优先用单人照
  std::map<std::string, int> faces_per_photo;
  for (const auto& r : rows) faces_per_photo[r.rel_path]++;
  for (size_t i = 0; i < rows.size() && i < labels.size(); ++i) {
    const int lb = labels[i];
    if (lb < 0) continue;
    float bx = 0, by = 0, bw = 0, bh = 0;
    sscanf(rows[i].bbox.c_str(), "%f,%f,%f,%f", &bx, &by, &bw, &bh);
    double q = rows[i].score * std::sqrt(std::max(1.f, bw * bh));
    q /= faces_per_photo[rows[i].rel_path];  // 单人照加权，合影降权
    auto it = best_q.find(lb);
    if (it == best_q.end() || q > it->second) {
      best_q[lb] = q;
      best_of[lb] = i;
    }
  }
  std::string cover_dir;
  {
    fs::path op(out_path);
    cover_dir = (op.parent_path() / "face_covers").string();
    std::error_code cec;
    fs::create_directories(cover_dir, cec);
  }
  // 封面文件名带上“最佳脸”的 id：同一个人封面更新时换新文件名，
  // Flutter 端按路径缓存图片，换名才能保证头像立刻跟着换，不会停在旧脸上。
  std::set<std::string> keep_covers;
  for (auto& c : clusters) {
    auto bi = best_of.find(c.id);
    if (bi == best_of.end()) continue;
    const FaceRow& row = rows[bi->second];
    float bx = 0, by = 0, bw = 0, bh = 0;
    if (sscanf(row.bbox.c_str(), "%f,%f,%f,%f", &bx, &by, &bw, &bh) != 4) continue;
    ImageBuf img;
    if (!pc_decode_bgra((root + "/" + row.rel_path).c_str(), 1280, &img)) continue;
    // 略微上移：头比检测框高，多留一点头发，少留肩膀
    const float cx = bx + bw * 0.5f;
    const float cy = by + bh * 0.42f;
    const float side = std::max(bw, bh) * 1.85f;
    const std::string dst = cover_dir + "/c" + std::to_string(c.id) + "-" +
                            std::to_string(row.id) + ".jpg";
    if (pc_portrait_jpeg(img, cx, cy, side, 256, dst.c_str(), 0.86f)) {
      c.cover = dst;
      keep_covers.insert(dst);
    }
  }
  // 上一轮留下、这一轮不再引用的旧头像（编号改名或封面换脸后的残留）。
  // 先记下来，等新 faces.json 原子替换之后再删：界面此刻可能还在按旧 JSON 显示，
  // 提前删会让旧头像短暂消失再换成新图。
  std::vector<fs::path> stale_covers;
  {
    std::error_code lec;
    for (fs::directory_iterator dit(cover_dir, lec), dend; !lec && dit != dend;
         dit.increment(lec)) {
      std::error_code fec;
      if (!dit->is_regular_file(fec)) continue;
      const fs::path fp = dit->path();
      const std::string name = fp.filename().string();
      if (name.empty() || name[0] != 'c' || fp.extension() != ".jpg") continue;
      if (!keep_covers.count(fp.string())) stale_covers.push_back(fp);
    }
  }

  std::string js;
  js.reserve(1 << 20);
  js += "{\"model\":\"arcface\",\"stats\":{\"faces\":";
  js += std::to_string(stats.clustered);
  js += ",\"clusters\":";
  js += std::to_string(clusters.size());
  js += ",\"noise\":";
  js += std::to_string(stats.noise);
  js += ",\"clustered\":";
  js += std::to_string(stats.clustered);
  size_t photoTotal = 0;
  for (auto& c : clusters) photoTotal += c.files.size();
  js += ",\"photos\":";
  js += std::to_string(photoTotal);
  js += ",\"others\":";
  js += std::to_string(others.size());
  js += "},\"clusters\":[";
  bool first = true;
  for (auto& c : clusters) {
    if (!first) js += ",";
    first = false;
    js += "{\"id\":";
    js += std::to_string(c.id);
    js += ",\"count\":";
    js += std::to_string(c.faces);
    js += ",\"photoCount\":";
    js += std::to_string(c.files.size());
    if (!c.cover.empty()) {
      js += ",\"cover\":";
      EscapeJson(c.cover, &js);
    }
    js += ",\"files\":[";
    for (size_t i = 0; i < c.files.size(); ++i) {
      if (i) js += ",";
      EscapeJson(c.files[i], &js);
    }
    js += "]}";
  }
  js += "],\"others\":[";
  for (size_t i = 0; i < others.size(); ++i) {
    if (i) js += ",";
    EscapeJson(others[i], &js);
  }
  js += "]}";

  const std::string tmp = out_path + ".tmp";
  {
    std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
    if (!f) return false;
    f.write(js.data(), static_cast<std::streamsize>(js.size()));
    if (!f.good()) return false;
  }
  std::error_code ec;
  fs::rename(tmp, out_path, ec);
  if (ec) {
    fs::remove(out_path, ec);
    ec.clear();
    fs::rename(tmp, out_path, ec);
    if (ec) return false;
  }
  for (const auto& stale : stale_covers) {
    std::error_code rec;
    fs::remove(stale, rec);
  }
  if (out_people) *out_people = static_cast<int>(clusters.size());
  if (out_faces) *out_faces = stats.clustered;
  return true;
}

// 每次重新聚类，簇的内部编号都可能整体换位（谁先谁后由聚类过程决定）。
// 用上一轮每张脸所属的簇号给新簇“认祖归宗”：重叠最多的旧簇沿用原编号，
// 新出现的簇才分配新号。分析过程中人物编号、头像、名字、隐藏设置就不会串到别人身上。
std::vector<int> StabilizeClusterIds(const std::vector<int>& labels,
                                     const std::vector<int>& prev,
                                     int* next_id) {
  std::map<int, std::vector<int>> members;
  for (size_t i = 0; i < labels.size(); ++i) {
    if (labels[i] >= 0) members[labels[i]].push_back(static_cast<int>(i));
  }
  std::vector<int> order;
  order.reserve(members.size());
  for (auto& kv : members) order.push_back(kv.first);
  std::sort(order.begin(), order.end(), [&](int a, int b) {
    return members[a].size() > members[b].size();
  });
  std::set<int> used;
  std::map<int, int> remap;
  for (int lb : order) {
    const auto& idx = members[lb];
    std::map<int, int> votes;
    for (int i : idx) {
      if (i < static_cast<int>(prev.size()) && prev[i] >= 0) votes[prev[i]]++;
    }
    int best_id = -1, best_votes = 0;
    for (auto& kv : votes) {
      if (used.count(kv.first)) continue;
      if (kv.second > best_votes) {
        best_votes = kv.second;
        best_id = kv.first;
      }
    }
    if (best_id < 0) {
      best_id = (*next_id)++;
    } else if (best_id >= *next_id) {
      *next_id = best_id + 1;
    }
    used.insert(best_id);
    remap[lb] = best_id;
  }
  std::vector<int> out(labels.size(), -1);
  for (size_t i = 0; i < labels.size(); ++i) {
    auto it = remap.find(labels[i]);
    if (it != remap.end()) out[i] = it->second;
  }
  return out;
}

// 归并 + 导出；rows 需要是“有人脸”的记录
ClusterOutput ClusterAndExport(const std::vector<FaceRow>& rows,
                               const std::vector<int>& existing, float min_sim,
                               const std::string& root, const std::string& out,
                               int min_photos, int* people, int* faces,
                               int* next_cluster_id) {
  ClusterParams p;
  p.n = static_cast<int>(rows.size());
  p.dim = FaceEngine::kDim;
  p.min_sim = min_sim;
  p.min_size = 3;
  p.cut = ClusterCut();          // 平均链接距离阈值（1 - 相似度）
  p.expand_thr = ClusterExpand();
  p.expand_margin = ClusterMargin();
  p.max_seed = 8000;

  std::vector<float> flat(static_cast<size_t>(p.n) * p.dim);
  std::vector<float> quality(static_cast<size_t>(p.n), 1.f);
  for (int i = 0; i < p.n; ++i) {
    std::copy(rows[i].emb.begin(), rows[i].emb.end(),
              flat.begin() + static_cast<size_t>(i) * p.dim);
    // 质量分：检测分数 × 人脸边长（1280 解码空间），让清晰大脸决定“有哪几个人”
    float bx = 0, by = 0, bw = 0, bh = 0;
    sscanf(rows[i].bbox.c_str(), "%f,%f,%f,%f", &bx, &by, &bw, &bh);
    quality[i] = rows[i].score * std::sqrt(std::max(1.f, bw * bh));
  }
  p.quality = quality.data();

  // 每张脸所属照片编号（同一张照片里的脸不能同簇）
  std::unordered_map<std::string, int> photo_ids;
  std::vector<int> face_photo(static_cast<size_t>(p.n), -1);
  for (int i = 0; i < p.n; ++i) {
    auto it = photo_ids.find(rows[i].rel_path);
    if (it == photo_ids.end()) {
      const int id = static_cast<int>(photo_ids.size());
      photo_ids.emplace(rows[i].rel_path, id);
      face_photo[i] = id;
    } else {
      face_photo[i] = it->second;
    }
  }
  p.photo_id = nullptr;  // 同图约束会误伤正常人物，改用“人脸过多的图整张不认人”
  (void)face_photo;
  ClusterOutput res = pc_cluster(flat.data(), existing, p);
  res.labels = StabilizeClusterIds(res.labels, existing, next_cluster_id);
  ExportJson(out, root, rows, res.labels, res, min_photos, people, faces);
  return res;
}

}  // namespace

const char* pc_version(void) { return "PhotoCore 1.1 (YuNet+ArcFace512)"; }

pc_ctx* pc_create(const char* model_dir, int threads, char* err, size_t err_len) {
  auto* ctx = new pc_ctx();
  if (model_dir && *model_dir) {
    ctx->model_dir = model_dir;
  } else {
    ctx->model_dir = "models";
  }
  int n = threads;
  // 线程数优先级：显式参数 > PHOTOCORE_THREADS > 自动（核数 - 1）。
  // 手机上核数少、还会发热降频，所以这个值必须能随时被上层改小。
  if (n <= 0) {
    if (const char* e = getenv("PHOTOCORE_THREADS")) n = atoi(e);
  }
  if (n <= 0) n = static_cast<int>(std::thread::hardware_concurrency()) - 1;
  if (n < 1) n = 1;
  if (n > 32) n = 32;
  ctx->threads = n;
  (void)err;
  (void)err_len;
  return ctx;
}

void pc_destroy(pc_ctx* ctx) { delete ctx; }

void pc_set_threads(pc_ctx* ctx, int threads) {
  if (!ctx) return;
  int n = threads;
  if (n <= 0) n = static_cast<int>(std::thread::hardware_concurrency()) - 1;
  if (n < 1) n = 1;
  if (n > 32) n = 32;
  ctx->threads = n;
}

void pc_face_stop(pc_ctx* ctx) {
  if (ctx) ctx->stop.store(true, std::memory_order_relaxed);
}

int pc_hash_one(pc_ctx* ctx, const char* path, unsigned long long* out) {
  if (!ctx || !path || !out) return 0;
  uint64_t h = 0;
  if (!pc_dhash_file(path, &h)) return 0;
  *out = h;
  return 1;
}

int pc_hash_many(pc_ctx* ctx, const char** paths, int n, unsigned long long* out,
                 pc_progress_cb cb, void* user) {
  if (!ctx || n <= 0) return 0;
  std::atomic<int> done{0};
  std::atomic<int> ok{0};
  pc_parallel_for(n, ctx->threads, [&](int i) {
    uint64_t h = 0;
    if (pc_dhash_file(paths[i], &h)) {
      out[i] = h;
      ok.fetch_add(1, std::memory_order_relaxed);
    }
    const int d = done.fetch_add(1, std::memory_order_relaxed) + 1;
    if (cb && (d % 20 == 0 || d == n)) cb(user, "hash", d, n, paths[i]);
  });
  return ok.load();
}

int pc_thumbnail_gray(pc_ctx* ctx, const char* path, int w, int h,
                      unsigned char** out) {
  if (!ctx || !path || !out || w <= 0 || h <= 0) return 0;
  ImageBuf img;
  if (!pc_decode_bgra(path, std::max(w, h) * 2, &img)) return 0;
  std::vector<uint8_t> scaled;
  if (!pc_scale_bgra(img, w, h, &scaled)) return 0;

  auto* gray = static_cast<unsigned char*>(malloc(static_cast<size_t>(w) * h));
  if (!gray) return 0;
  for (int i = 0; i < w * h; ++i) {
    const uint8_t b = scaled[i * 4], g = scaled[i * 4 + 1], r = scaled[i * 4 + 2];
    gray[i] = static_cast<unsigned char>((29 * b + 150 * g + 77 * r) >> 8);
  }
  *out = gray;
  return 1;
}

int pc_thumb_file_meta(pc_ctx* ctx, const char* src, const char* dst, int max_px,
                      double* duration_sec) {
  if (duration_sec) *duration_sec = 0;
  if (!ctx || !src || !dst) return 0;
  if (max_px < 64 || max_px > 1024) max_px = 480;
  if (pc_is_video_path(src)) {
    return pc_video_frame_jpeg(src, dst, max_px, 0.82f, duration_sec) ? 1 : 0;
  }
  return pc_thumbnail_jpeg(src, dst, max_px, 0.82f) ? 1 : 0;
}

int pc_thumb_file(pc_ctx* ctx, const char* src, const char* dst, int max_px) {
  return pc_thumb_file_meta(ctx, src, dst, max_px, nullptr);
}

const char* pc_ocr_one(pc_ctx* ctx, const char* path, int fast) {
  if (!ctx || !path) return nullptr;
  const std::string t = pc_ocr_path(path, fast != 0);
  return strdup(t.c_str());
}

void pc_free(const char* p) { free(const_cast<char*>(p)); }

double pc_cosine(const float* a, const float* b, int dim) {
  double s = 0;
  for (int i = 0; i < dim; ++i) s += static_cast<double>(a[i]) * b[i];
  return s;
}

int pc_detect_one(pc_ctx* ctx, const char* path, float* boxes, int max_faces) {
  if (!ctx || !path || !boxes || max_faces <= 0) return 0;
  {
    std::lock_guard<std::mutex> lock(ctx->engine_mu);
    if (!ctx->engine) {
      ctx->engine = std::make_unique<FaceEngine>(ctx->model_dir, FaceIntra(), &ctx->engine_err);
      if (!ctx->engine->ok()) return -2;
    }
  }
  ImageBuf img;
  if (!pc_decode_bgra(path, 1280, &img)) return -1;
  auto found = ctx->engine->Detect(img, kFaceScore);
  int n = 0;
  for (const auto& b : found) {
    if (n >= max_faces) break;
    boxes[n * 5 + 0] = b.x;
    boxes[n * 5 + 1] = b.y;
    boxes[n * 5 + 2] = b.w;
    boxes[n * 5 + 3] = b.h;
    boxes[n * 5 + 4] = b.score;
    ++n;
  }
  return n;
}

// ---------------------------------------------------------------------------
// 基准测试
// ---------------------------------------------------------------------------

double pc_face_bench(pc_ctx* ctx, const char* root, int n, int* faces,
                     char* err, size_t err_len) {
  if (!ctx || !root || n <= 0) return -1;
  {
    std::lock_guard<std::mutex> lock(ctx->engine_mu);
    if (!ctx->engine) {
      ctx->engine = std::make_unique<FaceEngine>(ctx->model_dir, FaceIntra(), &ctx->engine_err);
      if (!ctx->engine->ok()) {
        if (err && err_len) snprintf(err, err_len, "%s", ctx->engine_err.c_str());
        return -1;
      }
    }
  }
  std::vector<fs::path> files;
  std::error_code ec;
  fs::recursive_directory_iterator it(root, fs::directory_options::skip_permission_denied, ec), end;
  for (; it != end && static_cast<int>(files.size()) < n; it.increment(ec)) {
    if (ec) break;
    if (!it->is_regular_file(ec) || !IsImage(it->path())) continue;
    files.push_back(it->path());
  }
  if (files.empty()) return -1;

  const bool detOnly = getenv("PHOTOCORE_BENCH_DETECT_ONLY") &&
                       strcmp(getenv("PHOTOCORE_BENCH_DETECT_ONLY"), "1") == 0;
  const auto t0 = std::chrono::steady_clock::now();
  std::atomic<int> faceCount{0};
  pc_parallel_for(static_cast<int>(files.size()), ctx->threads, [&](int i) {
    ImageBuf img;
    if (!pc_decode_bgra(files[i].c_str(), 1280, &img)) return;
    auto boxes = ctx->engine->Detect(img, kFaceScore);
    if (detOnly) {
      faceCount.fetch_add(static_cast<int>(boxes.size()));
      return;
    }
    std::vector<float> emb;
    for (const auto& b : boxes) {
      if (ctx->engine->Embed(img, b, &emb)) faceCount.fetch_add(1);
    }
  });
  const double ms = std::chrono::duration<double, std::milli>(
                        std::chrono::steady_clock::now() - t0).count();
  if (faces) *faces = faceCount.load();
  return ms / files.size();
}

// ---------------------------------------------------------------------------
// 人脸扫描
// ---------------------------------------------------------------------------

int pc_face_scan(pc_ctx* ctx, const char* root, const char* db,
                 const char* out_json, pc_progress_cb prog,
                 pc_partial_cb partial, void* user, int* out_people,
                 int* out_faces, char* err, size_t err_len) {
  auto Fail = [&](const std::string& m, int code) {
    if (err && err_len) snprintf(err, err_len, "%s", m.c_str());
    return code;
  };
  if (!ctx || !root || !db || !out_json) return Fail("参数为空", -1);
  ctx->stop.store(false);

  for (const char* path : {db, out_json}) {
    const auto parent = fs::path(path).parent_path();
    if (parent.empty()) continue;
    std::error_code dir_error;
    fs::create_directories(parent, dir_error);
    if (dir_error) {
      return Fail(std::string("无法创建人脸索引目录：") + parent.string() +
                      "（" + dir_error.message() + "）", -1);
    }
  }

  FaceStore store;
  std::string e;
  if (!store.Open(db, &e)) return Fail(e, -1);
  if (!store.EnsureSchema(&e)) return Fail(e, -1);

  // 迁移一：换模型后旧维度（SFace 128 维）的特征全作废，连行一起删掉，
  // 这样 LoadScanned 不会把它们当成“已分析过”，照片会被重新扫一遍。
  {
    std::string ierr;
    store.ExecSql("DELETE FROM faces WHERE length(embedding) NOT IN (0, 2048)",
                  &ierr);
  }

  // 迁移二：单张照片人脸数 > 6 的（榜单、人物墙、海报）一律不参与认人。
  // 幂等，每次扫描开头跑一遍，老库也能自动修正。必须在 LoadRows 之前执行。
  {
    std::string ierr;
    store.ExecSql(
        "UPDATE faces SET verified=0, cluster_id=NULL WHERE rel_path IN ("
        "SELECT rel_path FROM faces GROUP BY rel_path HAVING COUNT(*)>6) AND verified=1",
        &ierr);
  }

  std::unordered_set<std::string> scanned;
  if (!store.LoadScanned(&scanned, &e)) return Fail(e, -1);

  std::vector<FaceRow> loaded;
  if (!store.LoadRows(&loaded, &e)) return Fail(e, -1);

  // 内存里的“有人脸”记录，供增量聚类使用
  std::mutex rows_mu;
  std::vector<FaceRow> rows;
  std::vector<int> row_cluster_ids;  // 与 rows 平行：每张脸上一次导出的稳定簇号
  rows.reserve(loaded.size());
  row_cluster_ids.reserve(loaded.size());
  int next_cluster_id = 1;
  for (auto& r : loaded) {
    // 聚类只吃复核通过的脸：被 Vision 否掉的（马桶、饭碗、抱枕）留档但不参与认人
    if (r.emb.empty() || !r.verified) continue;
    if (r.cluster_id >= next_cluster_id) next_cluster_id = r.cluster_id + 1;
    rows.push_back(r);
    row_cluster_ids.push_back(r.cluster_id);
  }

  // 列目录
  std::vector<fs::path> todo;
  todo.reserve(1024);
  std::error_code ec;
  fs::recursive_directory_iterator it(root, fs::directory_options::skip_permission_denied, ec), end;
  if (ec) return Fail(std::string("无法读取照片目录：") + root, -1);
  size_t candidates = 0;
  for (; it != end; it.increment(ec)) {
    if (ec) break;
    const fs::path& p = it->path();
    const std::string name = p.filename().string();
    if (!name.empty() && name[0] == '.') continue;
    if (!it->is_regular_file(ec) || !IsImage(p)) continue;
    ++candidates;
    const std::string rel = fs::relative(p, root, ec).generic_string();
    if (ec || rel.empty()) continue;
    if (scanned.count(rel)) continue;
    // 截图不参与人脸分析：里面多是表情包、游戏立绘、聊天头像，
    // 聚类起来会挤掉真正的人物（实测最大“人物”就是一个 98 次的表情包）。
    if (IsScreenshotPath(rel)) continue;
    todo.push_back(p);
  }

  // 最新的照片先分析
  std::sort(todo.begin(), todo.end(), [](const fs::path& a, const fs::path& b) {
    std::error_code e1, e2;
    auto ta = fs::last_write_time(a, e1);
    auto tb = fs::last_write_time(b, e2);
    if (e1 || e2) return a.string() < b.string();
    return ta > tb;
  });

  // 模型懒加载：只做哈希/OCR 的调用方不该为 300MB 内存买单
  {
    std::lock_guard<std::mutex> lock(ctx->engine_mu);
    if (!ctx->engine) {
      ctx->engine = std::make_unique<FaceEngine>(ctx->model_dir, FaceIntra(), &ctx->engine_err);
      if (!ctx->engine->ok()) {
        return Fail("人脸模型加载失败：" + ctx->engine_err, -2);
      }
    }
  }

  const int total = static_cast<int>(candidates);
  const int skipped = total - static_cast<int>(todo.size());
  std::atomic<int> processed{0};
  if (prog) prog(user, "face", skipped, total, nullptr);

  std::mutex out_mu;      // 串行化输出与 JSON 导出
  std::mutex flush_mu;    // 串行化数据库批写
  std::atomic<int> partial_step{100};
  std::atomic<int> next_partial{100};
  int people = 0, faces = 0;

  pc_parallel_for(static_cast<int>(todo.size()), ctx->threads, [&](int i) {
    if (ctx->stop.load(std::memory_order_relaxed)) return;
    if ((i & 15) == 0 && getppid() == 1) {  // 应用退出了，别继续白跑
      ctx->stop.store(true, std::memory_order_relaxed);
      return;
    }

    const fs::path& path = todo[i];
    std::error_code relative_error;
    const std::string rel = fs::relative(path, root, relative_error).generic_string();
    if (relative_error || rel.empty()) return;

    std::vector<PendingFace> batch;
    ImageBuf img;
    if (!pc_decode_bgra(path.c_str(), 1280, &img)) {
      // 打不开的文件也要记一笔，否则每次都会重试
      PendingFace f;
      f.rel_path = rel;
      batch.push_back(std::move(f));
    } else {
      auto boxes = ctx->engine->Detect(img, kFaceScore);
      if (boxes.empty()) {
        PendingFace f;
        f.rel_path = rel;
        batch.push_back(std::move(f));
      } else {
        // 一张图里检出太多脸，基本是人物墙/榜单/海报（实测一张《文明6》榜单能出 21 张脸，
        // 而且画风相近会被聚成一个假人物）。这类图只入库展示，不参与认人。
        const size_t kMaxFacesPerPhoto = 6;
        const bool clusterable = boxes.size() <= kMaxFacesPerPhoto;
        std::vector<float> emb;
        for (const auto& b : boxes) {
          PendingFace f;
          f.rel_path = rel;
          char buf[128];
          snprintf(buf, sizeof(buf), "%.1f,%.1f,%.1f,%.1f", b.x, b.y, b.w, b.h);
          f.bbox = buf;
          f.score = b.score;
          // 复核放在这里而不是检测里：所有脸都存下来（详情页照样能框出来），
          // 但只有复核通过的才进聚类，人物页就不会出现一堆非人脸。
          f.verified = clusterable && pc_vision_check_face(img, b.x, b.y, b.w, b.h);
          if (ctx->engine->Embed(img, b, &emb)) {
            f.emb = emb;
          } else {
            f.bbox.clear();
          }
          batch.push_back(std::move(f));
        }
      }
    }

    // 批写：一个事务写 64 行，兼顾吞吐和崩溃安全
    {
      std::lock_guard<std::mutex> lock(flush_mu);
      std::vector<int64_t> ids;
      std::string werr;
      if (store.InsertBatch(batch, &ids, &werr)) {
        std::lock_guard<std::mutex> rl(rows_mu);
        for (size_t k = 0; k < batch.size(); ++k) {
          if (batch[k].emb.empty() || !batch[k].verified) continue;
          FaceRow r;
          r.id = ids[k];
          r.rel_path = batch[k].rel_path;
          r.emb = batch[k].emb;
          r.verified = true;
          r.bbox = batch[k].bbox;
          r.score = batch[k].score;
          rows.push_back(std::move(r));
          row_cluster_ids.push_back(-1);
        }
      }
    }

    const int d = processed.fetch_add(1, std::memory_order_relaxed) + 1;
    const int doneCount = skipped + d;
    if (prog && (d % 10 == 0 || doneCount == total)) {
      prog(user, "face", doneCount, total, path.c_str());
    }

    // 边分析边出结果：前几次密一点，后面逐步拉长，避免反复聚类拖慢整体
    if (partial && d >= next_partial.load(std::memory_order_relaxed)) {
      std::lock_guard<std::mutex> lock(out_mu);
      if (d >= next_partial.load(std::memory_order_relaxed)) {
        const auto t0 = std::chrono::steady_clock::now();
        std::vector<FaceRow> snapshot;
        std::vector<int> existing;
        {
          std::lock_guard<std::mutex> rl(rows_mu);
          snapshot = rows;
          existing = row_cluster_ids;
          existing.resize(snapshot.size(), -1);
        }
        auto st = ClusterAndExport(snapshot, existing, ClusterSim(), root, out_json, 3,
                                   &people, &faces, &next_cluster_id);
        // 记住这一轮的稳定编号，下一轮据此继承，避免中途重新洗牌
        {
          std::lock_guard<std::mutex> rl(rows_mu);
          for (size_t k = 0; k < snapshot.size() && k < row_cluster_ids.size(); ++k) {
            row_cluster_ids[k] = st.labels[k];
          }
        }
        partial(user, people, faces);
        const double ms = std::chrono::duration<double, std::milli>(
                              std::chrono::steady_clock::now() - t0).count();
        int step = partial_step.load();
        if (ms > 900) step = std::min(step * 2, 2000);
        partial_step.store(step);
        next_partial.store(d + step);
      }
    }
  });

  // 收尾：最终聚类 + 写回数据库 + 导出
  std::vector<FaceRow> snapshot;
  std::vector<int> existing;
  {
    std::lock_guard<std::mutex> rl(rows_mu);
    snapshot = rows;
    existing = row_cluster_ids;
    existing.resize(snapshot.size(), -1);
  }
  auto st = ClusterAndExport(snapshot, existing, ClusterSim(), root, out_json, 3, &people,
                             &faces, &next_cluster_id);

  // 写回 cluster_id 供下次增量使用
  std::vector<std::pair<int64_t, int>> updates;
  updates.reserve(snapshot.size());
  for (size_t k = 0; k < snapshot.size(); ++k) {
    updates.emplace_back(snapshot[k].id, st.labels[k]);
  }
  std::string werr;
  store.ApplyClusters(updates, &werr);
  store.WriteMeta("model", "arcface-r50-512");
  {
    char cut_buf[32];
    snprintf(cut_buf, sizeof(cut_buf), "%.3f", ClusterCut());
    store.WriteMeta("threshold", cut_buf);
  }

  if (prog) prog(user, "face", total, total, nullptr);
  if (out_people) *out_people = people;
  if (out_faces) *out_faces = faces;
  return 0;
}
