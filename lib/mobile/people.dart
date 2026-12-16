import 'dart:io';
import 'dart:typed_data';

import 'media_api.dart';

/// 一张人脸：来自哪张照片、在画面里的相对位置、512 维 ArcFace 特征。
class FaceRec {
  final MediaItem item;
  final double x, y, w, h;
  final double score;
  final Float64List vec;

  FaceRec(this.item, this.x, this.y, this.w, this.h, this.score, this.vec);

  /// 封面/种子的质量分：脸越大越清楚，权重越高
  double get quality => w * h * (0.5 + 0.5 * score);
}

/// 一个人的一组脸
class PersonGroup {
  final List<FaceRec> faces;
  PersonGroup(this.faces);

  /// 封面用质量最好那张
  FaceRec get cover {
    var best = faces.first;
    for (final f in faces) {
      if (f.quality > best.quality) best = f;
    }
    return best;
  }

  int get photoCount => faces.map((f) => f.item.id).toSet().length;
}

// —— 安卓与 macOS 版 cluster.cpp 完全一致的参数，改一个就不是「平移」了 ——
//
// iOS 是例外：那边没有 ArcFace 512 维权重，特征来自系统 Vision 的 featurePrint
// （2048 维、分布比 ArcFace 平），所以阈值单独一套，不能照搬。
// iOS 这套是初值，等模拟器用真实相册跑完一轮再按实测微调。
final bool _isIOS = Platform.isIOS;

const double kClusterCutAndroid = 0.865; // 平均链接「距离」阈值（1 - 余弦相似度），与 macOS cluster.cpp 一致
const int kClusterMinSizeAndroid = 3; // 少于 3 张脸不称其为人
const double kClusterExpandThrAndroid = 0.50; // 归队至少要这么像
const double kClusterExpandMarginAndroid = 0.10; // 还要比第二名高出这么多

const double kClusterCutIOS = 0.66;
const int kClusterMinSizeIOS = 2;
const double kClusterExpandThrIOS = 0.52;
const double kClusterExpandMarginIOS = 0.05;

final double kClusterCut = _isIOS ? kClusterCutIOS : kClusterCutAndroid;
final int kClusterMinSize = _isIOS ? kClusterMinSizeIOS : kClusterMinSizeAndroid;
final double kClusterExpandThr =
    _isIOS ? kClusterExpandThrIOS : kClusterExpandThrAndroid;
final double kClusterExpandMargin =
    _isIOS ? kClusterExpandMarginIOS : kClusterExpandMarginAndroid;

// 模拟器上 Vision 建不了 espresso context，特征退化成 16x16 像素特征（更「平」），
// 阈值单独一套；真机拿到 featurePrint 就不会走这组。
const double kClusterCutPixel = 0.30;
const int kClusterMinSizePixel = 2;
const double kClusterExpandThrPixel = 0.25;
const double kClusterExpandMarginPixel = 0.05;

const int kClusterMaxSeed = 600; // 种子上限（Mac 8000；手机内存/算力下调）
const int kClusterExpandRounds = 3;

double _cos(Float64List a, Float64List b) {
  var s = 0.0;
  for (var i = 0; i < a.length; i++) {
    s += a[i] * b[i];
  }
  return s;
}

