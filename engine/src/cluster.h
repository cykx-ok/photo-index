#pragma once

#include <vector>

// 增量聚类参数。阈值是“余弦距离”，与 Python 版一致：
// min_sim = cos(距离阈值)，0.65 弧度 ≈ 0.796 相似度。
struct ClusterParams {
  int n = 0;
  int dim = 128;
  float min_sim = 0.796f;  // 仅保留以兼容旧调用
  int min_size = 3;        // 少于这么多张人脸的人物算噪声
  int merge_rounds = 4;    // 仅保留以兼容旧调用
  float cut = 0.865f;      // 平均链接距离阈值（1 - 余弦相似度），相似度 0.135 以上就合并
  float expand_thr = 0.50f;    // 余量扩张：最低相似度
  float expand_margin = 0.10f; // 余量扩张：要比第二近的簇高出多少
  int max_seed = 8000;     // 参与层次聚类的种子上限（超出按质量取前 N）
  const float* quality = nullptr;  // 每个脸的质量分（越大越优先做种子），可为空
  // 每张脸所属照片的编号。同一张照片里的两张脸不可能是同一个人（镜子/海报除外），
  // 聚类时用这个做“禁止合并”约束——合影多的两个人不会被揉成一个。
  const int* photo_id = nullptr;
};

struct ClusterOutput {
  std::vector<int> labels;  // 长度 n；-1 表示噪声
  int n_clusters = 0;
  int noise = 0;
  int clustered = 0;        // 入簇的人脸数
};

// emb: n×dim，行优先，需已 L2 归一化（这样点积就是余弦相似度）
// existing: 长度 n，已有的 cluster_id，-1 表示还没归类
ClusterOutput pc_cluster(const float* emb, const std::vector<int>& existing,
                         const ClusterParams& p);
