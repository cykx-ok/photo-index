#include "cluster.h"

#include <Accelerate/Accelerate.h>

#include <algorithm>
#include <cmath>
#include <limits>
#include <numeric>
#include <queue>
#include <utility>
#include <vector>
#include <unordered_set>

namespace {

constexpr float kInf = std::numeric_limits<float>::max();

// 平均链接层次聚类（UPGMA），最近邻链（NN-chain）实现：O(n²) 时间、O(n²) 内存。
// 相比“逐个贪心 + 簇均值”，它不会因为簇心漂移把不相干的人吸进来，
// 也不会像单链接那样靠一条边把两个人串起来。
struct AggloResult {
  std::vector<int> labels;
  std::vector<std::vector<int>> members;
};

AggloResult AverageLinkage(std::vector<float> dist, int n, float cut,
                           int min_size, const int* photo_id) {
  AggloResult res;
  res.labels.assign(n, -1);
  if (n <= 0) return res;

  // 每个簇维护“最近邻 + 距离”，用惰性失效的堆取全局最近的一对。
  // 平均链接的合并距离单调不减，所以堆顶超过 cut 就可以整体停下。
  std::vector<int> sz(n, 1);
  std::vector<char> alive(n, 1);
  std::vector<std::vector<int>> members(n);
  for (int i = 0; i < n; ++i) members[i].push_back(i);

  // 每个簇占用到的照片集合，用来判断“能不能合并”
  std::vector<std::vector<int>> photos(n);
  for (int i = 0; i < n; ++i) {
    if (photo_id) photos[i].push_back(photo_id[i]);
  }
  auto shares_photo = [&](int a, int b) {
    if (!photo_id) return false;
    const auto& pa = photos[a];
    const auto& pb = photos[b];
    for (int x : pa) {
      for (int y : pb) {
        if (x == y) return true;
      }
    }
    return false;
  };

  std::vector<int> nn(n, -1);
  std::vector<float> nd(n, kInf);

  auto refresh = [&](int i) {
    const float* row = dist.data() + static_cast<size_t>(i) * n;
    float best = kInf;
    int bj = -1;
    for (int j = 0; j < n; ++j) {
      if (j == i || !alive[j]) continue;
      if (row[j] < best) {
        best = row[j];
        bj = j;
      }
    }
    nn[i] = bj;
    nd[i] = best;
  };
  for (int i = 0; i < n; ++i) refresh(i);

  struct Item {
    float d;
    int i, j;
  };
  auto cmp = [](const Item& a, const Item& b) { return a.d > b.d; };
  std::priority_queue<Item, std::vector<Item>, decltype(cmp)> heap(cmp);
  for (int i = 0; i < n; ++i) {
    if (nn[i] >= 0) heap.push({nd[i], i, nn[i]});
  }

  auto merge_into = [&](int a, int b) {
    const int na = sz[a], nb = sz[b];
    float* ra = dist.data() + static_cast<size_t>(a) * n;
    const float* rb = dist.data() + static_cast<size_t>(b) * n;
    const float wa = static_cast<float>(na) / (na + nb);
    const float wb = static_cast<float>(nb) / (na + nb);
    for (int k = 0; k < n; ++k) {
      if (!alive[k] || k == a || k == b) continue;
      const float d = wa * ra[k] + wb * rb[k];
      ra[k] = d;
      dist[static_cast<size_t>(k) * n + a] = d;
    }
    sz[a] = na + nb;
    for (int m : members[b]) members[a].push_back(m);
    for (int ph : photos[b]) photos[a].push_back(ph);
    members[b].clear();
    alive[b] = 0;
    for (int k = 0; k < n; ++k) {
      if (!alive[k] || k == b) continue;
      dist[static_cast<size_t>(k) * n + b] = kInf;
      dist[static_cast<size_t>(b) * n + k] = kInf;
    }
    refresh(a);
    // 最近邻被合掉、或最近邻的距离因为合并而变化的那批，都要重算
    for (int k = 0; k < n; ++k) {
      if (k == a || !alive[k]) continue;
      if (nn[k] == a || nn[k] == b) {
        refresh(k);
        if (nn[k] >= 0) heap.push({nd[k], k, nn[k]});
      }
    }
    if (nn[a] >= 0) heap.push({nd[a], a, nn[a]});
  };

  std::vector<char> settled(n, 0);  // 最近邻已经超过 cut，不再入堆
  while (!heap.empty()) {
    const Item it = heap.top();
    heap.pop();
    if (!alive[it.i] || !alive[it.j]) continue;
    if (nn[it.i] != it.j) continue;   // 惰性失效的旧条目，直接丢
    // 同一个最近邻在多次合并后距离会变（只会变大）：堆里还留着旧距离的条目，
    // 只比对 nn 会把过期的 d 当成当前距离，阈值判断（d > cut）就会放错/错停。
    if (it.d != nd[it.i]) continue;
    if (shares_photo(it.i, it.j)) {
      // 同一张照片出现过，绝不可能同一个人：把这条边废掉，两边重算最近邻
      dist[static_cast<size_t>(it.i) * n + it.j] = kInf;
      dist[static_cast<size_t>(it.j) * n + it.i] = kInf;
      refresh(it.i);
      refresh(it.j);
      if (nn[it.i] >= 0) heap.push({nd[it.i], it.i, nn[it.i]});
      if (nn[it.j] >= 0) heap.push({nd[it.j], it.j, nn[it.j]});
      continue;
    }
    if (it.d > cut) {                 // 这一簇不会再合并了
      settled[it.i] = 1;
      continue;
    }
    merge_into(std::min(it.i, it.j), std::max(it.i, it.j));
  }

  int next = 0;
  std::vector<int> remap(n, -1);
  for (int i = 0; i < n; ++i) {
    if (!alive[i] || static_cast<int>(members[i].size()) < min_size) continue;
    remap[i] = next++;
    for (int idx : members[i]) res.labels[idx] = remap[i];
    res.members.push_back(members[i]);
  }
  return res;
}

inline void NormalizeRow(float* v, int dim) {
  float s = 0;
  for (int i = 0; i < dim; ++i) s += v[i] * v[i];
  s = std::sqrt(s);
  if (s < 1e-9f) return;
  for (int i = 0; i < dim; ++i) v[i] /= s;
}

}  // namespace

