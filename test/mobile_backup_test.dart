import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_index_app/brand.dart';
import 'package:photo_index_app/mobile/media_api.dart';
import 'package:photo_index_app/mobile/shell.dart';
import 'package:photo_index_app/mobile/state.dart';
import 'package:photo_index_app/mobile/theme.dart';

const _media = MethodChannel('photoindex/media');
const _events = MethodChannel('photoindex/backup');
const _uri = 'content://media/external_primary/downloads/24';
final _mediaItems = [
  MediaItem.fromMap({
    'id': 1,
    'uri': 'content://media/external/images/media/1',
    'name': '实况.jpg',
    'motion': true,
    'size': 2 * 1024 * 1024,
  }),
  MediaItem.fromMap({
    'id': 2,
    'uri': 'content://media/external/video/media/2',
    'name': '视频.mp4',
    'video': true,
  }),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Future<Map<String, Object>?> Function() response;
  late PermState permission;

  setUp(() {
    calls = [];
    permission = const PermState(granted: true, sdk: 34);
    response = () async => {
      'name': '菜鱼备份 (1).zip',
      'path': _uri,
      'count': 2,
      'bytes': 2097551,
    };
    messenger.setMockMethodCallHandler(_media, (call) async {
      calls.add(call);
      return switch (call.method) {
        'backupZip' => await response(),
        'share' || 'cancelBackup' || 'pauseBackup' => true,
        'permissions' || 'requestPermission' => {
          'granted': permission.granted,
          'partial': permission.partial,
          'sdk': permission.sdk,
        },
        'query' => <Map<String, Object>>[],
        _ => null,
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_media, null));

  Future<void> openBackup(
    WidgetTester tester, {
    bool daylight = false,
    bool noItems = false,
  }) async {
    themeMode = daylight ? 1 : 2;
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = MobileState()..perm = permission;
    state.jobs.clear();
    if (!noItems) state.items = _mediaItems;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: seaColors(daylight ? Brightness.light : Brightness.dark),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: const TextScaler.linear(1.35),
          ),
          child: child!,
        ),
        home: SettingsTab(state: state),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ActionChip, '导出'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('备份到本地 ZIP'));
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(ListTile, '备份到本地 ZIP'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始备份'));
    await tester.pumpAndSettle();
  }

  testWidgets('窄屏日间：仅授权范围、容量提示、键盘取消，确认前不写入', (tester) async {
    permission = const PermState(partial: true, sdk: 34);
    await openBackup(tester, daylight: true);
    expect(find.text('仅备份已授权的 2 个文件'), findsOneWidget);
    await tester.tap(find.text('备份到本地 ZIP'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不是整部手机的相册'), findsOneWidget);
    expect(find.textContaining('2.0 MB 以上（部分文件大小未知）'), findsOneWidget);
    expect(find.textContaining('不会自动腾出空间'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('开始备份'), findsNothing);
    expect(calls.where((call) => call.method == 'backupZip'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏深海：发出完整参数，显示原生进度，成功后只分享 ZIP', (tester) async {
    final result = Completer<Map<String, Object>>();
    response = () => result.future;
    await openBackup(tester);
    await start(tester);
    final request = calls.singleWhere((call) => call.method == 'backupZip');
    expect(request.arguments['sizes'], [2097152, 0]);
    expect(request.arguments['names'], ['实况.jpg', '视频.mp4']);
    expect(
      request.arguments['uris'],
      _mediaItems.map((item) => item.uri).toList(),
    );
    expect(request.arguments['zipName'], endsWith('.zip'));
    await tester.tap(find.text('备份到本地 ZIP'));
    expect(calls.where((call) => call.method == 'backupZip'), hasLength(1));
    await messenger.handlePlatformMessage(
      _events.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('progress', {'done': 1, 'bytes': 2097152}),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(find.text('已打包 1/2 个文件 · 已读取 2.0 MB'), findsOneWidget);
    result.complete({
      'path': _uri,
      'count': 2,
      'bytes': 2097551,
      'name': '菜鱼备份 (1).zip',
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('菜鱼备份 (1).zip'), findsOneWidget);
    expect(find.textContaining('转存并解压检查后'), findsOneWidget);
    final share = find.text('分享或转存 ZIP');
    await tester.ensureVisible(share);
    await tester.tap(share);
    await tester.pumpAndSettle();
    expect(calls.singleWhere((call) => call.method == 'share').arguments, {
      'uris': [_uri],
      'mime': 'application/zip',
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('取消等原生清理结束，且不显示分享', (tester) async {
    final result = Completer<Map<String, Object>>();
    response = () => result.future;
    await openBackup(tester);
    await start(tester);
    for (final action in ['暂停备份', '继续备份', '暂停备份']) {
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(calls.where((call) => call.method == 'pauseBackup').map((call) => call.arguments['paused']), [true, false, true]);
    await tester.tap(find.text('取消备份'));
    await tester.pumpAndSettle();
    expect(find.textContaining('正在取消'), findsOneWidget);
    expect(calls.where((call) => call.method == 'cancelBackup'), hasLength(1));
    result.completeError(PlatformException(code: 'backup_cancelled'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已取消备份，原件未改动'), findsWidgets);
    expect(find.text('分享或转存 ZIP'), findsNothing);
    expect(
      calls.lastWhere((call) => call.method == 'jobNotify').arguments['text'],
      startsWith('已取消备份'),
    );
  });

  testWidgets('空间不足和文件变化均给出下一步，半成品不能分享', (tester) async {
    response = () async => throw PlatformException(code: 'backup_space');
    await openBackup(tester);
    await start(tester);
    expect(find.textContaining('先移走其他文件腾出空间'), findsWidgets);
    expect(find.text('分享或转存 ZIP'), findsNothing);
    response = () async =>
        throw PlatformException(code: 'backup_changed', details: '实况.jpg');
    await start(tester);
    expect(find.textContaining('「实况.jpg」大小已变化。请刷新相册后重试'), findsWidgets);
    response = () async => {'path': _uri, 'count': 1, 'bytes': 1000};
    await start(tester);
    expect(find.textContaining('未确认 ZIP 已保存'), findsWidgets);
    expect(find.text('分享或转存 ZIP'), findsNothing);
  });

  testWidgets('无权限时只请求授权，旧 Android 明示 USB 替代方案', (tester) async {
    permission = const PermState(sdk: 34);
    await openBackup(tester, noItems: true);
    expect(find.text('先允许访问照片和视频'), findsOneWidget);
    await tester.tap(find.text('备份到本地 ZIP'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'requestPermission'),
      hasLength(1),
    );
    expect(calls.where((call) => call.method == 'backupZip'), isEmpty);
    await tester.pumpWidget(const SizedBox());
    permission = const PermState(granted: true, sdk: 28);
    await openBackup(tester);
    expect(find.textContaining('较旧系统可用 USB'), findsOneWidget);
    await tester.tap(find.text('备份到本地 ZIP'));
    await tester.pumpAndSettle();
    expect(find.text('开始备份'), findsNothing);
  });
}
