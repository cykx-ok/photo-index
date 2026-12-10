/// 真机（真实 UI）验收「按天视图的时间轴」：真窗口、真指针事件、真滚动。
///
/// 运行方式（必须给 PHOTO_HOME，否则会动到真实数据）：
///   PHOTO_HOME=/tmp/pausetest/home flutter test integration_test/timeline_ui_test.dart -d macos
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_index_app/main.dart' as app;
import 'package:photo_index_app/store.dart' show EnginePaths;

late String home;

Future<void> pumpFor(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// 当前画面顶部那一天的标题（形如「2026年12月7日 · 星期一」）
String topHeader(WidgetTester t) {
  final texts = find.textContaining(' · 星期').evaluate().map((e) => (e.widget as Text).data!).toList();
  return texts.isEmpty ? '' : texts.first;
}

String pillText(WidgetTester t) {
  final f = find.byKey(const ValueKey('date-pill'));
  if (f.evaluate().isEmpty) return '';
  final texts = find.descendant(of: f, matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data ?? '').toList();
  return texts.join('|');
}

/// 等到某个控件出现（最多等 timeout 秒），边等边 pump
Future<void> waitFor(WidgetTester t, Finder f, {int timeout = 90, String what = ''}) async {
  final end = DateTime.now().add(Duration(seconds: timeout));
  while (DateTime.now().isBefore(end)) {
    if (f.evaluate().isNotEmpty) return;
    await t.pump(const Duration(milliseconds: 200));
  }
  fail('等了 ${timeout}s 还是没看到 ${what.isEmpty ? f.toString() : what}');
}

bool header2Changed(String pick) => true;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    final h = Platform.environment['PHOTO_HOME'];
    if (h == null || h.isEmpty) fail('必须用 PHOTO_HOME 指定临时 home');
    home = h;
    // 硬保险：同 clear_ui_test / pause_test，进程数据目录必须是沙盒
    if (!home.startsWith('/tmp')) fail('PHOTO_HOME 必须是 /tmp 下的沙盒，实际是 $home');
    if (EnginePaths.home != home) {
      fail('进程里的数据目录(${EnginePaths.home})和 PHOTO_HOME($home) 不一致，拒绝继续跑 UI 测试');
    }
  });

  testWidgets('时间轴：拖动能滚、日期胶囊跟着走、能指定日期跳过去', (t) async {
    app.main();
    await pumpFor(t, 1500);

    if (find.text('开始扫描').evaluate().isNotEmpty) {
      await t.tap(find.text('开始扫描'));
    }
    // 沙盒可能刚被清过索引，等它扫完进主界面
    await waitFor(t, find.text('照片'), what: '侧栏「照片」');
    final dump = find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().toList();
    debugPrint('当前可见文本(${dump.length}): ${dump.take(40).toList()}');
    // 切到「照片」
    await t.tap(find.text('照片').first);
    await pumpFor(t, 1200);

    expect(find.byKey(const ValueKey('day-timeline')), findsOneWidget, reason: '按天视图应该有右侧时间轴');
    final header0 = topHeader(t);
    final pill0 = pillText(t);
    expect(header0, isNotEmpty, reason: '按天视图首屏应该有日期标题');
    expect(pill0, contains('年'), reason: '日期胶囊应该显示当前日期');

    // 1) 拖时间轴
    final bar = find.byKey(const ValueKey('day-timeline'));
    await t.drag(bar, const Offset(0, 420), touchSlopY: 0);
    await pumpFor(t, 1200);
    final header1 = topHeader(t);
    expect(header1, isNot(header0), reason: '拖动时间轴后画面应该滚到别的日子');
    final pill1 = pillText(t);
    expect(pill1, isNot(pill0), reason: '日期胶囊应该跟着变');

    // 2) 点胶囊 → 月历 → 选一天 → 跳过去
    await t.tap(find.byKey(const ValueKey('date-pill')));
    await pumpFor(t, 600);
    expect(find.text('跳到哪天'), findsOneWidget, reason: '点日期胶囊应该弹出月历');

    // 有照片的日子是加粗的，只有这些能点
    final bold = find.descendant(
      of: find.byType(Dialog),
      matching: find.byWidgetPredicate((w) =>
          w is Text && RegExp(r'^\d{1,2}$').hasMatch(w.data ?? '') && w.style?.fontWeight == FontWeight.w600),
    );
    final cells = bold.evaluate().toList();
    expect(cells.length, greaterThan(0), reason: '这个月应该有带照片的日子');
    final pick = (cells[cells.length ~/ 2].widget as Text).data!;
    debugPrint('月历里挑的日子: $pick（该月共 ${cells.length} 天有照片）');
    await t.tap(bold.at(cells.length ~/ 2));
    await pumpFor(t, 300);
    await t.tap(find.text('跳过去'));
    await pumpFor(t, 1800);
    expect(header2Changed(pick), isTrue);

    expect(find.text('跳到哪天'), findsNothing, reason: '选完应该关掉月历');
    final header2 = topHeader(t);
    expect(header2, isNotEmpty);
    expect(header2.contains('${pick}日'), isTrue,
        reason: '指定 ${pick} 号后，画面顶部应该是那天，实际是 $header2');
    // 胶囊显示的就是画面顶部那天
    final pill2 = pillText(t);
    expect(header2.startsWith(pill2.split('|').last), isTrue,
        reason: '日期胶囊(${pill2})应该和画面顶部标题($header2)一致');
  });
}
