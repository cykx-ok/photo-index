/// 感知哈希相似度 — 结果存盘，可中断、可恢复。
///
/// 每张图片缩到 9×8 灰度，比较左右相邻像素得到 64 位哈希；
/// 两张图的汉明距离越小越相似。
///
/// 计算由 bin/hash_helper（多进程）完成；找不到助手时退回 Dart 实现。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'index_io.dart';
import 'scanner.dart';

class SimilarityEngine {
  /// 完整路径 → 64 位哈希
  final Map<String, int> hashes;
  final File storeFile;
  late final _writer = IndexWriter(storeFile.path, encode: _encodeHashes);
  final String helperPath;
  /// 传给助手的参数：photocore 用子命令区分功能（hash/ocr/face）。
  final List<String> helperArgs;

  /// 哈希算法版本；算法变化时旧结果全部作废重算。
  static const int version = 3; // 引擎换成 PhotoCore 后算法实现变了，旧哈希作废

  SimilarityEngine(this.storeFile, {this.helperPath = '', this.helperArgs = const []})
      : hashes = {};

  static Future<SimilarityEngine> load(File storeFile,
      {required String helperPath, List<String> helperArgs = const []}) async {
    final engine = SimilarityEngine(storeFile, helperPath: helperPath, helperArgs: helperArgs);
    try {
      if (await storeFile.exists()) {
        final restored = await Isolate.run(() {
          final data = jsonDecode(storeFile.readAsStringSync());
          final result = <String, int>{};
          if (data is Map && data['v'] == version && data['h'] is Map) {
            (data['h'] as Map).forEach((path, value) {
              final hash = _parse64(value as String);
              if (hash != null) result[path as String] = hash;
            });
          }
          return result;
        });
        engine.hashes.addAll(restored);
      }
    } catch (_) {}
    return engine;
  }

  static Object _encodeHashes(Object data) {
    final values = data as Map<String, int>;
    return {'v': version, 'h': {for (final entry in values.entries) entry.key: _hex64(entry.value)}};
  }

  static String _hex64(int value) {
    if (value >= 0) return value.toRadixString(16);
    final high = (value >>> 32).toRadixString(16);
    final low = (value & 0xffffffff).toRadixString(16).padLeft(8, '0');
    return '$high$low';
  }

  Future<void> save() async {
    try {
      await _writer.save(hashes);
    } catch (_) {}
  }

  Future<void> flush() => _writer.flush().catchError((_) {});

  /// 丢弃已不存在文件的哈希。
  void retainOnly(Set<String> existingPaths) {
    hashes.removeWhere((path, _) => !existingPaths.contains(path));
  }

  bool get helperAvailable => helperPath.isNotEmpty && File(helperPath).existsSync();

  /// 增量计算：已算过的跳过。[shouldStop] 返回 true 时立刻停下并保存进度。
  /// 返回是否全部完成。
  ///
  /// [onSpawn]/[onExit] 用来把助手进程的 pid 交给上层，暂停时才能像人脸/文字那样
  /// 直接结束子进程——否则路径早就一次性灌进管道，点暂停要等整批算完才停。
  Future<bool> computeAll(
    List<MediaFile> candidates, {
    required bool Function() shouldStop,
    required void Function(int done, int total) onProgress,
    void Function(String path)? onItem,
    int workers = 4,
    void Function(int pid)? onSpawn,
    void Function(int pid)? onExit,
  }) async {
    final todo = candidates.where((f) => !f.isVideo && !hashes.containsKey(f.fullPath)).toList();
    final start = candidates.length - todo.length;
    var done = 0;
    void report() => onProgress((start + done).clamp(0, candidates.length), candidates.length);
    report();
    if (todo.isEmpty) {
      await save();
      return true;
    }

    if (helperAvailable) {
      await _computeWithHelper(todo, workers, shouldStop, (path) {
        onItem?.call(path);
        done++;
        if (done % 25 == 0 || done == todo.length) report();
        if (done % 1500 == 0) unawaited(save());
      }, onSpawn: onSpawn, onExit: onExit);
    } else {
      const batchSize = 8;
      for (int i = 0; i < todo.length; i += batchSize) {
        if (shouldStop()) {
          await save();
          return false;
        }
        final batch = todo.skip(i).take(batchSize).toList();
        onItem?.call(batch.first.fullPath);
        await Future.wait(batch.map(_hashOne));
        done += batch.length;
        report();
      }
    }
    await save();
    return !shouldStop();
  }

