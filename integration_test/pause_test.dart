/// 点验「相似度计算能不能马上暂停」。
///
/// 运行：
///   PHOTO_HOME=/tmp/pausetest/home flutter test integration_test/pause_test.dart -d macos
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_index_app/main.dart' as app;
import 'package:photo_index_app/store.dart' show EnginePaths;

late String home;
late String support;

bool exists(String p) => File(p).existsSync() || Directory(p).existsSync();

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

Future<int> waitUntil(WidgetTester t, bool Function() ok, {int sec = 30}) async {
  final start = DateTime.now();
  while (DateTime.now().difference(start).inMilliseconds < sec * 1000) {
    await t.pump(const Duration(milliseconds: 50));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (ok()) return DateTime.now().difference(start).inMilliseconds;
  }
  return -1;
}

/// 现在还有几个 hash 助手在跑（photocore hash）。
int helperCount() {
  final r = Process.runSync('bash', ['-c', "pgrep -f 'photocore hash' | wc -l"]);
  return int.parse((r.stdout as String).trim());
}

int hashCount() {
  final f = File('$support/hashes.json');
  if (!f.existsSync()) return 0;
  final s = f.readAsStringSync();
  if (s.trim().isEmpty) return 0;
  try {
    final m = (jsonDecode(s) as Map)['h'] as Map;
    return m.length;
  } catch (_) {
    return -1;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    final h = Platform.environment['PHOTO_HOME'];
    if (h == null || h.isEmpty) fail('必须用 PHOTO_HOME 指定临时 home');
    home = h;
    // 硬保险：跑测试的这个进程本身必须真的落在沙盒里。
    // 之前出现过「测试进程拿到的是沙盒 env，但界面上跑的是真实 home 的实例」，
    // 结果一键出厂化把真实数据清了。这里对不上就立刻失败，一次点击都不做。
    if (!home.startsWith('/tmp')) fail('PHOTO_HOME 必须是 /tmp 下的沙盒，实际是 $home');
    if (EnginePaths.home != home) {
      fail('进程里的数据目录(${EnginePaths.home})和 PHOTO_HOME($home) 不一致，拒绝继续跑 UI 测试');
    }
    support = '$home/Library/Application Support/相册小帮手';
  });

  testWidgets('相似度：点暂停后 2 秒内真的停下来', (t) async {
    app.main();
    await pumpFor(t, 1500);

    if (find.text('开始扫描').evaluate().isNotEmpty) {
      await t.tap(find.text('开始扫描'));
    }
    expect(await waitFor(t, find.text('任务'), sec: 180), isTrue, reason: '扫描没进主界面');
    await pumpFor(t, 1000);

    // 进任务页，找到相似度那张卡
    await t.tap(find.text('任务').first);
    await pumpFor(t, 800);
    final card = find.byKey(const ValueKey('jobcard-similarity'));
    expect(await waitFor(t, card, sec: 10), isTrue, reason: '任务页没找到相似度卡片');

    // 开始计算
    final startBtn = find.descendant(of: card, matching: find.widgetWithText(FilledButton, '开始'));
    if (startBtn.evaluate().isEmpty) {
      // 可能已经在跑（扫描后自动开始）/ 已暂停：统一从「继续」或等它跑起来
      final cont = find.descendant(of: card, matching: find.widgetWithText(FilledButton, '继续'));
      if (cont.evaluate().isNotEmpty) await t.tap(cont);
    } else {
      await t.tap(startBtn);
    }
    // 等它确实跑起来并处理了几百张
    expect(await waitFor(t, find.descendant(of: card, matching: find.widgetWithText(OutlinedButton, '暂停')),
            sec: 30),
        isTrue,
        reason: '相似度没进入运行状态');
    await pumpFor(t, 1500);
    final beforePause = hashCount();
    debugPrint('[PAUSE] 暂停前已算 ${beforePause} 张，助手进程 ${helperCount()} 个');

    // 点暂停，计时到真正停下
    final sw = Stopwatch()..start();
    await t.tap(find.descendant(of: card, matching: find.widgetWithText(OutlinedButton, '暂停')));
    final ms = await waitUntil(t, () {
      final cont = find.descendant(of: card, matching: find.widgetWithText(FilledButton, '继续'));
      return cont.evaluate().isNotEmpty && helperCount() == 0;
    }, sec: 20);
    sw.stop();
    final after = hashCount();
    debugPrint('[PAUSE] 点暂停后 ${ms}ms 变成「继续」，已算 ${after} 张，助手进程 ${helperCount()} 个，'
        '耗时 ${sw.elapsedMilliseconds}ms');

    expect(ms, greaterThanOrEqualTo(0), reason: '20 秒内都没停成');
    expect(ms, lessThan(2000), reason: '暂停用了 ${ms}ms，太慢');
    expect(helperCount(), 0, reason: '暂停后还有 hash 助手在跑');
    expect(after, lessThan(2000), reason: '居然算完了（说明暂停没生效）');
    expect(after, greaterThan(0), reason: '一张都没算，测试没测到东西');

    // 已算的结果要落盘，继续时不能从头再来
    await pumpFor(t, 1500);
    debugPrint('[PAUSE] 落盘 hashes.json = ${hashCount()} 张');

    // 点继续，应该只补剩下的
    await t.tap(find.descendant(of: card, matching: find.widgetWithText(FilledButton, '继续')));
    expect(
        await waitFor(t, find.descendant(of: card, matching: find.widgetWithText(OutlinedButton, '暂停')), sec: 15),
        isTrue,
        reason: '点继续没重新跑起来');
    // 点继续之后应该接着算完，不会从头再来
    final finished = await waitUntil(t, () {
      return hashCount() >= 2000 && helperCount() == 0;
    }, sec: 90);
    debugPrint('[PAUSE] 继续后 ${finished}ms 算完，hashes.json = ${hashCount()} 张，助手进程 ${helperCount()} 个');
    expect(finished, greaterThanOrEqualTo(0), reason: '继续后 90 秒没算完');
    expect(hashCount(), 2000, reason: '最终没算满 2000 张');
    expect(helperCount(), 0, reason: '算完了但助手进程还在');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
