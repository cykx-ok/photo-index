/// 真机（真实 UI）逐项点验「清除」功能：点真实的按钮、走真实的确认框、落真实的磁盘。
///
/// 运行方式（必须给 PHOTO_HOME，否则会动到真实数据）：
///   PHOTO_HOME=/tmp/it_home flutter test integration_test/clear_ui_test.dart -d macos
library;

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:photo_index_app/main.dart' as app;
import 'package:photo_index_app/store.dart' show EnginePaths;

late String home;
late String support;
late String exportDir;
late String faceDb;
const backup = '/tmp/it_backup';

// ------------------------------------------------------------------ 工具

bool exists(String p) => File(p).existsSync() || Directory(p).existsSync();

String sizeOf(String p) {
  if (!exists(p)) return 'GONE';
  final e = FileSystemEntity.typeSync(p);
  if (e == FileSystemEntityType.file) return '${File(p).lengthSync()}B';
  int total = 0;
  for (final f in Directory(p).listSync(recursive: true)) {
    if (f is File) total += f.lengthSync();
  }
  return '${(total / 1024 / 1024).toStringAsFixed(1)}M';
}

String snap() {
  final parts = <String>[];
  for (final n in [
    'scan-cache.json',
    'hashes.json',
    'ocr.json',
    'ocr.backup.json',
    'faces.json',
    'people.json',
    'cloud_backup.json',
    'jobs.json',
    'settings.json'
  ]) {
    parts.add('$n=${sizeOf('$support/$n')}');
  }
  parts.add('thumbs=${sizeOf('$support/thumbs')}');
  parts.add('face_covers=${sizeOf('$support/face_covers')}');
  parts.add('导出=${sizeOf(exportDir)}');
  parts.add('faceDb=${sizeOf(faceDb)}');
  return parts.join('  ');
}

/// 把备份里的一项写回沙盒（模拟“数据还在”的初始状态）。
void restore(String rel) {
  final from = '$backup/$rel';
  final to = '$home/$rel';
  final t = FileSystemEntity.typeSync(to);
  if (t == FileSystemEntityType.directory) Directory(to).deleteSync(recursive: true);
  if (t == FileSystemEntityType.file) File(to).deleteSync();
  if (FileSystemEntity.typeSync(from) == FileSystemEntityType.file) {
    File(to).parent.createSync(recursive: true);
    File(from).copySync(to);
  } else if (Directory(from).existsSync()) {
    final r = Process.runSync('cp', ['-R', from, to]);
    if (r.exitCode != 0) throw StateError('cp 失败: ${r.stderr}');
  }
}

/// 目录拷贝（copySync 没有目录版本，用 cp -R）。
void copyDir(String rel) {
  final to = '$home/$rel';
  if (Directory(to).existsSync()) Directory(to).deleteSync(recursive: true);
  Directory('$home/${rel.split('/').first}').createSync(recursive: true);
  final r = Process.runSync('cp', ['-R', '$backup/$rel', to]);
  if (r.exitCode != 0) throw StateError('cp 失败: ${r.stderr}');
}

/// 真实时间推进 + 帧刷新：既有动画帧，也给异步 IO 真时间。
Future<void> pumpFor(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 60));
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }
}

Future<bool> waitFor(WidgetTester t, Finder f, {int sec = 60}) async {
  final end = DateTime.now().add(Duration(seconds: sec));
  while (DateTime.now().isBefore(end)) {
    await t.pump(const Duration(milliseconds: 60));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (f.evaluate().isNotEmpty) return true;
  }
  return f.evaluate().isNotEmpty;
}

/// 只在「空间占用」这块区域里找（侧栏也有「图中文字」等同名文字，不能混）。
Finder inStorage(Finder f) => find.descendant(
      of: find.ancestor(of: find.text('空间占用'), matching: find.byType(Scrollable)).first,
      matching: f,
    );

/// 空间占用里某一行的「删除」按钮。
Finder rowDelete(String label) => find.descendant(
      of: find.ancestor(of: inStorage(find.text(label)).first, matching: find.byType(Row)).first,
      matching: find.widgetWithText(TextButton, '删除'),
    );

