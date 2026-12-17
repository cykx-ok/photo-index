import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/store.dart';
import 'package:photo_index_app/views.dart';

// 1×1 透明 PNG，避免测试里读图报错
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

void main() {
  testWidgets('分析中刷新人物列表：详情仍跟同一个人，不串到别人', (tester) async {
    final sandbox = Directory.systemTemp.createTempSync('people-live-');
    addTearDown(() => sandbox.deleteSync(recursive: true));
    MediaFile make(String name, int day) {
      final f = File('${sandbox.path}/$name');
      f.writeAsBytesSync(_png);
      return MediaFile(
        name: name,
        fullPath: f.path,
        relPath: name,
        size: 10,
        suffix: '.jpg',
        modified: DateTime(2026, 6, day),
      );
    }

    final a = make('a.jpg', 21);
    final b = make('b.jpg', 20);
    final c = make('c.jpg', 19);
    final jobs = JobManager(File('${sandbox.path}/jobs.json'));
    final state = AppState(jobs);
    addTearDown(() {
      state.dispose();
      jobs.dispose();
    });
    await tester.runAsync(() => jobs.ready);
    jobs[JobKind.face].finish(JobState.done);

    state.files = [a, b, c];
    state.clusters = [
      FaceCluster(1, 2, [a.fullPath, b.fullPath]),
      FaceCluster(40, 3, [a.fullPath, b.fullPath, c.fullPath]),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PeopleView(state: state, onOpen: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('person-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('person-40')), findsOneWidget);

    // 点击第一个人进详情（人物 1）
    await tester.tap(find.byKey(const ValueKey('person-1')));
    await tester.pumpAndSettle();
    expect(find.text('人物 1'), findsOneWidget);
    expect(find.text('2 张'), findsOneWidget);

    // 模拟 PARTIAL 刷新：顺序重排（40 跑到前面），且这个人的照片增加到 3 张
    state.clusters = [
      FaceCluster(40, 3, [a.fullPath, b.fullPath, c.fullPath]),
      FaceCluster(1, 3, [a.fullPath, b.fullPath, c.fullPath]),
    ];
    state.select(a.fullPath); // 触发 notifyListeners
    await tester.pumpAndSettle();

    // 还留在同一个人的详情里，不退回列表，也没跳去“人物 2”
    expect(find.text('人物 1'), findsOneWidget);
    expect(find.text('人物 2'), findsNothing);
    expect(find.text('3 张'), findsOneWidget);

    // 返回后列表按新顺序渲染
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('person-40')), findsOneWidget);
  });
}