/// 与 macOS 版 cluster.cpp 同构的聚类：
/// 1) 按质量分挑种子  2) 余弦相似度 → 距离  3) 平均链接（UPGMA）+ 最近邻链 + 惰性堆
/// 4) 余量扩张（≥0.50 且领先第二名 ≥0.10）  5) 只留 ≥3 张脸的簇
/// 硬约束：同一张照片里的两张脸绝不合并（合影里的两个人）。
List<PersonGroup> clusterFaces(
  List<FaceRec> recs, {
  double? cut,
  int? minSize,
  double? expandThr,
  double? expandMargin,
  int maxSeed = kClusterMaxSeed,
}) {
  // 平台决定默认阈值（iOS 的 Vision 特征分布不同）
  final double cCut = cut ?? kClusterCut;
  final int cMinSize = minSize ?? kClusterMinSize;
  final double cExpandThr = expandThr ?? kClusterExpandThr;
  final double cExpandMargin = expandMargin ?? kClusterExpandMargin;
  final n = recs.length;
  if (n == 0) return const [];

  // ---- 1. 挑种子 ----
  final List<int> seedIdx;
  if (n > maxSeed) {
    final q = List<int>.generate(n, (i) => i)
      ..sort((a, b) => recs[b].quality.compareTo(recs[a].quality));
    seedIdx = q.sublist(0, maxSeed);
  } else {
    seedIdx = List<int>.generate(n, (i) => i);
  }
  final m = seedIdx.length;

  // ---- 2. 距离矩阵 ----
  const inf = double.infinity;
  final dist = Float64List(m * m);
  for (var i = 0; i < m; i++) {
    final a = recs[seedIdx[i]].vec;
    for (var j = i + 1; j < m; j++) {
      final d = 1.0 - _cos(a, recs[seedIdx[j]].vec);
      dist[i * m + j] = d;
      dist[j * m + i] = d;
    }
  }

  // ---- 3. 平均链接 ----
  final sz = List<int>.filled(m, 1);
  final alive = List<bool>.filled(m, true);
  final members = List<List<int>>.generate(m, (i) => [i]);
  final photos = List<Set<int>>.generate(m, (i) => {recs[seedIdx[i]].item.id});

  bool sharesPhoto(int a, int b) {
    final pa = photos[a];
    for (final x in photos[b]) {
      if (pa.contains(x)) return true;
    }
    return false;
  }

  final nn = List<int>.filled(m, -1);
  final nd = List<double>.filled(m, inf);

  void refresh(int i) {
    var best = inf;
    var bj = -1;
    final row = i * m;
    for (var j = 0; j < m; j++) {
      if (j == i || !alive[j]) continue;
      final d = dist[row + j];
      if (d < best) {
        best = d;
        bj = j;
      }
    }
    nn[i] = bj;
    nd[i] = best;
  }

  for (var i = 0; i < m; i++) {
    refresh(i);
  }

  // 惰性失效的二叉小顶堆
  final hd = <double>[];
  final hi = <int>[];
  final hj = <int>[];

  void push(double d, int i, int j) {
    hd.add(d);
    hi.add(i);
    hj.add(j);
    var k = hd.length - 1;
    while (k > 0) {
      final p = (k - 1) >> 1;
      if (hd[p] <= hd[k]) break;
      final td = hd[p], ti = hi[p], tj = hj[p];
      hd[p] = hd[k];
      hi[p] = hi[k];
      hj[p] = hj[k];
      hd[k] = td;
      hi[k] = ti;
      hj[k] = tj;
      k = p;
    }
  }

  void popTop() {
    final last = hd.length - 1;
    hd[0] = hd[last];
    hi[0] = hi[last];
    hj[0] = hj[last];
    hd.removeLast();
    hi.removeLast();
    hj.removeLast();
    var k = 0;
    final len = hd.length;
    while (true) {
      var s = k;
      final l = k * 2 + 1;
      final r = l + 1;
      if (l < len && hd[l] < hd[s]) s = l;
      if (r < len && hd[r] < hd[s]) s = r;
      if (s == k) break;
      final td = hd[s], ti = hi[s], tj = hj[s];
      hd[s] = hd[k];
      hi[s] = hi[k];
      hj[s] = hj[k];
      hd[k] = td;
      hi[k] = ti;
      hj[k] = tj;
      k = s;
    }
  }

  for (var i = 0; i < m; i++) {
    if (nn[i] >= 0) push(nd[i], i, nn[i]);
  }

  void mergeInto(int a, int b) {
    final na = sz[a];
    final nb = sz[b];
    final wa = na / (na + nb);
    final wb = nb / (na + nb);
    for (var k = 0; k < m; k++) {
      if (!alive[k] || k == a || k == b) continue;
      final d = wa * dist[a * m + k] + wb * dist[b * m + k];
      dist[a * m + k] = d;
      dist[k * m + a] = d;
    }
    sz[a] = na + nb;
    members[a].addAll(members[b]);
    photos[a].addAll(photos[b]);
    members[b].clear();
    alive[b] = false;
    for (var k = 0; k < m; k++) {
      if (k == b) continue;
      dist[k * m + b] = inf;
      dist[b * m + k] = inf;
    }
    refresh(a);
    for (var k = 0; k < m; k++) {
      if (k == a || !alive[k]) continue;
      if (nn[k] == a || nn[k] == b) {
        refresh(k);
        if (nn[k] >= 0) push(nd[k], k, nn[k]);
      }
    }
    if (nn[a] >= 0) push(nd[a], a, nn[a]);
  }

  while (hd.isNotEmpty) {
    final d = hd[0];
    final i = hi[0];
    final j = hj[0];
    popTop();
    if (!alive[i] || !alive[j]) continue;
    if (nn[i] != j) continue;
    if (sharesPhoto(i, j)) {
      dist[i * m + j] = inf;
      dist[j * m + i] = inf;
      refresh(i);
      refresh(j);
      if (nn[i] >= 0) push(nd[i], i, nn[i]);
      if (nn[j] >= 0) push(nd[j], j, nn[j]);
      continue;
    }
    if (d > cCut) continue;
    if (i < j) {
      mergeInto(i, j);
    } else {
      mergeInto(j, i);
    }
  }

  // ---- 4. 余量扩张 ----
  final clusters = <int>[];
  for (var c = 0; c < m; c++) {
    if (alive[c] && members[c].length >= cMinSize) clusters.add(c);
  }
  final k = clusters.length;
  if (k == 0) return const [];

  final dim = recs.first.vec.length;
  final cents = List<Float64List>.generate(k, (_) => Float64List(dim));
  final labels = List<int>.filled(n, -1);
  final clusterPhotos = List<Set<int>>.generate(k, (_) => <int>{});
  for (var c = 0; c < k; c++) {
    for (final local in members[clusters[c]]) {
      final g = seedIdx[local];
      labels[g] = c;
      final e = recs[g].vec;
      final ce = cents[c];
      for (var d = 0; d < dim; d++) {
        ce[d] += e[d];
      }
      clusterPhotos[c].add(recs[g].item.id);
    }
    var norm = 0.0;
    for (var d = 0; d < dim; d++) {
      norm += cents[c][d] * cents[c][d];
    }
    norm = norm <= 0 ? 1.0 : _sqrt(norm);
    for (var d = 0; d < dim; d++) {
      cents[c][d] /= norm;
    }
  }

  var pending = [
    for (var i = 0; i < n; i++)
      if (labels[i] < 0) i
  ];
  for (var round = 0; round < kClusterExpandRounds && pending.isNotEmpty; round++) {
    final next = <int>[];
    for (final i in pending) {
      var best = -2.0;
      var second = -2.0;
      var bestC = -1;
      for (var c = 0; c < k; c++) {
        final s = _cos(recs[i].vec, cents[c]);
        if (s > best) {
          second = best;
          best = s;
          bestC = c;
        } else if (s > second) {
          second = s;
        }
      }
      if (bestC >= 0 && best >= cExpandThr && (best - second) >= cExpandMargin) {
        if (clusterPhotos[bestC].contains(recs[i].item.id)) {
          next.add(i);
          continue;
        }
        labels[i] = bestC;
        clusterPhotos[bestC].add(recs[i].item.id);
      } else {
        next.add(i);
      }
    }
    if (next.length == pending.length) break;
    pending = next;
  }

  // ---- 5. 收口 ----
  final out = List<List<FaceRec>>.generate(k, (_) => <FaceRec>[]);
  for (var i = 0; i < n; i++) {
    final c = labels[i];
    if (c >= 0) out[c].add(recs[i]);
  }
  final groups = [
    for (final g in out)
      if (g.length >= cMinSize) PersonGroup(g)
  ]..sort((a, b) {
      final c = b.faces.length.compareTo(a.faces.length);
      return c != 0 ? c : b.photoCount.compareTo(a.photoCount);
    });
  return groups;
}

double _sqrt(double v) {
  if (v <= 0) return 0;
  var x = v;
  var y = 1.0;
  for (var i = 0; i < 40; i++) {
    y = (y + x / y) / 2;
  }
  return y;
}
