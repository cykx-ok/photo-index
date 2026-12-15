import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/mobile/similar.dart';
import 'package:photo_index_app/mobile/state.dart';
import 'package:photo_index_app/scanner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('批量暂停只影响运行项，任务检查点持久化后可继续', () async {
    final directory = await Directory.systemTemp.createTemp('photo-jobs-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/jobs.json');
    final manager = JobManager(file);
    final release = Completer<void>();
    final entered = Completer<void>();
    var started = 0;
    for (final kind in [JobKind.face, JobKind.ocr]) {
      manager.register(kind, (job) async {
        job.update(done: 7, total: 24);
        if (++started == 2) entered.complete();
        await release.future;
        job.finish(job.shouldStop ? JobState.paused : JobState.done);
      });
    }
    final running = [manager.start(JobKind.face), manager.start(JobKind.ocr)];
    await entered.future;
    manager.pauseAll();
    manager.pauseAll();
    expect(manager[JobKind.face].shouldStop, isTrue);
    expect(manager[JobKind.ocr].shouldStop, isTrue);
    expect(manager[JobKind.scan].state, JobState.idle);
    release.complete();
    await Future.wait(running);
    final restored = JobManager(file);
    await restored.ready;
    expect(restored[JobKind.face].state, JobState.paused);
    expect(restored[JobKind.ocr].done, 7);
    restored.register(JobKind.ocr, (job) async {
      expect(job.shouldStop, isFalse);
      expect(job.done, 7);
      job.finish(JobState.done);
    });
    await restored.start(JobKind.ocr);
    expect(restored[JobKind.ocr].done, 24);
  });

  test('解析批次中断后，继续扫描复用已读的样片', () async {
    final directory = await Directory.systemTemp.createTemp('photo-scan-');
    addTearDown(() => directory.delete(recursive: true));
    await Future.wait(
      List.generate(
        40,
        (index) =>
            File('test/fixtures/motion/still.jpg')
                .copy('${directory.path}/sample-$index.jpg'),
      ),
    );
    final cache = <String, Map<String, dynamic>>{};
    var stop = false;
    final partial = await scanDirectory(
      directory.path,
      cache: cache,
      shouldStop: () => stop,
      onProgress: (done, total) {
        if (done > total ~/ 5) stop = true;
      },
    );
    expect(partial.stopped, isTrue);
    expect(cache, hasLength(32));
    final resumed = await scanDirectory(directory.path, cache: cache);
    expect(resumed.cacheHits, 32);
    expect(resumed.refreshed, 8);
    expect(resumed.files, hasLength(40));
  });

  test('暂停后所有等待者都能被继续或取消唤醒，任务不跨实例泄漏', () async {
    const channel = MethodChannel('photoindex/media');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final state = MobileState();
    state.jobStart('motion', '扫描实况', 5);
    expect(MobileState().jobs, isEmpty);
    for (final cancel in [false, true]) {
      await state.jobTogglePause('motion');
      var completed = 0;
      final workers = List.generate(4, (index) async {
        await state.waitIfPaused('motion');
        completed++;
      });
      await Future<void>.delayed(Duration.zero);
      expect(completed, 0);
      if (cancel) {
        state.jobCancel('motion');
      } else {
        await state.jobTogglePause('motion');
      }
      await Future.wait(workers);
      expect(completed, 4);
    }
    state.jobEnd('motion');
    expect(state.jobs['motion']!.note, '已停止');
  });

  test('中断目录扫描保留旧索引，继续时仍可命中缓存', () async {
    final directory = await Directory.systemTemp.createTemp(
      'photo-index-pause',
    );
    addTearDown(() => directory.delete(recursive: true));
    final cache = <String, Map<String, dynamic>>{};
    await File('${directory.path}/old.png').writeAsBytes([1]);
    final first = await scanDirectory(directory.path, cache: cache);
    await File('${directory.path}/new.png').writeAsBytes([2]);
    final partial = await scanDirectory(
      directory.path,
      cache: cache,
      previousFiles: first.files,
      shouldStop: () => true,
    );
    expect(partial.stopped, isTrue);
    expect(partial.files, same(first.files));
    expect(cache, hasLength(1));
    final next = await scanDirectory(directory.path, cache: cache);
    expect(next.cacheHits, 1);
    expect(next.files, hasLength(2));
  });

  test('重复指纹合并后仍保留传递相似组', () {
    final hashes = {
      for (var index = 0; index < 10000; index++) 'copy$index': 0,
      'bridge': 255,
      'near': 65535,
      'other': -1,
    };
    final result = clusterHashes(hashes);
    expect(result.single, hasLength(10002));
    expect(result.single, isNot(contains('other')));
  });
}
