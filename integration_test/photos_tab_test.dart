/// 点验「照片页合并」：一个 tab 下用按钮区分 全部/照片/视频/实况 + 按天/平铺。
///
/// 运行：
///   PHOTO_HOME=/tmp/pausetest/home flutter test integration_test/photos_tab_test.dart -d macos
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
    await t.pump(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Future<bool> waitFor(WidgetTester t, Finder f, {int sec = 60}) async {
  final end = DateTime.now().add(Duration(seconds: sec));
  while (DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (f.evaluate().isNotEmpty) return true;
  }
  return f.evaluate().isNotEmpty;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    final h = Platform.environment['PHOTO_HOME'];
    if (h == null || h.isEmpty) fail('必须用 PHOTO_HOME 指定临时 home');
    home = h;
    if (!home.startsWith('/tmp')) fail('PHOTO_HOME 必须是 /tmp 下的沙盒');
    if (EnginePaths.home != home) fail('进程里的数据目录(${EnginePaths.home})和沙盒($home)不一致，拒绝跑');
  });

  testWidgets('照片页：类型筛选 + 视图切换 + 日期显示', (t) async {
    app.main();
    await pumpFor(t, 1500);
    if (find.text('开始扫描').evaluate().isNotEmpty) {
      await t.tap(find.text('开始扫描'));
    }
    expect(await waitFor(t, find.text('按天'), sec: 180), isTrue, reason: '没进照片页');

    // 侧栏只剩一个「照片」，按天/实况不再是独立项
    expect(find.text('按天查看'), findsNothing);
    expect(find.text('实况照片'), findsNothing);

    // 工具条上的四个类型按钮都带数量
    expect(find.textContaining('全部 '), findsWidgets);
    expect(find.textContaining('照片 '), findsWidgets);
    expect(find.textContaining('视频 '), findsWidgets);
    expect(find.textContaining('实况 '), findsWidgets);
    debugPrint('[TAB] 工具条按钮齐了');

    // 默认按天：有「YYYY年M月D日 · 星期X」的日期标题
    expect(await waitFor(t, find.textContaining('星期'), sec: 15), isTrue, reason: '按天视图没有日期标题');
    debugPrint('[TAB] 按天视图：日期标题在');

    // 切到「视频」——只剩 3 个
    await t.tap(find.widgetWithText(SegmentedButton<String>, '视频 3').first);
    await pumpFor(t, 800);
    expect(find.text('3 项'), findsOneWidget, reason: '视频筛选后数量不对');
    debugPrint('[TAB] 视频筛选：3 项');

    // 视频筛选下切「平铺」，缩略图角标应该有日期
    await t.tap(find.widgetWithText(SegmentedButton<bool>, '平铺').first);
    await pumpFor(t, 800);
    final dateChip = find.byWidgetPredicate((w) =>
        w is Text && w.data != null && RegExp(r'^\d{1,2}月\d{1,2}日$').hasMatch(w.data!));
    expect(dateChip, findsWidgets, reason: '平铺视图没有日期角标');
    debugPrint('[TAB] 平铺视图：缩略图上有日期角标 ${dateChip.evaluate().length} 个');

    // 切回「照片」——2000 个（全库是 2003）
    await t.tap(find.widgetWithText(SegmentedButton<String>, '照片 2000').first);
    await pumpFor(t, 800);
    expect(find.text('2,000 项'), findsOneWidget, reason: '照片筛选后数量不对');
    debugPrint('[TAB] 照片筛选：2,000 项');

    // 实况：这个沙盒里没有，应该给空提示而不是空白
    await t.tap(find.widgetWithText(SegmentedButton<String>, '实况 0').first);
    await pumpFor(t, 800);
    expect(find.text('没有符合条件的照片'), findsOneWidget, reason: '实况筛选空态没提示');
    debugPrint('[TAB] 实况筛选：空态提示正常');

    // 回到全部
    await t.tap(find.widgetWithText(SegmentedButton<String>, '全部 2003').first);
    await pumpFor(t, 800);
    expect(find.text('2,003 项'), findsOneWidget, reason: '全部筛选后数量不对');

    // 视图选择要能记住（写进 settings）
    final settings = File('${EnginePaths.supportDir}/settings.json');
    await pumpFor(t, 800);
    final text = settings.existsSync() ? settings.readAsStringSync() : '';
    debugPrint('[TAB] settings: $text');
    expect(text.contains('"photoKind":"all"'), isTrue, reason: '类型筛选没落盘');
    expect(text.contains('"byDay":false'), isTrue, reason: '视图选择没落盘');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
