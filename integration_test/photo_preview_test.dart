/// PHOTO_HOME=/tmp/photo-preview-home flutter test integration_test/photo_preview_test.dart -d macos
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_index_app/main.dart' as app;
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/store.dart';
import 'package:photo_index_app/views.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Let macOS deliver its initial accessibility state before test leak tracking.
  setUpAll(() async {
    await Future<void>.delayed(const Duration(seconds: 3));
  });

  testWidgets('macOS 真实照片、损坏文件和缺失文件反复打开、切换与关闭', (tester) async {
    final home = Platform.environment['PHOTO_HOME'];
    expect(home, isNotNull);
    expect(home, startsWith('/tmp/'));
    expect(EnginePaths.home, home);
    final album = Directory('$home/preview-fixtures')
      ..createSync(recursive: true);
    final fixture = File(
      '${Directory.current.path}/test/fixtures/face/astronaut.jpg',
    );
    expect(fixture.existsSync(), isTrue);
    fixture.copySync('${album.path}/人物 中文.jpg');
    for (final format in ['png', 'tiff', 'bmp', 'gif', 'heic']) {
      final result = await Process.run('sips', [
        '-s',
        'format',
        format,
        fixture.path,
        '--out',
        '${album.path}/sample.$format',
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }
    File('${album.path}/损坏.jpg').writeAsStringSync('invalid image');
    File('${album.path}/missing.jpg').writeAsStringSync('removed after setup');
    final paths = [
      '${album.path}/人物 中文.jpg',
      for (final format in ['png', 'tiff', 'bmp', 'gif', 'heic'])
        '${album.path}/sample.$format',
      '${album.path}/损坏.jpg',
      '${album.path}/missing.jpg',
    ];
    File('${album.path}/missing.jpg').deleteSync();
    final files = [
      for (final path in paths)
        MediaFile(
          name: path.split('/').last,
          fullPath: path,
          relPath: path.split('/').last,
          size: File(path).existsSync() ? File(path).lengthSync() : 0,
          suffix: '.${path.split('.').last}',
          modified: DateTime(2026, 12, 16),
        ),
    ];
    app.appState
      ..loaded = true
      ..root = album.path
      ..files = files
      ..selectedPath = null
      ..section = Section.photos
      ..setupPrompt = false
      ..byDay = false
      ..ocr = {for (final file in files) file.fullPath: '识别文本 ${file.name}'}
      ..resetPhotoFilters();
    app.main();
    await tester.pumpAndSettle();
    for (var pass = 0; pass < 3; pass++) {
      for (final file in files) {
        app.appState.select(file.fullPath);
        await tester.pumpAndSettle();
        expect(find.byType(SelectableText), findsNothing);
        expect(find.byType(SelectionArea), findsNWidgets(3));
        await tester.ensureVisible(find.text('预览'));
        await tester.tap(find.text('预览'));
        await tester.pumpAndSettle();
        expect(find.byType(BigPicture), findsOneWidget);
        if (file.fullPath == files.first.fullPath) {
          for (var i = 1; i < files.length; i++) {
            await tester.tap(find.byTooltip('下一张（→）'));
            await tester.pumpAndSettle();
            expect(find.text(files[i].name).last, findsOneWidget);
          }
          expect(find.text('无法预览，用系统应用打开'), findsOneWidget);
          for (var i = files.length - 1; i > 0; i--) {
            await tester.tap(find.byTooltip('上一张（←）'));
            await tester.pumpAndSettle();
          }
        }
        await tester.tap(
          find.descendant(
            of: find.byType(BigPicture),
            matching: find.byTooltip('关闭'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BigPicture), findsNothing);
        expect(tester.takeException(), isNull);
      }
    }
    app.appState.select(null);
    await tester.pumpAndSettle();
    expect(find.byType(SelectionArea), findsNothing);
  }, timeout: const Timeout(Duration(minutes: 8)));
}