  /// 多进程计算：把待算列表轮流分给每个助手，所有路径一次写入，
  /// 读到一行结果就记一条。单个助手 3 分钟没有输出会被结束，剩余的下次再算。
  Future<void> _computeWithHelper(
    List<MediaFile> todo,
    int workers,
    bool Function() shouldStop,
    void Function(String path) onOne, {
    void Function(int pid)? onSpawn,
    void Function(int pid)? onExit,
  }) async {
    workers = workers.clamp(1, 8);
    final futures = <Future<void>>[];
    for (int w = 0; w < workers; w++) {
      final chunk = [for (int i = w; i < todo.length; i += workers) todo[i].fullPath];
      if (chunk.isEmpty) continue;
      futures.add(_runHelperWorker(chunk, shouldStop, onOne, onSpawn: onSpawn, onExit: onExit));
    }
    await Future.wait(futures);
  }

  Future<void> _runHelperWorker(List<String> paths, bool Function() shouldStop, void Function(String path) onOne,
      {void Function(int pid)? onSpawn, void Function(int pid)? onExit}) async {
    Process process;
    try {
      process = await Process.start(helperPath, helperArgs,
          environment: {'PHOTOCORE_PARENT_PID': '$pid'});
    } catch (_) {
      return;
    }
    onSpawn?.call(process.pid);
    var got = 0;
    // 看门狗：长时间没有输出就结束它，避免一张坏图卡住整个任务
    Timer? watchdog;
    void feed() {
      watchdog?.cancel();
      watchdog = Timer(const Duration(minutes: 3), () => process.kill());
    }
    feed();
    // 暂停看门狗：不管上层有没有拿到 pid，这里每 200ms 看一眼暂停标记，
    // 一按暂停就把助手结束掉。之前只在「所有输出读完之后」才 kill，
    // 相当于整批算完才停，用户点了暂停像没反应。
    final stopWatch = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (shouldStop()) process.kill();
    });
    final stdoutDone = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).forEach((line) {
      final tab = line.indexOf('\t');
      if (tab <= 0) return;
      final h = _parse64(line.substring(tab + 1));
      if (h != null) hashes[line.substring(0, tab)] = h;
      got++;
      feed();
      onOne(line.substring(0, tab));
    });
    // 报错输出必须持续读走，否则管道满了助手会被卡住
    final stderrDone = process.stderr.drain<void>();
    try {
      // 分小批喂路径：一次灌完的话，暂停瞬间管道理还排着几千行，只能等它吃完。
      for (int i = 0; i < paths.length; i += 64) {
        if (shouldStop() || got >= paths.length) break;
        for (final p in paths.skip(i).take(64)) {
          process.stdin.writeln(p);
        }
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      await process.stdin.close();
    } catch (_) {}
    await stdoutDone;
    await stderrDone;
    stopWatch.cancel();
    watchdog?.cancel();
    if (shouldStop()) process.kill();
    await process.exitCode.timeout(const Duration(seconds: 10), onTimeout: () {
      process.kill();
      return -1;
    });
    onExit?.call(process.pid);
  }

  /// 兜底的 Dart 实现（在没有助手时使用），单张最多等 15 秒。
  Future<void> _hashOne(MediaFile file) async {
    try {
      final bytes = await File(file.fullPath).readAsBytes().timeout(const Duration(seconds: 15));
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 9, targetHeight: 8);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      codec.dispose();
      if (data == null) return;
      final rgba = data.buffer.asUint8List();
      final lum = List<int>.generate(72, (i) {
        final o = i * 4;
        return rgba[o] * 299 + rgba[o + 1] * 587 + rgba[o + 2] * 114;
      });
      var value = 0;
      for (int y = 0; y < 8; y++) {
        for (int x = 0; x < 8; x++) {
          if (lum[y * 9 + x] > lum[y * 9 + x + 1]) value |= 1 << (y * 8 + x);
        }
      }
      hashes[file.fullPath] = value;
    } catch (_) {
      // 解码失败的文件不记录，下次会重试
    }
  }

  /// 16 进制 → 64 位整数（超过 63 位时按 64 位回绕，与助手输出一致）
  static int? _parse64(String hex) {
    if (hex.isEmpty) return null;
    if (hex.startsWith('-')) return int.tryParse(hex, radix: 16);
    var v = 0;
    for (final c in hex.codeUnits) {
      final d = c >= 0x30 && c <= 0x39 ? c - 0x30 : (c | 0x20) - 0x61 + 10;
      if (d < 0 || d > 15) return null;
      v = (v << 4) | d;
    }
    return v;
  }

  /// 汉明距离：0 表示几乎相同，越大越不相似。
  static int distance(int a, int b) {
    var x = a ^ b;
    var count = 0;
    while (x != 0) {
      x &= x - 1;
      count++;
    }
    return count;
  }

  /// 与 [target] 最相似的照片，按距离从小到大。
  List<(MediaFile, int)> findSimilar(MediaFile target, List<MediaFile> pool,
      {int limit = 24, int maxDistance = 14}) {
    final t = hashes[target.fullPath];
    if (t == null) return [];
    final scored = <(MediaFile, int)>[];
    for (final f in pool) {
      if (f.fullPath == target.fullPath) continue;
      final h = hashes[f.fullPath];
      if (h == null) continue;
      final d = distance(t, h);
      if (d <= maxDistance) scored.add((f, d));
    }
    scored.sort((a, b) => a.$2.compareTo(b.$2));
    return scored.take(limit).toList();
  }

  /// 重复/连拍分组：距离不超过 [threshold] 的归为一组。在后台线程计算。
  Future<List<List<String>>> duplicateGroupPaths(List<MediaFile> pool, {int threshold = 6}) async {
    final paths = [for (final f in pool) if (hashes.containsKey(f.fullPath)) f.fullPath];
    if (paths.length < 2) return const [];
    final subset = {for (final p in paths) p: hashes[p]!};
    return Isolate.run(() => _groupPaths(subset, threshold));
  }
}