void log(String s) => debugPrint('[VERIFY] $s');

/// 把「空间占用」区域里可见的文字全部打印出来，作为界面级证据。
void dumpStorage(WidgetTester t) {
  final words = <String>[];
  for (final e in find.byType(Text).evaluate()) {
    final d = (e.widget as Text).data;
    if (d != null && d.trim().isNotEmpty) words.add(d.trim());
  }
  log('界面文字(${words.length}): ${words.where((w) => w.contains('MB') || w.contains('KB') || w.contains('B') || w.contains('删除') || w.contains('恢复出厂') || w.contains('清空')).join(' | ')}');
}

Future<void> openSettings(WidgetTester t) async {
  // 从别的分区切回「设置」，会重建 _SettingsView，重新读一次各项体积
  await t.tap(find.text('照片').first);
  await pumpFor(t, 500);
  await t.tap(find.text('设置').first);
  await pumpFor(t, 1500);
  await waitFor(t, find.text('空间占用'), sec: 10);
}

Future<void> deleteOne(WidgetTester t, String label, String confirmText) async {
  final btn = rowDelete(label);
  final hits = btn.evaluate().length;
  if (hits != 1) fail('「$label」这一行找到 $hits 个删除按钮（体积为 0 的行会被隐藏）');
  await t.ensureVisible(btn);
  await pumpFor(t, 400);
  await t.tap(btn, warnIfMissed: false);
  final dlg = find.byType(AlertDialog);
  expect(await waitFor(t, dlg, sec: 10), isTrue, reason: '「$label」没弹出确认框');
  log('对话框: ${find.descendant(of: dlg, matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).join(' / ')}');
  await t.tap(find.descendant(of: dlg, matching: find.widgetWithText(FilledButton, confirmText)));
  await pumpFor(t, 1200);
  expect(dlg, findsNothing, reason: '「$label」确认框没关掉');
  await pumpFor(t, 800);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    final h = Platform.environment['PHOTO_HOME'];
    if (h == null || h.isEmpty) fail('必须用 PHOTO_HOME 指定临时 home，绝不跑在真实数据上');
    home = h;
    // 硬保险：跑测试的这个进程本身必须真的落在沙盒里。
    // 之前出现过「测试进程拿到的是沙盒 env，但界面上跑的是真实 home 的实例」，
    // 结果一键出厂化把真实数据清了。这里对不上就立刻失败，一次点击都不做。
    if (!home.startsWith('/tmp')) fail('PHOTO_HOME 必须是 /tmp 下的沙盒，实际是 $home');
    if (EnginePaths.home != home) {
      fail('进程里的数据目录(${EnginePaths.home})和 PHOTO_HOME($home) 不一致，拒绝继续跑 UI 测试');
    }
    support = '$home/Library/Application Support/相册小帮手';
    exportDir = '$home/Pictures/相册导出';
    faceDb = '$home/Projects/face-arcface.db';
  });

  testWidgets('设置页逐项点验：清空缓存 / 7 个单项删除 / 恢复出厂状态', (t) async {
    log('起始状态: ${snap()}');
    app.main();
    await pumpFor(t, 1500);

    // 1) 首次进来还没有索引：在引导页点「开始扫描」，让索引真的重新生成
    if (find.text('开始扫描').evaluate().isNotEmpty) {
      log('引导页：点「开始扫描」');
      await t.tap(find.text('开始扫描'));
    }
    expect(await waitFor(t, find.text('设置'), sec: 180), isTrue, reason: '扫描完没进主界面');
    log('扫描完成，已进主界面');
    // 沙盒里没有索引文件，刚才这一步是真实扫描生成的：存一份进备份，后面才能反复“恢复-再删”
    File('$support/scan-cache.json').copySync('$backup/Library/Application Support/相册小帮手/scan-cache.json');
    log('索引已生成: ${sizeOf('$support/scan-cache.json')}');
    await pumpFor(t, 1500);

    // 2) 进设置，等体积算出来
    await t.tap(find.text('设置').first);
    expect(await waitFor(t, find.text('照片索引'), sec: 30), isTrue, reason: '设置页没出现空间占用');
    await pumpFor(t, 1500);
    dumpStorage(t);

    // ---------- A. 清空缓存（索引 + 相似度 + 图中文字 + 缩略图）----------
    final cacheBtn = find.widgetWithText(TextButton, '清空缓存');
    final cacheTarget = cacheBtn.evaluate().isEmpty ? find.text('清空缓存') : cacheBtn;
    await t.ensureVisible(cacheTarget);
    await pumpFor(t, 500);
    await t.tap(cacheTarget, warnIfMissed: false);
    log('点了清空缓存，等确认框');
    final dlg = find.byType(AlertDialog);
    expect(await waitFor(t, dlg, sec: 10), isTrue, reason: '清空缓存没弹确认框');
    await t.tap(find.descendant(of: dlg, matching: find.widgetWithText(FilledButton, '清空缓存')));
    await pumpFor(t, 2500);
    log('清空缓存后: ${snap()}');
    expect(exists('$support/scan-cache.json'), isFalse);
    expect(exists('$support/hashes.json'), isFalse);
    expect(exists('$support/ocr.json'), isFalse);
    expect(exists('$support/ocr.backup.json'), isFalse);
    expect(exists('$support/thumbs'), isFalse);
    expect(exists('$support/faces.json'), isTrue, reason: '清空缓存不该动人脸结果');
    expect(exists('$support/face_covers'), isTrue);
    expect(exists(exportDir), isTrue);
    expect(exists(faceDb), isTrue);

    // ---------- B. 7 个单项删除，一项一项点 ----------
    for (final rel in [
      'Library/Application Support/相册小帮手/scan-cache.json',
      'Library/Application Support/相册小帮手/hashes.json',
      'Library/Application Support/相册小帮手/ocr.json',
      'Library/Application Support/相册小帮手/ocr.backup.json',
      'Library/Application Support/相册小帮手/thumbs',
    ]) {
      restore(rel);
      if (rel.endsWith('thumbs')) copyDir(rel);
    }
    await openSettings(t);
    log('恢复后: ${snap()}');

    // 人脸封面（先删，这样能验证「只删封面、人脸库和缩略图都还在」）
    await deleteOne(t, '人脸封面', '删除');
    log('删人脸封面后: ${snap()}');
    expect(exists('$support/face_covers'), isFalse, reason: '封面没删掉');
    expect(exists('$support/faces.json'), isTrue, reason: '删封面不该动人脸库');
    expect(exists('$support/thumbs'), isTrue, reason: '删封面不该动缩略图');

    // 人脸分析结果
    await deleteOne(t, '人脸分析结果', '删除');
    log('删人脸结果后: ${snap()}');
    expect(exists('$support/faces.json'), isFalse);
    expect(exists('$support/people.json'), isFalse);
    expect(exists(faceDb), isFalse);
    expect(exists('$faceDb-wal'), isFalse);
    expect(exists('$faceDb-shm'), isFalse);
    expect(exists('$support/scan-cache.json'), isTrue, reason: '删人脸不该动索引');
    expect(exists('$support/thumbs'), isTrue, reason: '删人脸不该动缩略图');
    expect(exists('$support/hashes.json'), isTrue, reason: '删人脸不该动相似度');

    // 索引
    await deleteOne(t, '照片索引', '删除');
    log('删索引后: ${snap()}');
    expect(exists('$support/scan-cache.json'), isFalse, reason: '索引没删掉');
    expect(exists('$support/hashes.json'), isTrue, reason: '删索引不该动相似度');

    // 相似度
    await deleteOne(t, '相似度特征', '删除');
    log('删相似度后: ${snap()}');
    expect(exists('$support/hashes.json'), isFalse);
    expect(exists('$support/ocr.json'), isTrue);

    // 图中文字（含备份）
    await deleteOne(t, '图中文字', '删除');
    log('删图中文字后: ${snap()}');
    expect(exists('$support/ocr.json'), isFalse);
    expect(exists('$support/ocr.backup.json'), isFalse, reason: 'ocr 的备份文件没跟着删');

    // 缩略图
    await deleteOne(t, '缩略图缓存', '删除');
    log('删缩略图后: ${snap()}');
    expect(exists('$support/thumbs'), isFalse);
    expect(exists('$support/cloud_backup.json'), isTrue, reason: '删缩略图不该动网盘备份记录');

    // 导出副本
    await deleteOne(t, '导出副本', '删除');
    log('删导出副本后: ${snap()}');
    expect(exists(exportDir), isFalse, reason: '导出副本目录没删');
    expect(exists('$support/settings.json'), isTrue);
    expect(Directory('$home/Media/相册').listSync().whereType<File>().length, 30, reason: '照片原图被动了');

    // ---------- C. 恢复出厂状态 ----------
    for (final rel in [
      'Library/Application Support/相册小帮手/scan-cache.json',
      'Library/Application Support/相册小帮手/hashes.json',
      'Library/Application Support/相册小帮手/ocr.json',
      'Library/Application Support/相册小帮手/ocr.backup.json',
      'Library/Application Support/相册小帮手/faces.json',
      'Library/Application Support/相册小帮手/people.json',
      'Library/Application Support/相册小帮手/cloud_backup.json',
      'Projects/face-arcface.db',
    ]) {
      restore(rel);
    }
    copyDir('Library/Application Support/相册小帮手/thumbs');
    copyDir('Library/Application Support/相册小帮手/face_covers');
    copyDir('Pictures/相册导出');
    await openSettings(t);
    log('出厂化前: ${snap()}');

    final allBtn = find.widgetWithText(TextButton, '清除全部数据');
    expect(allBtn, findsOneWidget);
    await t.ensureVisible(allBtn);
    await pumpFor(t, 500);
    await t.tap(allBtn, warnIfMissed: false);
    log('点了清除全部数据，等确认框');
    final dlg2 = find.byType(AlertDialog);
    expect(await waitFor(t, dlg2, sec: 10), isTrue, reason: '没弹恢复出厂确认框');
    log('出厂化对话框: ${find.descendant(of: dlg2, matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).join(' / ')}');
    await t.tap(find.descendant(of: dlg2, matching: find.widgetWithText(FilledButton, '全部清除')));
    await pumpFor(t, 3000);

    log('出厂化后: ${snap()}');
    for (final n in ['scan-cache.json', 'hashes.json', 'ocr.json', 'ocr.backup.json', 'faces.json', 'people.json', 'cloud_backup.json']) {
      expect(exists('$support/$n'), isFalse, reason: '$n 没删干净');
    }
    expect(exists('$support/thumbs'), isFalse);
    expect(exists('$support/face_covers'), isFalse);
    expect(exists(exportDir), isFalse);
    expect(exists(faceDb), isFalse);

    final s = jsonDecode(File('$support/settings.json').readAsStringSync()) as Map<String, dynamic>;
    log('出厂化后 settings: $s');
    expect(s['root'], '', reason: '照片文件夹没复位');
    expect(s['themeMode'], 'system', reason: '主题没复位');
    expect(s['setupPrompt'], true, reason: '下次不再提示没复位');
    expect(s['parallelism'], 0, reason: '并行度没复位');
    expect(s['ocrCount'], 0);
    expect(s['exportScope'], 'all');
    expect(s['exportYear'], isNull);
    expect(s['exportPx'], 2048);
    expect(s['exportQuality'], 0.85);
    expect(s['autoAnalyze'], false);
    expect(s['autoThumbs'], false);
    expect(s['accuratePhotos'], false);

    // 界面应该回到第一次打开的样子
    expect(await waitFor(t, find.text('开始扫描'), sec: 15), isTrue, reason: '没有回到第一次打开的引导页');
    expect(find.text('照片所在的文件夹'), findsOneWidget);
    log('界面已回到引导页');
    dumpStorage(t);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
