/// 实况实验室的真机测试：拿真实库里的动态照片跑一遍"拆开 → 再粘回去"，
/// 断言拆出来的视频和粘回去的视频**逐字节一致**——这是唯一能证明
/// "转换没有损坏内容"的硬指标，而不是"文件生成成功了"。
///
/// 需要真实库（默认读 scan-cache.json 找一个实况样本），在没有照片的机器上会跳过。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/motion_lab.dart';

void main() {
  final home = Platform.environment['HOME'] ?? '';
  final cache = File('$home/Library/Application Support/相册小帮手/scan-cache.json');
  final outRoot = Directory.systemTemp.createTempSync('motion_lab_test_');

  String? sample;
  if (cache.existsSync()) {
    final text = cache.readAsStringSync();
    // 不解析整个 JSON（7MB），直接扫第一个有 motionVideoLength 的路径
    final m = RegExp(r'"fullPath":"([^"]+)"').allMatches(text);
    final len = RegExp(r'"motionVideoLength":(\d+)').allMatches(text);
    if (len.isNotEmpty) {
      final firstLen = int.parse(len.first.group(1)!);
      if (firstLen > 1000) {
        for (final match in m) {
          final p = match.group(1)!.replaceAll(r'\/', '/');
          if (File(p).existsSync()) {
            // 确认这个文件确实是动态照片（末尾能切出视频）
            final span = MotionLab.findAppendedVideo(File(p).readAsBytesSync());
            if (span != null) {
              sample = p;
              break;
            }
          }
        }
      }
    }
  }

  test('安卓 → 苹果：拆出静态图与视频，静态图写入配对标识符', () async {
    if (sample == null) {
      markTestSkipped('这台机器上没有实况样本');
      return;
    }
    final dir = '${outRoot.path}/ios';
    final r = await MotionLab.androidToApple(sample, dir);
    expect(r.ok, isTrue, reason: r.message);
    expect(File(r.stillOut!).existsSync(), isTrue);
    expect(File(r.videoOut!).existsSync(), isTrue);

    final still = File(r.stillOut!).readAsBytesSync();
    // JPEG 头尾都得完整
    expect(still[0], 0xFF);
    expect(still[1], 0xD8);
    expect(still[still.length - 2], 0xFF);
    expect(still[still.length - 1], 0xD9);
    expect(String.fromCharCodes(still).contains('ContentIdentifier'), isTrue);
    // 视频文件必须能从 ftyp 开始读
    final video = File(r.videoOut!).readAsBytesSync();
    expect(String.fromCharCodes(video.sublist(4, 8)), 'ftyp');
  });

  test('苹果 → 安卓：粘回动态照片，视频逐字节一致', () async {
    if (sample == null) {
      markTestSkipped('这台机器上没有实况样本');
      return;
    }
    final iosDir = '${outRoot.path}/ios2';
    final r1 = await MotionLab.androidToApple(sample, iosDir);
    expect(r1.ok, isTrue, reason: r1.message);
    final originalVideo = File(r1.videoOut!).readAsBytesSync();

    final androidDir = '${outRoot.path}/android';
    final r2 = await MotionLab.appleToAndroid(r1.stillOut!, r1.videoOut!, androidDir);
    expect(r2.ok, isTrue, reason: r2.message);

    final info = MotionLab.inspect(r2.stillOut!);
    expect(info['motionPhotoTag'], isTrue);
    expect(info['microVideoTag'], isTrue);

    // 关键断言：粘回去的视频段和原始视频一模一样
    final composed = File(r2.stillOut!).readAsBytesSync();
    final start = info['videoStart'] as int;
    final len = info['videoLength'] as int;
    final extracted = composed.sublist(start, start + len);
    expect(extracted.length, originalVideo.length);
    var firstDiff = -1;
    for (var i = 0; i < extracted.length; i++) {
      if (extracted[i] != originalVideo[i]) {
        firstDiff = i;
        break;
      }
    }
    expect(firstDiff, -1, reason: '粘回去的视频和原视频不一致（第 $firstDiff 个字节开始不同）');
  });

  test('识别工具能区分普通照片和动态照片', () {
    if (sample == null) {
      markTestSkipped('这台机器上没有实况样本');
      return;
    }
    final info = MotionLab.inspect(sample);
    expect(info['videoStart'], isNotNull);
    expect((info['videoLength'] as int) > 1024, isTrue);
    // 一张普通的 JPEG 不该被认成动态照片
    final plain = Directory('${outRoot.path}/ios');
    if (plain.existsSync()) {
      final jpg = plain.listSync().whereType<File>().firstWhere((f) => f.path.endsWith('.jpg'));
      final plainInfo = MotionLab.inspect(jpg.path);
      expect(plainInfo['videoStart'], isNull);
    }
  });

  tearDownAll(() {
    try {
      outRoot.deleteSync(recursive: true);
    } catch (_) {}
  });
}
