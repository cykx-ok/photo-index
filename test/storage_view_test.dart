import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/store.dart';
import 'package:photo_index_app/views.dart';

class _DemoState extends AppState {
  _DemoState() : super(JobManager(File('/demo/jobs.json')));

  @override
  Future<List<StorageItem>> storageItems() async => const [
    StorageItem('缩略图缓存', 2048, key: 'thumbs'),
    StorageItem('其他', 4096),
    StorageItem('导出副本', 1024, isCache: false, key: 'export'),
  ];
}

MediaFile media(String path, int size) => MediaFile(
  name: path.split('/').last,
  relPath: path,
  fullPath: '/demo/$path',
  size: size,
  suffix: path.substring(path.lastIndexOf('.')),
  modified: DateTime(2025, 3),
);

void main() {
  test('空间统计区分实况和视频，图库替换后丢弃旧计算', () async {
    final state = _DemoState()..root = '/demo';
    state.files = [media('old.jpg', 999)];
    final pending = state.prepareStorage();
    final movie = media('album/movie.mov', 100);
    state.files = [
      movie,
      media('album/live.jpg', 50)..isMotion = true..model = 'Phone',
      for (var index = 1; index <= 5; index++) media('$index.jpg', index),
    ];
    await pending;
    expect(state.storageReady, isFalse);
    await state.prepareStorage();
    expect(state.totalPhotoBytes, 165);
    expect(state.bytesByKind, {'普通图片': 15, '实况照片': 50, '视频': 100});
    expect(state.countsByKind, {'普通图片': 5, '实况照片': 1, '视频': 1});
    expect(state.bytesByFolder().first.value, 150);
    expect(state.bytesByDevice().first.key, 'Phone');
    expect(state.bytesByMonth().single, (month: '2025-03', bytes: 165, count: 7));
    expect(state.biggestFiles().first, same(movie));
    expect(state.biggestFiles().map((file) => file.size), [100, 50, 5, 4, 3]);
  });

  testWidgets('设置页仅统计可清理缓存，大文件预览后保留分类', (tester) async {
    tester.view.physicalSize = const Size(704, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _DemoState()..root = '/demo'..files = [media('album/movie.mov', 8192)];
    await tester.runAsync(state.prepareStorage);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SettingsView(state: state, onToast: (_) {}))));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('大文件'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('2 KB'), findsOneWidget);
    await tester.tap(find.text('大文件'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('movie.mov'));
    await tester.tap(find.text('movie.mov'));
    await tester.pumpAndSettle();
    expect(find.byType(BigPicture), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('movie.mov'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
