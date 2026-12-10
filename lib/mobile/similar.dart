import 'dart:ui' as ui;

import 'media_api.dart';

/// 64 位差分哈希：缩小到 9×8 灰度，逐行比较相邻像素。
Future<int?> dHash(MediaApi api, MediaItem item, {int px = 160}) async {
  final bytes = await api.thumb(item, px);
  if (bytes == null) return null;
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 9, targetHeight: 8);
    final frame = await codec.getNextFrame();
    final img = frame.image;
    final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    img.dispose();
    codec.dispose();
    if (data == null) return null;
    final gray = List<int>.filled(72, 0);
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 9; x++) {
        final i = (y * 9 + x) * 4;
        final r = data.getUint8(i);
        final g = data.getUint8(i + 1);
        final b = data.getUint8(i + 2);
        gray[y * 9 + x] = (r * 299 + g * 587 + b * 114) ~/ 1000;
      }
    }
    var h = 0;
    var bit = 0;
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 8; x++) {
        final left = gray[y * 9 + x];
        final right = gray[y * 9 + x + 1];
        if (left > right) h |= 1 << bit;
        bit++;
      }
    }
    return h;
  } catch (_) {
    return null;
  }
}

int hamming(int a, int b) {
  var x = a ^ b;
  var c = 0;
  while (x != 0) {
    x &= x - 1;
    c++;
  }
  return c;
}

/// 若两组 64 位哈希相差不超过 maxDist，则其中必有一组 16 位块相差不超过 2，
/// 因此只按 4 个块做索引，并枚举块内汉明距离 ≤2 的键即可覆盖全部候选。
Iterable<int> nearKeys(int part, int radius) sync* {
  yield part;
  if (radius >= 1) {
    for (var i = 0; i < 16; i++) {
      yield part ^ (1 << i);
    }
  }
  if (radius >= 2) {
    for (var i = 0; i < 16; i++) {
      for (var j = i + 1; j < 16; j++) {
        yield part ^ (1 << i) ^ (1 << j);
      }
    }
  }
}

class SimilarGroup {
  final List<String> keys;
  final int size;
  SimilarGroup(this.keys) : size = keys.length;
}

/// hashes: 图片 key -> 哈希
List<List<String>> clusterHashes(Map<String, int> hashes, {int maxDist = 8}) {
  final keys = hashes.keys.toList();
  if (keys.length < 2) return const [];

  final idx = List.generate(4, (_) => <int, List<String>>{});
  for (final k in keys) {
    final v = hashes[k]!;
    for (var q = 0; q < 4; q++) {
      final part = (v >> (48 - q * 16)) & 0xFFFF;
      (idx[q][part] ??= <String>[]).add(k);
    }
  }

  final parent = <String, String>{for (final k in keys) k: k};
  String find(String x) {
    var r = x;
    while (parent[r] != r) {
      r = parent[r]!;
    }
    var cur = x;
    while (parent[cur] != r) {
      final next = parent[cur]!;
      parent[cur] = r;
      cur = next;
    }
    return r;
  }

  void union(String a, String b) {
    final ra = find(a);
    final rb = find(b);
    if (ra != rb) parent[rb] = ra;
  }

  for (final k in keys) {
    final v = hashes[k]!;
    final cands = <String>{};
    for (var q = 0; q < 4; q++) {
      final part = (v >> (48 - q * 16)) & 0xFFFF;
      for (final alt in nearKeys(part, 2)) {
        final list = idx[q][alt];
        if (list != null) cands.addAll(list);
      }
    }
    for (final c in cands) {
      if (c == k) continue;
      if (hamming(v, hashes[c]!) <= maxDist) union(k, c);
    }
  }

  final buckets = <String, List<String>>{};
  for (final k in keys) {
    buckets.putIfAbsent(find(k), () => <String>[]).add(k);
  }
  final out = buckets.values.where((g) => g.length >= 2).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  return out;
}

/// 全局指纹缓存（相似页算完，大图页「找相似」直接复用）
final Map<String, int> globalHashes = {};