ClusterOutput pc_cluster(const float* emb, const std::vector<int>& existing,
                         const ClusterParams& p) {
  ClusterOutput out;
  const int n = p.n, dim = p.dim;
  out.labels.assign(n, -1);
  if (n <= 0) return out;
  (void)existing;  // 每次都全量重算：几千张脸只需 1～2 秒，换取结果稳定

  // ---- 1. 选种子：人脸太多时只对“质量最好”的一批做层次聚类 ----
  // 小脸、糊脸不参与决定“有哪几个人”，但第 4 步照样能让它们归队。
  int seed_n = n;
  const int cap = p.max_seed > 0 ? p.max_seed : n;
  std::vector<int> seed_idx;
  if (n > cap) {
    std::vector<std::pair<float, int>> q(n);
    for (int i = 0; i < n; ++i) {
      const float s = p.quality ? p.quality[i] : 1.f;
      q[i] = {s, i};
    }
    std::partial_sort(q.begin(), q.begin() + cap, q.end(),
                      [](const std::pair<float, int>& a,
                         const std::pair<float, int>& b) {
                        return a.first > b.first;
                      });
    seed_idx.resize(cap);
    for (int i = 0; i < cap; ++i) seed_idx[i] = q[i].second;
    seed_n = cap;
  } else {
    seed_idx.resize(n);
    std::iota(seed_idx.begin(), seed_idx.end(), 0);
  }

  // ---- 2. 余弦相似度矩阵（BLAS），再转距离 ----
  std::vector<float> mat(static_cast<size_t>(seed_n) * dim);
  for (int i = 0; i < seed_n; ++i) {
    std::copy(emb + static_cast<size_t>(seed_idx[i]) * dim,
              emb + static_cast<size_t>(seed_idx[i]) * dim + dim,
              mat.begin() + static_cast<size_t>(i) * dim);
  }
  std::vector<float> sim(static_cast<size_t>(seed_n) * seed_n);
  cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, seed_n, seed_n, dim, 1.f,
              mat.data(), dim, mat.data(), dim, 0.f, sim.data(), seed_n);

  std::vector<float> dist(sim.size());
  for (size_t i = 0; i < sim.size(); ++i) dist[i] = 1.f - sim[i];
  for (int i = 0; i < seed_n; ++i) dist[static_cast<size_t>(i) * seed_n + i] = 0.f;

  // ---- 3. 平均链接 ----
  std::vector<int> seed_photo;
  if (p.photo_id) {
    seed_photo.resize(seed_idx.size());
    for (size_t i = 0; i < seed_idx.size(); ++i) {
      seed_photo[i] = p.photo_id[seed_idx[i]];
    }
  }
  AggloResult agg = AverageLinkage(std::move(dist), seed_n, p.cut, p.min_size,
                                   p.photo_id ? seed_photo.data() : nullptr);

  const int clusters = static_cast<int>(agg.members.size());
  std::vector<int> labels(n, -1);
  std::vector<std::vector<float>> cents(clusters, std::vector<float>(dim, 0.f));
  for (int c = 0; c < clusters; ++c) {
    for (int local : agg.members[c]) {
      const int g = seed_idx[local];
      labels[g] = c;
      const float* e = emb + static_cast<size_t>(g) * dim;
      for (int d = 0; d < dim; ++d) cents[c][d] += e[d];
    }
    NormalizeRow(cents[c].data(), dim);
  }

  // 扩张阶段也要记录每个簇已占用的照片，避免把合影里的另一个人并进来
  std::vector<std::unordered_set<int>> cluster_photos(clusters);
  if (p.photo_id) {
    for (int c = 0; c < clusters; ++c) {
      for (int local : agg.members[c]) cluster_photos[c].insert(p.photo_id[seed_idx[local]]);
    }
  }

  // ---- 4. 余量扩张：没进种子的人也能归队，但不许“勉强像” ----
  // 条件：与最近簇相似度 >= expand_thr，且比第二近的至少高 expand_margin。
  // 这条约束能挡掉“链式传递”和两边都像的墙头脸。
  std::vector<int> pending;
  for (int i = 0; i < n; ++i) {
    if (labels[i] < 0) pending.push_back(i);
  }
  for (int round = 0; round < 3 && !pending.empty(); ++round) {
    std::vector<int> next_pending;
    for (int i : pending) {
      const float* e = emb + static_cast<size_t>(i) * dim;
      float best = -2.f, second = -2.f;
      int best_c = -1;
      for (int c = 0; c < clusters; ++c) {
        float s = 0;
        const float* ce = cents[c].data();
        for (int d = 0; d < dim; ++d) s += e[d] * ce[d];
        if (s > best) {
          second = best;
          best = s;
          best_c = c;
        } else if (s > second) {
          second = s;
        }
      }
      if (best_c >= 0 && best >= p.expand_thr &&
          (best - second) >= p.expand_margin) {
        // 这张脸所在照片已经有人在这个簇里 → 是合影里的另一个人，不能并进去
        if (p.photo_id && cluster_photos[best_c].count(p.photo_id[i])) {
          next_pending.push_back(i);
          continue;
        }
        labels[i] = best_c;
        if (p.photo_id) cluster_photos[best_c].insert(p.photo_id[i]);
      } else {
        next_pending.push_back(i);
      }
    }
    if (next_pending.size() == pending.size()) break;
    pending.swap(next_pending);
  }

  // ---- 5. 统计 ----
  std::vector<int> counts(clusters, 0);
  for (int i = 0; i < n; ++i) {
    if (labels[i] >= 0) counts[labels[i]]++;
  }
  std::vector<int> remap(clusters, -1);
  int keep = 0;
  for (int c = 0; c < clusters; ++c) {
    if (counts[c] >= p.min_size) remap[c] = keep++;
  }
  for (int i = 0; i < n; ++i) {
    const int c = labels[i];
    if (c >= 0 && remap[c] >= 0) {
      out.labels[i] = remap[c];
      out.clustered++;
    }
  }
  out.n_clusters = keep;
  out.noise = n - out.clustered;
  return out;
}
