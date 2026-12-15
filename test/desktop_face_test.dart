import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/store.dart';
import 'package:photo_index_app/views.dart';

void main() {
  late Directory sandbox;
  late File jobFile;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('desktop-face-test-');
    jobFile = File('${sandbox.path}/jobs.json');
  });
  tearDown(() => sandbox.delete(recursive: true));

  test('旧版保存的不可用状态不会阻止重新分析', () async {
    await jobFile.writeAsString(
      '{"face":{"state":"unavailable","note":"打开人脸索引库失败"}}',
    );
    final jobs = JobManager(jobFile);
    addTearDown(jobs.dispose);
    await jobs.ready;
    expect(jobs[JobKind.face].state, JobState.error);
    expect(jobs[JobKind.face].note, '打开人脸索引库失败');
    jobs.register(JobKind.face, (job) async => job.finish(JobState.done));
    await jobs.start(JobKind.face);
    expect(jobs[JobKind.face].state, JobState.done);
  });

  testWidgets('人物页显示实际错误，重新检查后可直接重试', (tester) async {
    final jobs = JobManager(jobFile);
    final state = AppState(jobs);
    addTearDown(() {
      state.dispose();
      jobs.dispose();
    });
    await tester.runAsync(() => jobs.ready);
    jobs.markUnavailable(JobKind.face, '没有找到人脸分析引擎');
    var attempts = 0;
    jobs.register(JobKind.face, (job) async {
      attempts++;
      if (attempts == 1) {
        job.finish(JobState.error, note: '人脸模型加载失败：文件损坏');
      } else {
        job.finish(JobState.done, note: '0 位人物');
      }
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PeopleView(state: state, onOpen: (_) {}),
        ),
      ),
    );
    expect(find.text('人脸分析不可用'), findsOneWidget);
    await tester.tap(find.text('重新检查'));
    await tester.pumpAndSettle();
    expect(find.text('人脸分析失败'), findsOneWidget);
    expect(find.text('人脸模型加载失败：文件损坏'), findsOneWidget);
    expect(find.text('没有找到清晰的人脸'), findsNothing);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('没有找到清晰的人脸'), findsOneWidget);
    expect(attempts, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('真实引擎错误可重试，完成后 Dart 读到人物结果', () async {
    expect(EnginePaths.home, Platform.environment['PHOTO_HOME']);
    final home = Directory(EnginePaths.home).resolveSymbolicLinksSync();
    expect(home, startsWith('/private/tmp/photo-face-e2e.'));
    expect(EnginePaths.core, Platform.environment['PHOTOCORE_EXECUTABLE']);
    expect(EnginePaths.faceAvailable, isTrue);
    expect(File(EnginePaths.faceDb).existsSync(), isFalse);

    final jobs = JobManager(jobFile);
    final state = AppState(jobs)..root = '${sandbox.path}/不存在';
    addTearDown(() {
      state.dispose();
      jobs.dispose();
    });
    await jobs.start(JobKind.face);
    final job = jobs[JobKind.face];
    expect(job.state, JobState.error);
    expect(job.note, contains('无法读取照片目录'));
    expect(job.pids, isEmpty);

    final album = await Directory('${sandbox.path}/示例相册').create();
    for (final name in ['旅行 1.jpg', '旅行 2.jpg', '旅行 3.jpg']) {
      await File('test/fixtures/face/astronaut.jpg')
          .copy('${album.path}/$name');
    }
    state.root = album.path;
    state.files = (await scanDirectory(album.path)).files;
    await jobs.start(JobKind.face);
    expect(job.state, JobState.done);
    expect(job.done, 3);
    expect(job.pids, isEmpty);
    expect(state.clusters.single.files, hasLength(3));
  }, skip: Platform.environment['PHOTO_FACE_E2E'] != '1');
}
