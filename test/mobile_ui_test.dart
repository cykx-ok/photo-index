import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_index_app/mobile/app.dart';

const _m = MethodChannel('photoindex/media');

final _png1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

List<Map<String, Object?>> _items(int n) {
  final now = DateTime(2025, 6, 12, 12).millisecondsSinceEpoch;
  return List.generate(n, (i) {
    final isVideo = i % 5 == 0;
    return {
      'id': i + 1,
      'uri': 'content://media/external/images/media/${i + 1}',
      'name': isVideo ? 'VID_$i.mp4' : 'IMG_$i.jpg',
      'mime': isVideo ? 'video/mp4' : 'image/jpeg',
      'date': now - i * 3600 * 1000,
      'size': 2 * 1024 * 1024,
      'w': 4032,
      'h': 3024,
      'bucket': 'Camera',
      'video': isVideo,
      'duration': isVideo ? 12500 : 0,
      'motion': i % 7 == 0,
    };
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(_m, (call) async {
      switch (call.method) {
        case 'permissions':
        case 'requestPermission':
          return <String, Object>{'granted': true, 'partial': false, 'sdk': 34};
        case 'query':
          return _items(24);
        case 'thumb':
          return Uint8List.fromList(_png1x1);
        case 'open':
          return true;
      }
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(_m, null));

  testWidgets('搜索无匹配时可一次恢复完整图库', (tester) async {
    await tester.pumpWidget(const MobileApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '不存在的文件名');
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(find.text('这里没有符合条件的内容'), findsOneWidget);
    await tester.tap(find.text('清除筛选'));
    await tester.pumpAndSettle();
    expect(find.byType(SliverGrid), findsWidgets);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('网格能渲染、按天分组、视频有时长、点开进查看器', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MobileApp());
    await tester.pumpAndSettle(const Duration(seconds: 1));

    expect(find.text('菜鱼照片小助手'), findsOneWidget);
    expect(find.text('24 项'), findsOneWidget);
    await tester.tap(find.byTooltip('切换到白天'));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.text('菜鱼照片小助手'))).brightness, Brightness.light);
    await tester.tap(find.byTooltip('切换到深海'));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.text('菜鱼照片小助手'))).brightness, Brightness.dark);

    final images = find.byType(Image);
    expect(images.evaluate().length, greaterThan(6));

    expect(find.textContaining('0:13'), findsWidgets);

    await tester.tap(images.first);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.textContaining('/24'), findsOneWidget);
  });

  testWidgets('窄屏与平板列数自适应', (tester) async {
    Future<int> colsFor(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 2.0;
      await tester.pumpWidget(const MobileApp());
      await tester.pumpAndSettle(const Duration(seconds: 1));
      final grid = tester.widget<SliverGrid>(find.byType(SliverGrid).first);
      final d = grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      final n = d.crossAxisCount;
      await tester.pumpWidget(const SizedBox());
      return n;
    }

    final phone = await colsFor(const Size(390 * 2, 844 * 2));
    final tablet = await colsFor(const Size(1024 * 2, 1366 * 2));
    addTearDown(tester.view.reset);

    expect(phone, 3);
    expect(tablet, greaterThan(phone));
  });
}
