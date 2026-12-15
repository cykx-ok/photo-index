import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Thumb;
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/main.dart';
import 'package:photo_index_app/mobile/app.dart';
import 'package:photo_index_app/mobile/theme.dart' as mobile;
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/store.dart' show Section;
import 'package:photo_index_app/views.dart';

void main() {
  testWidgets('导出菜鱼欢迎页、图库和移动端演示', (tester) async {
    final home = Platform.environment['PHOTO_HOME'];
    if (home == null || home.isEmpty) fail('请用 PHOTO_HOME 指定临时目录');
    tester.view.physicalSize = const Size(900, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final font = File('/System/Library/Fonts/Hiragino Sans GB.ttc');
      final bytes = await font.readAsBytes();
      for (final family in ['Roboto', '.AppleSystemUIFont', 'Ahem', 'Hiragino Sans GB']) {
        await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
      final icons = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
      if (await icons.exists()) {
        final data = await icons.readAsBytes();
        await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(data)))).load();
      }
    });
    appState.loaded = true;
    final boundary = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: boundary, child: const PhotoIndexApp()));
    Future<void> capture(String name, {double ratio = 1.5, bool animated = false}) async {
      Future<void> settle() => animated
          ? tester.pump(const Duration(milliseconds: 300))
          : tester.pumpAndSettle();
      await settle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await settle();
      final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await render.toImage(pixelRatio: ratio);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('screenshots/caiyu-$name.png').writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
    }
    await capture('deep-sea');
    await tester.tap(find.byTooltip('切换到白天'));
    await capture('daylight');
    final source = Platform.environment['CAIYU_DEMO'];
    if (source == null) return;
    final photos = Directory(source).listSync().whereType<File>().where((file) => file.path.endsWith('.jpg')).toList()
      ..sort((first, second) => first.path.compareTo(second.path));
    expect(photos.length, 18);
    final records = List.generate(photos.length, (index) {
      final file = photos[index];
      final name = '${index < 6 ? '山野' : index < 12 ? '夏日' : '远方'}_${index + 1}.jpg';
      return MediaFile(name: name, fullPath: file.path, relPath: name,
        size: file.lengthSync(), suffix: '.jpg', modified: DateTime(2026, 6, 21 - index ~/ 6, 16, 59 - index))
        ..isMotion = index % 4 == 0;
    });
    final context = tester.element(find.byType(Scaffold));
    await tester.runAsync(() async {
      for (final file in photos) {
        await precacheImage(ResizeImage(FileImage(file), width: 400), context);
      }
      await precacheImage(FileImage(photos[5]), context);
    });
    tester.view.physicalSize = const Size(1250, 800);
    appState
      ..setupPrompt = false
      ..root = '/demo/旅行相册'
      ..files = records
      ..select(null);
    await capture('library-daylight', ratio: 1);
    await tester.tap(find.byTooltip('切换到深海'));
    await capture('library-deep-sea', ratio: 1);
    final scan = jobs[JobKind.scan];
    final advanceScan = StreamController<void>.broadcast(sync: true);
    jobs.register(JobKind.scan, (job) async {
      job.update(done: job.done == 0 ? 72 : 116, total: 180);
      await advanceScan.stream.first;
      job.finish(job.shouldStop ? JobState.paused : JobState.done, note: '');
    });
    await tester.tap(find.text('任务'));
    await tester.pumpAndSettle();
    final scanCard = find.byKey(const ValueKey('jobcard-scan'));
    Finder scanButton(String label) => find.descendant(
      of: scanCard,
      matching: find.text(label),
    );
    await tester.tap(scanButton('开始'));
    expect(scan.state, JobState.running);
    await capture('task-running', ratio: 1, animated: true);
    await tester.tap(scanButton('暂停'));
    expect(scan.shouldStop, isTrue);
    advanceScan.add(null);
    await tester.pump();
    expect(scan.state, JobState.paused);
    await capture('task-paused', ratio: 1);
    await tester.tap(scanButton('继续'));
    expect(scan.state, JobState.running);
    await capture('task-resumed', ratio: 1, animated: true);
    advanceScan.add(null);
    await advanceScan.close();
    await tester.pumpAndSettle();
    appState.setSection(Section.photos);
    await tester.pumpAndSettle();
    await tester.tap(find.text('平铺'));
    await capture('grid', ratio: 1);
    await tester.enterText(find.byType(TextField), '山野');
    await tester.pump(const Duration(milliseconds: 160));
    await capture('search', ratio: 1);
    final thumb = find.byType(Thumb).at(5);
    await tester.tap(thumb);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(thumb);
    await capture('viewer', ratio: 1);
    expect(find.byType(BigPicture), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    final bytes = [for (final file in photos) file.readAsBytesSync()];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('photoindex/media'), (call) async {
      switch (call.method) {
        case 'permissions':
        case 'requestPermission':
          return {'granted': true, 'partial': false, 'sdk': 34};
        case 'query':
          return [for (final (index, file) in records.indexed) {
            'id': index + 1, 'uri': 'content://demo/$index', 'name': file.name,
            'mime': 'image/jpeg', 'date': file.modified.millisecondsSinceEpoch,
            'size': file.size, 'w': 640, 'h': 427, 'bucket': '旅行相册', 'motion': file.isMotion,
          }];
        case 'thumb':
          return bytes[(call.arguments['id'] as int) - 1];
      }
      return null;
    });
    tester.view.physicalSize = const Size(390, 844);
    mobile.themeMode = 2;
    await tester.pumpWidget(RepaintBoundary(key: boundary, child: const MobileApp()));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await capture('mobile-dark');
    await tester.tap(find.byTooltip('切换到白天'));
    await capture('mobile-light');
  });
}
