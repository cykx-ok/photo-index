import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/motion_batch.dart';
import 'package:photo_index_app/motion_lab.dart';
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/store.dart';

MotionConvertResult converted(String input, String dir) => MotionConvertResult(
  input: input,
  ok: true,
  message: '好了',
  stillOut: '$dir/${File(input).uri.pathSegments.last}',
);

void main() {
  test('中途暂停只等待当前文件，恢复不重复也不替换批次', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final seen = <(String, String)>[];
    var directories = 0;
    final batch = MotionBatch(
      createOutput: () async => '/out/${++directories}',
      splitFile: (path, output) async {
        seen.add((path, output));
        if (path == 'first') {
          entered.complete();
          await release.future;
        }
        return converted(path, output);
      },
    );
    addTearDown(batch.dispose);

    final running = batch.split(['first', 'second', 'third', 'second']);
    await entered.future;
    batch.pause();
    batch.pause();
    expect(batch.phase, MotionBatchPhase.pausing);
    expect(batch.current, 'first');
    await batch.split(['must not replace']);
    await batch.resume();
    release.complete();
    await running;
    expect(batch.phase, MotionBatchPhase.paused);
    expect(batch.processed, 1);
    expect(batch.remaining, 2);
    expect(batch.canArchive, isFalse);
    await batch.split(['still must not replace']);
    await batch.resume();
    await batch.resume();
    expect(seen, [
      ('first', '/out/1'),
      ('second', '/out/1'),
      ('third', '/out/1'),
    ]);
    expect(batch.phase, MotionBatchPhase.done);
    expect(batch.successes, 3);
    expect(batch.outputDirectory, '/out/1');
    expect(batch.lastSplitDirectory, '/out/1');
  });

  test('任务末项完成优先于暂停请求，不产生空断点', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final batch = MotionBatch(
      createOutput: () async => '/out',
      splitFile: (path, output) async {
        entered.complete();
        await release.future;
        return converted(path, output);
      },
    );
    addTearDown(batch.dispose);
    final running = batch.split(['only']);
    await entered.future;
    batch.pause();
    release.complete();
    await running;
    expect(batch.phase, MotionBatchPhase.done);
    expect(batch.remaining, 0);
  });

  test('异常按项目记录，成功计数不受最近 80 条限制，只重试失败文件', () async {
    final seen = <String>[];
    var fail = true;
    final batch = MotionBatch(
      createOutput: () async => '/out',
      splitFile: (path, output) async {
        seen.add(path);
        if (fail && path == '0') throw const FileSystemException('unreadable');
        if (fail && path == '1') throw const FormatException('truncated');
        return converted(path, output);
      },
    );
    addTearDown(batch.dispose);
    await batch.split(List.generate(100, (index) => '$index'));
    expect(batch.phase, MotionBatchPhase.done);
    expect(batch.processed, 100);
    expect(batch.successes, 98);
    expect(batch.failures, 2);
    expect(batch.recent, hasLength(80));
    expect(batch.recentFailures.map((result) => result.input), ['1', '0']);
    expect(batch.canRetry, isTrue);

    fail = false;
    seen.clear();
    await batch.retryFailed();
    expect(seen, ['0', '1']);
    expect(batch.successes, 2);
    expect(batch.failures, 0);
    expect(batch.outputDirectory, '/out');
  });

  test('合成匹配同名 MOV／MP4，拒绝歧义与符号链接，补齐文件后可重试', () async {
    final source = await Directory.systemTemp.createTemp(
      'motion-batch-source-',
    );
    addTearDown(() => source.delete(recursive: true));
    for (final name in [
      'Good.JpEg',
      'good.MOV',
      'Both.jpg',
      'both.mov',
      'both.mp4',
      'Missing.jpg',
      'Fake.jpg',
      'Skip.heic',
    ]) {
      await File('${source.path}/$name').writeAsString(name);
    }
    await Link('${source.path}/Fake.mov').create('${source.path}/good.MOV');
    final pairs = <(String, String)>[];
    final outputs = <String>[];
    final batch = MotionBatch(
      createOutput: () async => '/out',
      composePair: (photo, video, output) async {
        pairs.add((
          File(photo).uri.pathSegments.last,
          File(video).uri.pathSegments.last,
        ));
        outputs.add(output);
        return converted(photo, output);
      },
    );
    addTearDown(batch.dispose);

    await batch.compose(source.path);
    expect(batch.total, 4);
    expect(pairs, [('Good.JpEg', 'good.MOV')]);
    expect(batch.failures, 3);
    expect(
      batch.recentFailures.any((result) => result.message.contains('多个')),
      isTrue,
    );
    await File('${source.path}/both.mov').delete();
    await File('${source.path}/Missing.mp4').writeAsString('new pair');
    await batch.retryFailed();
    expect(pairs.skip(1), [
      ('Both.jpg', 'both.mp4'),
      ('Missing.jpg', 'Missing.mp4'),
    ]);
    expect(outputs, everyElement('/out'));
    expect(batch.failures, 1);
    expect(batch.sourceDirectory, source.path);
  });

  test('无效目录和输出目录错误解除锁定，可以重新开始', () async {
    final source = await Directory.systemTemp.createTemp('motion-batch-empty-');
    addTearDown(() => source.delete(recursive: true));
    var shouldFail = true;
    final batch = MotionBatch(
      createOutput: () async {
        if (shouldFail) throw const FileSystemException('no access');
        return '/out';
      },
      splitFile: (input, out) async => converted(input, out),
    );
    addTearDown(batch.dispose);
    await batch.compose('${source.path}/absent');
    expect(batch.phase, MotionBatchPhase.error);
    expect(batch.issue, contains('访问权限'));
    await batch.compose(source.path);
    expect(batch.issue, contains('没有 JPEG'));
    await batch.split(['first']);
    expect(batch.issue, contains('写入权限'));
    expect(batch.canStart, isTrue);
    shouldFail = false;
    await batch.split(['first']);
    expect(batch.issue, isNull);
    expect(batch.successes, 1);
  });

  test('打包持有任务锁，失败后可重试，结束清空只清内存', () async {
    final archiving = Completer<String?>();
    final batch = MotionBatch(
      createOutput: () async => '/out',
      splitFile: (file, out) async => converted(file, out),
      createArchive: (out) => archiving.future,
    );
    addTearDown(batch.dispose);
    await batch.split(['first']);
    final pending = batch.archive();
    expect(batch.archiving, isTrue);
    expect(batch.canStart, isFalse);
    await batch.split(['ignored']);
    archiving.complete(null);
    await pending;
    expect(batch.canArchive, isTrue);
    expect(batch.archiveIssue, contains('打包失败'));
    expect(batch.recent.single.input, 'first');
    batch.reset();
    expect(batch.archiveIssue, isNull);
    expect(batch.phase, MotionBatchPhase.idle);
    expect(batch.lastSplitDirectory, isNull);
  });

  test('图库计数同时排除苹果配对照和 HEIC，不把它们当成可拆分项', () {
    MediaFile file(String suffix, String platform) =>
        MediaFile(
            name: 'photo$suffix',
            fullPath: '/demo/$platform$suffix',
            relPath: 'photo$suffix',
            size: 100,
            suffix: suffix,
            modified: DateTime(2026),
          )
          ..isMotion = true
          ..motionPlatform = platform;
    final state = AppState(JobManager(File('/unused/jobs.json')))
      ..files = [
        file('.jpg', 'Android'),
        file('.jpg', 'iOS'),
        file('.heic', 'iOS'),
        file('.jpeg', ''),
      ];
    addTearDown(state.dispose);
    expect(state.motionAndroidCount, 1);
    expect(state.motionIosCount, 2);
    expect(state.motionSplittableCount, 2);
  });
}
