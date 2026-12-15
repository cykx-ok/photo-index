import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/motion_lab.dart';

void main() {
  final still = File('test/fixtures/motion/still.jpg');
  final clip = File('test/fixtures/motion/sample.mp4');
  late Directory output;

  setUp(() async {
    output = await Directory.systemTemp.createTemp('caiyu-motion-test-');
  });
  tearDown(() => output.delete(recursive: true));

  test('实况合成、拆分保留视频字节和原始文件', () async {
    final stillBytes = await still.readAsBytes();
    final clipBytes = await clip.readAsBytes();
    final combined = await MotionLab.appleToAndroid(
      still.path,
      clip.path,
      output.path,
    );
    expect(combined.ok, isTrue, reason: combined.message);
    expect(
      MotionLab.inspect(combined.stillOut!)['videoLength'],
      clipBytes.length,
    );
    final result = await MotionLab.androidToApple(
      combined.stillOut!,
      '${output.path}/拆分',
    );
    expect(result.ok, isTrue, reason: result.message);
    expect(await File(result.videoOut!).readAsBytes(), clipBytes);
    expect(MotionLab.inspect(result.stillOut!)['videoStart'], isNull);
    expect(await still.readAsBytes(), stillBytes);
    expect(await clip.readAsBytes(), clipBytes);
  }, skip: !Platform.isMacOS);

  test('同名输出不覆盖先前结果', () async {
    final first = await MotionLab.appleToAndroid(
      still.path,
      clip.path,
      output.path,
    );
    expect(first.ok, isTrue, reason: first.message);
    final before = await File(first.stillOut!).readAsBytes();
    final second = await MotionLab.appleToAndroid(
      still.path,
      clip.path,
      output.path,
    );
    expect(second.ok, isTrue, reason: second.message);
    expect(second.stillOut, isNot(first.stillOut));
    expect(await File(first.stillOut!).readAsBytes(), before);
  }, skip: !Platform.isMacOS);

  test('普通 JPEG 和损坏视频不发布输出', () async {
    expect(MotionLab.inspect(still.path)['videoStart'], isNull);
    final truncated = File('${output.path}/truncated.mp4');
    await truncated.writeAsBytes((await clip.readAsBytes()).take(24).toList());
    final target = '${output.path}/out';
    expect(
      (await MotionLab.appleToAndroid(still.path, truncated.path, target)).ok,
      isFalse,
    );
    expect((await MotionLab.androidToApple(still.path, target)).ok, isFalse);
    expect(await Directory(target).exists(), isFalse);
  });
}
