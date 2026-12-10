/// 真机验收「实验室 → 实况互转」：真窗口、真指针事件、真写文件。
///
///   PHOTO_HOME=/tmp/pausetest/home flutter test integration_test/lab_ui_test.dart -d macos
///
/// 会往沙盒相册里放一张真实的动态照片（从真实库里拷一份），跑完删掉。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_index_app/main.dart' as app;
import 'package:photo_index_app/store.dart' show EnginePaths;

late String home;
late File seeded;

Future<void> pumpFor(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> waitFor(WidgetTester t, Finder f, {int timeout = 90, String what = ''}) async {
  final end = DateTime.now().add(Duration(seconds: timeout));
  while (DateTime.now().isBefore(end)) {
    if (f.evaluate().isNotEmpty) return;
    await t.pump(const Duration(milliseconds: 200));
  }
  fail('等了 ${timeout}s 还是没看到 ${what.isEmpty ? f.toString() : what}');
}

/// 从真实序里挑一张动态照片，拷进沙盒相册（测试专用的输入准备）
File seedMotionPhoto(String sandboxHome) {
  final dir = Directory('$sandboxHome/Media/相册');
  dir.createSync(recursive: true);
  final dst = File('${dir.path}/实况测试样本.jpg');
  if (dst.existsSync() && dst.lengthSync() > 100000) return dst;

  final cache = File('${Platform.environment['HOME']}/Library/Application Support/相册小帮手/scan-cache.json');
  if (!cache.existsSync()) fail('找不到真实库的 scan-cache，无法准备样本');
  // 缓存是「路径 → 记录」的 map，直接解析（7MB，测试里无所谓）
  final data = jsonDecode(cache.readAsStringSync()) as Map<String, dynamic>;
  for (final e in data.entries) {
    final rec = e.value;
    if (rec is! Map || rec['isMotion'] != true) continue;
    final p = File(e.key);
    if (!p.existsSync() || p.lengthSync() < 100000) continue;
    // 索引里记了视频段长度就够了（视频段有上百 KB，末尾 4KB 里当然不会有 ftyp）
    if (((rec['motionVideoLength'] as num?)?.toInt() ?? 0) < 1000) continue;
    dst.writeAsBytesSync(p.readAsBytesSync(), flush: true);
    return dst;
  }
  fail('真实库里没找到带视频段的动态照片');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    final h = Platform.environment['PHOTO_HOME'];
    if (h == null || h.isEmpty) fail('必须用 PHOTO_HOME 指定临时 home');
    home = h;
    if (!home.startsWith('/tmp')) fail('PHOTO_HOME 必须是 /tmp 下的沙盒，实际是 $home');
    if (EnginePaths.home != home) {
      fail('进程里的数据目录(${EnginePaths.home})和 PHOTO_HOME($home) 不一致，拒绝继续跑');
    }
    seeded = seedMotionPhoto(home);
    debugPrint('样本：${seeded.path} (${(seeded.lengthSync() / 1048576).toStringAsFixed(1)} MB)');
  });

  testWidgets('实验室：点「拆开全部实况」→ 真的写出 jpg + mov', (t) async {
    app.main();
    await pumpFor(t, 1500);
    if (find.text('开始扫描').evaluate().isNotEmpty) {
      await t.tap(find.text('开始扫描'));
    }
    await waitFor(t, find.text('照片'), what: '侧栏「照片」');

    // 进实验室（上次可能停在别的页面）
    final labItem = find.text('实况互转');
    if (labItem.evaluate().isNotEmpty) {
      await t.tap(labItem.first);
      await pumpFor(t, 800);
    }
    await waitFor(t, find.textContaining('拆开全部实况'), what: '实验室的「拆开全部实况」按钮');

    // 等新拷进来的样本被索引（启动后会自动比对新增文件）
    final splitBtn = find.textContaining('拆开全部实况');
    var waited = 0;
    while (waited < 60) {
      final texts = splitBtn.evaluate().map((e) => (e.widget as Text).data ?? '').toList();
      if (texts.any((s) => RegExp(r'（[1-9]\d* 张）').hasMatch(s))) break;
      await t.pump(const Duration(milliseconds: 500));
      waited++;
    }
    final label = splitBtn.evaluate().map((e) => (e.widget as Text).data ?? '').join();
    debugPrint('按钮文案：$label');
    expect(label, contains('拆开全部实况'));
    expect(RegExp(r'（[1-9]\d* 张）').hasMatch(label), isTrue, reason: '索引里应该已经有这张动态照片，实际：$label');

    await t.tap(splitBtn.first);
    await waitFor(t, find.textContaining('完成：'), timeout: 90, what: '转换完成提示');
    await pumpFor(t, 500);

    final doneText = find.textContaining('完成：').evaluate().map((e) => (e.widget as Text).data ?? '').join();
    debugPrint('结果：$doneText');
    expect(doneText, contains('1 / 1'), reason: '这一张应该成功，实际：$doneText');

    // 产物必须真的在盘上：同名 jpg + mov，且 mov 能读出 ftyp
    final outRoot = Directory('$home/Pictures/相册导出/实况转换');
    expect(outRoot.existsSync(), isTrue, reason: '输出目录应该被创建');
    final dirs = outRoot.listSync().whereType<Directory>().toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    expect(dirs, isNotEmpty);
    final files = dirs.first.listSync().whereType<File>().toList();
    final jpgs = files.where((f) => f.path.endsWith('.jpg')).toList();
    final movs = files.where((f) => f.path.endsWith('.mov')).toList();
    expect(jpgs, isNotEmpty, reason: '应该写出静态图');
    expect(movs, isNotEmpty, reason: '应该写出视频');
    final movBytes = movs.first.readAsBytesSync();
    expect(String.fromCharCodes(movBytes.sublist(4, 8)), 'ftyp', reason: '视频文件应该是标准 MP4/MOV');
    debugPrint('产物：${jpgs.first.path}（${jpgs.first.lengthSync()} 字节）'
        ' + ${movs.first.path}（${movBytes.length} 字节）');
  });

  tearDownAll(() {
    try {
      if (seeded.existsSync()) seeded.deleteSync();
    } catch (_) {}
  });
}
