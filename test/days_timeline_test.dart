// 按天视图的时间轴：拖动刷、点刻度、指定日期跳转。
// 用假数据在无头环境跑，验证落点是否准、日期胶囊是否跟着变。
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/views.dart';

List<MediaFile> fakePhotos({int days = 200, int perDay = 4}) {
  final out = <MediaFile>[];
  final start = DateTime(2025, 6, 30); // 从这天往前倒，每天 4 张
  for (var d = 0; d < days; d++) {
    final day = DateTime(start.year, start.month, start.day - d);
    for (var i = 0; i < perDay; i++) {
      out.add(MediaFile(
        name: 'IMG_${d}_$i.jpg',
        fullPath: '/tmp/fake/IMG_${d}_$i.jpg',
        relPath: 'IMG_${d}_$i.jpg',
        size: 1024,
        suffix: '.jpg',
        modified: DateTime(day.year, day.month, day.day, 10, i),
      ));
    }
  }
  return out;
}

void main() {
  testWidgets('时间轴：拖到底跳到最老，拖回顶回到最新', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final files = fakePhotos();
    final day = ValueNotifier<DateTime?>(null);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: DaysView(files: files, onSelect: (_) {}, onOpen: (_) {}, currentDay: day)),
    ));
    await tester.pumpAndSettle();

    final state = tester.state<DaysViewState>(find.byType(DaysView));
    // 时间轴在右边 52 宽，取它的中心点开始拖
    final bar = find.byKey(const ValueKey('day-timeline'));
    final r = tester.getRect(bar);
    // 贴着轨道拖动：从顶部拖到底
    await tester.dragFrom(Offset(r.center.dx, r.top + 10), Offset(0, r.height));
    await tester.pumpAndSettle();
    final oldest = state.days.last;
    expect(day.value, isNotNull);
    expect(day.value!.year, oldest.year);
    expect(state.current, state.days.length - 1);

    // 再拖回顶部
    await tester.dragFrom(Offset(r.center.dx, r.bottom - 10), Offset(0, -r.height));
    await tester.pumpAndSettle();
    expect(state.current, 0);
    expect(day.value, isNotNull);
    expect(day.value!.isAfter(oldest), isTrue);
  });

  testWidgets('时间轴：拖到中间，停在大概那一半的日期上', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final files = fakePhotos();
    final day = ValueNotifier<DateTime?>(null);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: DaysView(files: files, onSelect: (_) {}, onOpen: (_) {}, currentDay: day)),
    ));
    await tester.pumpAndSettle();

    final state = tester.state<DaysViewState>(find.byType(DaysView));
    final r = tester.getRect(find.byKey(const ValueKey('day-timeline')));
    // 从顶部拖到轨道 40% 的位置
    final g = await tester.startGesture(Offset(r.center.dx, r.top + 4));
    await g.moveTo(Offset(r.center.dx, r.top + r.height * 0.4));
    await tester.pump();
    final midIndex = state.current;
    await g.up();
    await tester.pumpAndSettle();

    final want = (state.days.length * 0.4).round();
    expect((midIndex - want).abs() <= 2, isTrue,
        reason: '拖到 40% 应该落在第 $want 天附近，实际第 $midIndex 天');
    expect(day.value, isNotNull);
  });

  testWidgets('指定日期：跳过去后那天正好在顶部', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final files = fakePhotos();
    final day = ValueNotifier<DateTime?>(null);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: DaysView(files: files, onSelect: (_) {}, onOpen: (_) {}, currentDay: day)),
    ));
    await tester.pumpAndSettle();

    final state = tester.state<DaysViewState>(find.byType(DaysView));
    final target = 120;
    state.jumpToIndex(target);
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(state.current, target);
    expect(day.value!.day, state.days[target].day);

    // 那一天的标题应该出现在视口顶部附近（估算允许几十像素误差）
    final header = find.textContaining('${state.days[target].month}月${state.days[target].day}日');
    expect(header, findsWidgets);
    final dy = tester.getTopLeft(header.first).dy;
    expect(dy, lessThan(220), reason: '跳转后那天的标题太靠下，落点偏了：$dy');
  });

  testWidgets('月历里的年份块能切年份', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final files = fakePhotos();
    final day = ValueNotifier<DateTime?>(null);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: DaysView(files: files, onSelect: (_) {}, onOpen: (_) {}, currentDay: day)),
    ));
    await tester.pumpAndSettle();

    final state = tester.state<DaysViewState>(find.byType(DaysView));
    state.pickDate();
    await tester.pumpAndSettle();
    expect(find.text('2025年6月'), findsOneWidget);

    // 库里只有 2025 一年时，年份块只该有一块
    expect(find.text('2025'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    // 换成跨两年的库：点 2024 应该切到 2024 年
    final wide = fakePhotos(days: 400);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: DaysView(files: wide, onSelect: (_) {}, onOpen: (_) {}, currentDay: day)),
    ));
    await tester.pumpAndSettle();
    tester.state<DaysViewState>(find.byType(DaysView)).pickDate();
    await tester.pumpAndSettle();
    expect(find.text('2025年6月'), findsOneWidget);
    await tester.tap(find.text('2024').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('2024年'), findsOneWidget, reason: '点 2024 年份块后标题应该是 2024 年');
  });

  testWidgets('打开日历能选日期并跳过去', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final files = fakePhotos();
    final day = ValueNotifier<DateTime?>(null);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: DaysView(files: files, onSelect: (_) {}, onOpen: (_) {}, currentDay: day)),
    ));
    await tester.pumpAndSettle();

    final state = tester.state<DaysViewState>(find.byType(DaysView));
    state.pickDate();
    await tester.pumpAndSettle();
    expect(find.text('跳到哪天'), findsOneWidget);
    expect(find.text('2025年6月'), findsOneWidget);
    // 点月历里的「15」，再点跳过去
    await tester.tap(find.text('15').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳过去'));
    await tester.pumpAndSettle();
    expect(day.value, isNotNull);
    expect(day.value!.day, 15);
    expect(state.days[state.current].day, 15);
  });
}
