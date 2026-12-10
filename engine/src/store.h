#pragma once

#include <cstdint>
#include <mutex>
#include <string>
#include <unordered_set>
#include <vector>

#include <sqlite3.h>

// 人脸特征维度（ArcFace R50 = 512）。读到别的长度说明是上一个模型写的，直接作废。
static constexpr int kEmbDim = 512;

struct FaceRow {
  int64_t id = 0;
  std::string rel_path;
  std::vector<float> emb;  // 空 = 扫过但没人脸
  int cluster_id = -1;
  bool verified = false;   // 系统 Vision 复核通过（才允许进聚类）
  std::string bbox;        // "x,y,w,h"，1280 解码空间
  float score = 0;         // 检测分数
};

// 待写入的一行
struct PendingFace {
  std::string rel_path;
  std::string bbox;   // "x,y,w,h"，空串表示没人脸
  float score = 0;
  std::vector<float> emb;
  bool verified = false;
};

// 人脸索引库：SQLite。所有方法内部加锁，可多线程调用。
class FaceStore {
 public:
  ~FaceStore();

  bool Open(const std::string& path, std::string* err);
  void Close();
  bool EnsureSchema(std::string* err);

  // 已扫过的相对路径（含“没人脸”的占位行）
  bool LoadScanned(std::unordered_set<std::string>* out, std::string* err);

  // 全部人脸记录（含占位行，emb 为空）
  bool LoadRows(std::vector<FaceRow>* out, std::string* err);

  // 批量写入（一个事务）；ids 回传每行自增 id，用于之后写回聚类结果
  bool InsertBatch(const std::vector<PendingFace>& items, std::vector<int64_t>* ids,
                   std::string* err);

  // 把聚类结果写回（cluster_id + clusters 表）
  bool ApplyClusters(const std::vector<std::pair<int64_t, int>>& updates,
                     std::string* err);

  int64_t CountFaces(std::string* err);

  // 执行一条不返回结果的 SQL（用于迁移/清理）
  bool ExecSql(const char* sql, std::string* err);
  bool ReadMeta(const char* key, std::string* value);
  bool WriteMeta(const char* key, const std::string& value);

 private:
  sqlite3* db_ = nullptr;
  std::mutex mu_;
};
