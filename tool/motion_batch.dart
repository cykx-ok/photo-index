// 批量把真实库里的动态照片拆成「静态图 + 视频」，用于验证产物体积与耗时。
// 用法：dart run tool/motion_batch.dart [数量]
import 'dart:convert';
import 'dart:io';
import 'package:photo_index_app/motion_lab.dart';

Future<void> main(List<String> args) async {
  final n = int.tryParse(args.isNotEmpty ? args.first : '30') ?? 30;
  final home = Platform.environment['HOME']!;
  final cache = File('$home/Library/Application Support/相册小帮手/scan-cache.json');
  final data = jsonDecode(cache.readAsStringSync()) as Map<String, dynamic>;
  final targets = <String>[];
  for (final e in data.entries) {
    final rec = e.value;
    if (rec is! Map || rec['isMotion'] != true) continue;
    if (!File(e.key).existsSync()) continue;
    targets.add(e.key);
    if (targets.length >= n) break;
  }
  final now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final out = '$home/Pictures/相册导出/实况转换/'
      '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}';
  Directory(out).createSync(recursive: true);
  final sw = Stopwatch()..start();
  var ok = 0, inBytes = 0, outBytes = 0;
  for (final p in targets) {
    final r = await MotionLab.androidToApple(p, out);
    if (r.ok) ok++;
    inBytes += r.inputBytes;
    outBytes += r.outputBytes;
  }
  sw.stop();
  print('转换 $ok/${targets.length} 张，用时 ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} 秒 '
      '（${(sw.elapsedMilliseconds / targets.length).toStringAsFixed(0)} ms/张）');
  print('输入 ${(inBytes / 1048576).toStringAsFixed(1)} MB → 输出 ${(outBytes / 1048576).toStringAsFixed(1)} MB');
  print('输出目录 $out');
}
