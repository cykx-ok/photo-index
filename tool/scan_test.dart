import 'dart:io';
import 'package:photo_index_app/scanner.dart';

void main(List<String> args) async {
  final path = args.isNotEmpty ? args[0] : '${Platform.environment['HOME']}/Pictures/相册';
  final cache = <String, Map<String, dynamic>>{};
  var r = await scanDirectory(path, cache: cache);
  print('首次: ${r.files.length} 张, 耗时 ${r.elapsed.inSeconds}s, 新解析 ${r.refreshed}, 缓存 ${r.cacheHits}');
  r = await scanDirectory(path, cache: cache);
  print('二次: ${r.files.length} 张, 耗时 ${r.elapsed.inSeconds}s, 新解析 ${r.refreshed}, 缓存 ${r.cacheHits}');
  print('实况 ${r.files.where((f) => f.isMotion).length} 张, 厂商: '
      '${r.files.where((f) => f.isMotion).map((f) => f.motionVendor).toSet().join(',')}');
  print('日期来源: ${r.files.fold(<String, int>{}, (m, f) { m[f.dateSource] = (m[f.dateSource] ?? 0) + 1; return m; })}');
}