/// 重复/连拍分组（代表图聚类）。先按键值分桶，只在桶内和「组代表」比较。
///
/// 以前用的是并查集：A 像 B、B 像 C 就连成一串，传递给整批同一天的截图，
/// 结果出现「367 张算一组重复」这种没法用的结果。现在每张照片只跟已有组的
/// 代表图比，差得远就自己当代表，组内任意两张的差距都不会超过阈值。
List<List<String>> _groupPaths(Map<String, int> hashes, int threshold) {
  final groups = <String, List<String>>{}; // 代表图 -> 成员
  final buckets = <int, List<String>>{}; // 字节桶 -> 代表图

  int bucketKey(int h, int k) => (k << 8) | ((h >> (k * 8)) & 0xff);

  for (final p in hashes.keys) {
    final h = hashes[p]!;
    String? best;
    var bestD = threshold + 1;
    for (int k = 0; k < 8; k++) {
      final cand = buckets[bucketKey(h, k)];
      if (cand == null) continue;
      for (final l in cand) {
        final d = SimilarityEngine.distance(h, hashes[l]!);
        if (d <= threshold && d < bestD) {
          best = l;
          bestD = d;
          if (d == 0) break;
        }
      }
      if (bestD == 0) break;
    }
    if (best == null) {
      groups[p] = [p];
      for (int k = 0; k < 8; k++) {
        buckets.putIfAbsent(bucketKey(h, k), () => []).add(p);
      }
    } else {
      groups[best]!.add(p);
    }
  }
  final result = groups.values.where((g) => g.length > 1).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  return result;
}
