import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_index_app/brand.dart';
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/main.dart';
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/store.dart';
import 'package:photo_index_app/views.dart';

MediaFile video(String name) => MediaFile(
  name: name,
  fullPath: '/demo/$name',
  relPath: name,
  size: 1024,
  suffix: '.mov',
  modified: DateTime(2025, 6, 1),
);

void main() {
  final files = [video('Summer.mov'), video('Winter.mov')];

  test('昼夜主题的正文、辅助文字和主按钮可读', () {
    for (final brightness in Brightness.values) {
      final colors = seaColors(brightness);
      for (final pair in [
        (colors.onSurface, colors.surface),
        (colors.outline, colors.surfaceContainerLow),
        (colors.onPrimary, colors.primary),
      ]) {
        final luminance = [
          pair.$1.computeLuminance(),
          pair.$2.computeLuminance(),
        ]..sort();
        expect(
          (luminance.last + 0.05) / (luminance.first + 0.05),
          greaterThanOrEqualTo(4.5),
        );
      }
    }
  });

  test('连续搜索、退格、切换范围和等量换库不复用过期结果', () {
    final state = AppState(JobManager(File('/demo/jobs.json')))
      ..files = files
      ..ocr = {files.first.fullPath: '冬天', files.last.fullPath: '夏天'};
    expect(state.byPath(files.first.fullPath), same(files.first));
    state.query = '2025';
    expect(state.visible, files);
    state.query = '2025 sum';
    expect(state.visible, [files.first]);
    state.query = '2025 summerx';
    expect(state.visible, isEmpty);
    state.query = '2025';
    expect(state.visible, files);
    state.photoKind = 'image';
    expect(state.visible, isEmpty);
    state.photoKind = 'video';
    expect(state.visible, files);
    state.section = Section.text;
    state.query = '夏';
    expect(state.visible, [files.last]);
    state.query = '夏天';
    expect(state.visible, [files.last]);
    state.section = Section.photos;
    state.query = '';
    expect(state.visible, files);
    final replacement = [video('Spring.mov'), video('Autumn.mov')];
    state.files = replacement;
    expect(state.visible, replacement);
    expect(state.byPath(files.first.fullPath), isNull);
    expect(state.byPath(replacement.last.fullPath), same(replacement.last));
  });

  test('关键词跨字段匹配，文字页不误匹配文件名', () {
    final state = AppState(JobManager(File('/demo/jobs.json')))
      ..files = files
      ..ocr = {'/demo/Summer.mov': '北京 火车票', '/demo/Winter.mov': '北京'}
      ..query = '  SUMMER   2025 ';
    expect(state.visible, [files.first]);
    state.section = Section.text;
    state.query = 'summer';
    expect(state.visible, isEmpty);
    state.query = '车票 北京';
    expect(state.visible, [files.first]);
  });

  test('日期包含整天，可叠加类型与短语；文字页不受图库日期影响', () {
    final early = video('Sun Hill.mov')
      ..dateTaken = DateTime(2025, 3, 30, 23, 59);
    final late = video('Hill Sun.mov')..dateTaken = DateTime(2025, 3, 31);
    final state = AppState(JobManager(File('/demo/jobs.json')))
      ..files = [early, late]
      ..ocr = {late.fullPath: '一张 晚霞'}
      ..query = 'sun hill';
    expect(state.visible, [early, late]);
    state.query = '"sun hill"';
    expect(state.visible, [early]);
    state.query = 'hill';
    state.selectedPath = late.fullPath;
    state.setPhotoDates(DateTime(2025, 3, 30), DateTime(2025, 3, 30));
    expect(state.selectedPath, isNull);
    expect(state.visible, [early]);
    state.setPhotoKind('image');
    expect(state.visible, isEmpty);
    state.setPhotoKind('video');
    expect(state.visible, [early]);
    state.section = Section.text;
    state.query = '晚霞';
    expect(state.visible, [late]);
    state.section = Section.photos;
    state.query = '';
    state.setPhotoDates(null, null);
    expect(state.visible, [early, late]);
  });

  testWidgets('首次使用：取消选择保留路径，选好后可以扫描', (tester) async {
    appState.loaded = true;
    const channel = MethodChannel('photo_index/folders');
    final messenger = tester.binding.defaultBinaryMessenger;
    String? chosen;
    messenger.setMockMethodCallHandler(channel, (call) async => chosen);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const PhotoIndexApp());
    expect(find.text('菜鱼照片小助手'), findsOneWidget);
    expect(
      Theme.of(tester.element(find.byType(SeaBanner))).brightness,
      Brightness.dark,
    );
    await tester.tap(find.text('选择照片文件夹'));
    await tester.pumpAndSettle();
    expect(find.text('开始扫描'), findsNothing);
    chosen = '/demo';
    await tester.tap(find.text('浏览…'));
    await tester.pumpAndSettle();
    expect(find.text('/demo'), findsOneWidget);
    await tester.tap(find.byTooltip('切换到白天'));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(SeaBanner))).brightness,
      Brightness.light,
    );
    expect(find.text('/demo'), findsOneWidget);
    await tester.tap(find.byTooltip('切换到深海'));
    await tester.pumpAndSettle();
    expect(find.text('开始扫描'), findsOneWidget);
  });

  testWidgets('清除取消待执行的搜索，零结果可恢复', (tester) async {
    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    appState
      ..loaded = true
      ..root = '/demo'
      ..files = files
      ..byDay = false
      ..setupPrompt = false;
    await tester.pumpWidget(const PhotoIndexApp());
    final background = jobs[JobKind.ocr];
    appState.setPhotoDates(DateTime(2025, 6, 1), DateTime(2025, 6, 1));
    await tester.pump();
    await tester.tap(find.byTooltip('清除日期筛选'));
    await tester.pump();
    expect(appState.photoDates, isNull);
    background.begin();
    await tester.pump();
    final grid = tester.widget<PhotoGrid>(find.byType(PhotoGrid));
    background.update(done: 100, total: 200);
    await tester.pump();
    expect(tester.widget<PhotoGrid>(find.byType(PhotoGrid)), same(grid));
    background.finish(JobState.done);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pump();
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(appState.query, isEmpty);
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('没有找到匹配的项目'), findsOneWidget);
    await tester.tap(find.text('显示全部'));
    await tester.pumpAndSettle();
    expect(appState.visible, files);
    expect(find.text('missing'), findsNothing);
    await tester.tap(find.byTooltip('缩略图大小'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<double>, '紧凑'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PhotoGrid>(find.byType(PhotoGrid)).thumbnailExtent,
      120,
    );
    appState.select(files.first.fullPath);
    await tester.pumpAndSettle();
    expect(find.text('视频信息'), findsOneWidget);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(PhotoGrid))).brightness,
      Brightness.dark,
    );
    await tester.enterText(find.byType(TextField), 'Summer');
    await tester.pump(const Duration(milliseconds: 200));
    expect(appState.visible, [files.first]);
    expect(find.text('视频信息'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('切换到白天'));
    await tester.tap(find.byTooltip('切换到白天'));
    await tester.pumpAndSettle();
    expect(appState.themeMode, 'light');
    expect(find.text('Summer'), findsOneWidget);
    expect(appState.selectedPath, files.first.fullPath);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(appState.query, isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(find.byType(BigPicture), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(BigPicture), findsNothing);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
      isTrue,
    );
    await tester.enterText(find.byType(TextField), 'Winter');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    expect(appState.visible, [files.last]);
    expect(find.text('视频信息'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('日期范围选择器可用，应用后显示可清除的筛选标记', (tester) async {
    tester.view.physicalSize = const Size(1000, 750);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    appState
      ..loaded = true
      ..root = '/demo'
      ..files = files
      ..byDay = false
      ..setupPrompt = false
      ..setPhotoDates(null, null);
    await tester.pumpWidget(const PhotoIndexApp());
    await tester.tap(find.text('日期范围'));
    await tester.pumpAndSettle();
    expect(find.byType(DateRangePickerDialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(DateRangePickerDialog))).pop();
    await tester.pumpAndSettle();
    appState.setPhotoDates(DateTime(2025, 6, 1), DateTime(2025, 6, 1));
    await tester.pump();
    expect(find.byTooltip('清除日期筛选'), findsOneWidget);
    await tester.tap(find.byTooltip('清除日期筛选'));
    await tester.pump();
    expect(appState.photoDates, isNull);
  });

  testWidgets('小窗口多选筛选、逐项移除与零结果恢复', (tester) async {
    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final located = video('located.mov')..gpsLat = 0..gpsLon = 0;
    appState
      ..loaded = true
      ..root = '/demo'
      ..files = [located, video('unknown.mov')]
      ..selectedPath = null
      ..setupPrompt = false
      ..section = Section.photos
      ..resetPhotoFilters();
    await tester.pumpWidget(const PhotoIndexApp());
    await tester.pumpAndSettle();
    Future<void> choose(String label) async {
      await tester.tap(find.byTooltip('更多筛选'));
      await tester.pumpAndSettle();
      final labelFinder = find.text(label).last;
      final item = find.ancestor(
        of: labelFinder,
        matching: find.byWidgetPredicate(
          (widget) => widget is CheckedPopupMenuItem<LibraryFilter>,
        ),
      );
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    await choose('有定位');
    expect(appState.visible, [located]);
    await choose('无 EXIF 日期');
    await tester.tap(find.byTooltip('移除有定位'));
    await tester.pumpAndSettle();
    expect(appState.visible.length, 2);
    await choose('至少 10 MiB');
    expect(appState.visible, isEmpty);
    await tester.tap(find.text('显示全部'));
    await tester.pumpAndSettle();
    expect(appState.filters, isEmpty);
    expect(appState.visible.length, 2);
  });

  testWidgets('大图在当前结果内翻页，不越界', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: BigPicture(item: files.first, files: files),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Summer.mov'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.text('Winter.mov'), findsOneWidget);
    expect(find.byTooltip('下一张（→）'), findsNothing);
    await tester.tap(find.byTooltip('上一张（←）'));
    await tester.pump();
    expect(find.text('Summer.mov'), findsOneWidget);
  });

  testWidgets('详情文本更新和反复预览保留选择能力且不创建编辑框', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    appState
      ..loaded = true
      ..root = '/demo'
      ..files = files
      ..selectedPath = null
      ..section = Section.photos
      ..setupPrompt = false
      ..ocr = {for (final file in files) file.fullPath: '文字 ${file.name}'}
      ..resetPhotoFilters();
    await tester.pumpWidget(const PhotoIndexApp());
    for (var i = 0; i < 12; i++) {
      final file = files[i % files.length];
      appState.select(file.fullPath);
      await tester.pumpAndSettle();
      expect(find.byType(SelectableText), findsNothing);
      expect(find.byType(SelectionArea), findsNWidgets(3));
      expect(find.text('文字 ${file.name}'), findsOneWidget);
      await tester.ensureVisible(find.text('预览'));
      await tester.tap(find.text('预览'));
      await tester.pumpAndSettle();
      expect(find.byType(BigPicture), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(BigPicture), findsNothing);
      expect(tester.takeException(), isNull);
    }
    appState.select(null);
    await tester.pumpAndSettle();
    expect(find.byType(SelectionArea), findsNothing);
  });
}
