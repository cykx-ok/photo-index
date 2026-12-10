import 'dart:io';
import 'package:photo_index_app/scanner.dart';

void main() async {
  final path = '${Platform.environment['HOME']}/Pictures/相册';
  final r = await scanDirectory(path, cache: {});
  final imgs = r.files.where((f) => !f.isVideo).toList();
  final gps = imgs.where((f) => f.gpsLat != null).toList();
  final lens = imgs.where((f) => f.lens != null).toList();
  final cam = imgs.where((f) => f.fNumber != null).toList();
  print('图片 ${imgs.length}，带 GPS ${gps.length}，有镜头 ${lens.length}，有拍摄参数 ${cam.length}');
  for (final f in gps.take(3)) print('GPS ${f.name} ${f.gpsLat}, ${f.gpsLon}');
  for (final f in cam.take(3)) print('CAM ${f.name} ${f.model} ${f.lens} f/${f.fNumber} 1/${(1 / (f.exposureSec ?? 1)).round()}s ISO ${f.iso} ${f.focalMm}mm');
  final devs = <String, int>{};
  for (final f in imgs) { final k = '${f.make ?? '?'} ${f.model ?? ''}'.trim(); devs[k] = (devs[k] ?? 0) + 1; }
  final top = devs.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  print('设备 TOP: ${top.take(6).map((e) => '${e.key}=${e.value}').join(' | ')}');
  final kinds = <String, int>{};
  for (final f in r.files) { final k = f.isVideo ? '视频' : (f.isMotion ? '实况' : '普通'); kinds[k] = (kinds[k] ?? 0) + 1; }
  print('类型: $kinds');
}
