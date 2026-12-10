// 实况转换的端到端自检（普通 Dart 脚本，不走 flutter test：
// 环境里 flutter test 偶尔会卡在 frontend_server 锁上，自检不该被它拖住）。
import 'dart:convert';
import 'dart:io';
import 'package:photo_index_app/motion_lab.dart';

void main() {
  final home = Platform.environment['HOME']!;
  final cache = File('$home/Library/Application Support/相册小帮手/scan-cache.json');
  if (!cache.existsSync()) {
    print('没有 scan-cache，跳过');
    exit(0);
  }
  // scan-cache.json 是「路径 → 记录」的大 map
  final data = jsonDecode(cache.readAsStringSync()) as Map<String, dynamic>;
  String? sample;
  for (final e in data.entries) {
    final rec = e.value;
    if (rec is! Map || rec['isMotion'] != true) continue;
    final p = e.key;
    if (!File(p).existsSync()) continue;
    if (MotionLab.findAppendedVideo(File(p).readAsBytesSync()) != null) {
      sample = p;
      break;
    }
  }
  if (sample == null) {
    print('没有找到实况样本');
    exit(1);
  }
  print('样本：$sample  (${(File(sample).lengthSync() / 1048576).toStringAsFixed(1)} MB)');
  final out = Directory.systemTemp.createTempSync('motion_check_').path;

  MotionLab.androidToApple(sample, '$out/ios').then((r1) async {
    print('① 安卓→苹果：ok=${r1.ok}  ${r1.message}');
    if (!r1.ok) exit(1);
    final still = File(r1.stillOut!).readAsBytesSync();
    print('   静态图 ${still.length} 字节，头 ${still[0].toRadixString(16)}${still[1].toRadixString(16)}，'
        '尾 ${still[still.length - 2].toRadixString(16)}${still[still.length - 1].toRadixString(16)}，'
        '含 ContentIdentifier=${String.fromCharCodes(still).contains('ContentIdentifier')}');
    final video = File(r1.videoOut!).readAsBytesSync();
    print('   视频 ${video.length} 字节，品牌=${String.fromCharCodes(video.sublist(4, 8))}');

    final r2 = await MotionLab.appleToAndroid(r1.stillOut!, r1.videoOut!, '$out/android');
    print('② 苹果→安卓：ok=${r2.ok}  ${r2.message}');
    if (!r2.ok) exit(1);
    final info = MotionLab.inspect(r2.stillOut!);
    print('   合成文件 ${info['bytes']} 字节，视频起点 ${info['videoStart']}，长度 ${info['videoLength']}');
    print('   MotionPhoto 标记=${info['motionPhotoTag']}  MicroVideo 标记=${info['microVideoTag']}');

    final composed = File(r2.stillOut!).readAsBytesSync();
    final start = info['videoStart'] as int;
    final len = info['videoLength'] as int;
    final extracted = composed.sublist(start, start + len);
    var diff = -1;
    for (var i = 0; i < extracted.length; i++) {
      if (extracted[i] != video[i]) {
        diff = i;
        break;
      }
    }
    print('③ 往返一致性：${diff == -1 && extracted.length == video.length ? '通过（视频逐字节相同）' : '失败（第 $diff 字节起不同）'}');

    final plain = File(r1.stillOut!).lengthSync();
    print('④ 体积：原文件 ${(File(sample!).lengthSync() / 1024).round()} KB，'
        '拆开后静态图 ${(plain / 1024).round()} KB + 视频 ${(video.length / 1024).round()} KB，'
        '粘回 ${(composed.length / 1024).round()} KB');
    Directory(out).deleteSync(recursive: true);
    exit(0);
  });
}
