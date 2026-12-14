/// 清除功能的逐项验收（不经界面，直接跑 store 里的删除逻辑）。
///
/// 运行方式（必须给 PHOTO_HOME，否则会动到真实数据）：
///   PHOTO_HOME=/tmp/resettest/testhome flutter test test/clear_test.dart
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/store.dart';

late String home;
late String support;
late String exportDir;
late String faceDb;

void write(String path, String content) {
  final f = File(path);
  f.parent.createSync(recursive: true);
  f.writeAsStringSync(content);
}

bool exists(String p) => File(p).existsSync() || Directory(p).existsSync();

/// 把「一份完整的分析结果」摆好：六个数据文件 + 三个目录 + 人脸库三件套 + 设置。
void seedAll() {
  write('$support/scan-cache.json', '{"files":1}');
  write('$support/hashes.json', '{"h":{}}');
  write('$support/ocr.json', '{"map":{}}');
  write('$support/ocr.backup.json', '{"map":{}}');
  write('$support/faces.json', '{"clusters":[]}');
  write('$support/people.json', '{"1":"妈妈"}');
  write('$support/cloud_backup.json', '{"provider":"baidu"}');
  write('$support/jobs.json', '{"scan":{"state":"done"}}');
  write('$support/settings.json', jsonEncode({
    'root': '/tmp/photos',
    'autoAnalyze': true,
    'autoThumbs': true,
    'accuratePhotos': true,
    'themeMode': 'light',
    'setupPrompt': false,
    'parallelism': 4,
    'exportScope': 'year',
    'exportYear': 2022,
    'exportPx': 1024,
    'exportQuality': 0.7,
    'exportKeepMeta': false,
    'ocrCount': 244,
  }));
  Directory('$support/thumbs').createSync(recursive: true);
  write('$support/thumbs/a.bin', 'x' * 64);
  Directory('$support/face_covers').createSync(recursive: true);
  write('$support/face_covers/1.jpg', 'x' * 64);
  write('$faceDb', 'db');
  write('$faceDb-wal', 'wal');
  write('$faceDb-shm', 'shm');
  Directory('$exportDir/2022年').createSync(recursive: true);
  write('$exportDir/2022年/a.jpg', 'x' * 64);
}

AppState newState() {
  // 不调 load()：它会读真实索引并清理孤儿进程，这里只测删除逻辑本身。
  // 下面这些赋值等价于 load() 读回 settings.json 的结果，避免“没加载就被 _saveSettings 覆盖”。
  final state = AppState(JobManager(File('$support/jobs.json')));
  state.root = '/tmp/photos';
  state.autoAnalyze = true;
  state.autoThumbs = true;
  state.accuratePhotos = true;
  state.themeMode = 'light';
  state.setupPrompt = false;
  state.parallelism = 4;
  state.exportScope = 'year';
  state.exportYear = 2022;
  state.exportPx = 1024;
  state.exportQuality = 0.7;
  state.exportKeepMeta = false;
  state.ocrCount = 244;
  return state;
}

/// _saveSettings() 是「写文件不 await」，读之前稍等一下，避免读到半截文件。
Future<Map<String, dynamic>> readSettings() async {
  final f = File('$support/settings.json');
  for (var i = 0; i < 50; i++) {
    final text = f.existsSync() ? f.readAsStringSync() : '';
    if (text.trim().isNotEmpty) {
      try {
        return jsonDecode(text) as Map<String, dynamic>;
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('settings.json 一直是空的');
}

void main() {
  setUpAll(() {
    final h = Platform.environment['PHOTO_HOME'];
    if (h == null || h.isEmpty) {
      fail('必须用 PHOTO_HOME 指定临时 home，绝不跑在真实数据上');
    }
    home = h;
    support = '$home/Library/Application Support/相册小帮手';
    exportDir = '$home/Pictures/相册导出';
    faceDb = '$home/Projects/face-arcface.db';
  });

  setUp(() {
    // 每个用例都从干净目录开始
    for (final d in [Directory('$home/Library'), Directory('$home/Pictures'), Directory('$home/Projects')]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  test('空间统计递归计算副本，清理合计排除设置、人物和导出目录', () async {
    seedAll();
    final items = await newState().storageItems();
    expect(items.singleWhere((item) => item.key == 'export').bytes, 64);
    expect(items.singleWhere((item) => item.key == 'thumbs').bytes, 64);
    expect(items.where((item) => item.clearable).map((item) => item.key),
        ['index', 'hashes', 'ocr', 'thumbs']);
  });

  test('单项删除：索引只删索引，其它都留着', () async {
    seedAll();
    final state = newState();
    expect(await state.clearStorage('index'), isTrue);
    expect(File('$support/scan-cache.json').existsSync(), isFalse);
    for (final f in ['hashes.json', 'ocr.json', 'ocr.backup.json', 'faces.json', 'people.json', 'cloud_backup.json']) {
      expect(File('$support/$f').existsSync(), isTrue, reason: '$f 不该被删');
    }
    expect(Directory('$support/thumbs').existsSync(), isTrue);
    expect(File('$faceDb').existsSync(), isTrue);
    expect(Directory(exportDir).existsSync(), isTrue);
    expect(state.files, isEmpty, reason: '只删文件，内存里的照片清单不清空（测试里本就没加载）');
  });

  test('单项删除：相似度只删特征', () async {
    seedAll();
    final state = newState();
    expect(await state.clearStorage('hashes'), isTrue);
    expect(File('$support/hashes.json').existsSync(), isFalse);
    expect(File('$support/scan-cache.json').existsSync(), isTrue);
    expect(File('$support/ocr.json').existsSync(), isTrue);
    expect(state.jobs.jobs[JobKind.similarity]!.state, JobState.idle);
  });

  test('单项删除：图中文字连备份文件一起删', () async {
    seedAll();
    final state = newState();
    expect(await state.clearStorage('ocr'), isTrue);
    expect(File('$support/ocr.json').existsSync(), isFalse);
    expect(File('$support/ocr.backup.json').existsSync(), isFalse, reason: '备份文件也要删');
    expect(File('$support/hashes.json').existsSync(), isTrue);
  });

  test('单项删除：缩略图只删目录', () async {
    seedAll();
    final state = newState();
    expect(await state.clearStorage('thumbs'), isTrue);
    expect(Directory('$support/thumbs').existsSync(), isFalse);
    expect(Directory('$support/face_covers').existsSync(), isTrue);
    expect(File('$support/scan-cache.json').existsSync(), isTrue);
  });

  test('单项删除：人脸结果删库+人物+封面，索引和缩略图保留', () async {
    seedAll();
    final state = newState();
    expect(await state.clearStorage('faces'), isTrue);
    expect(File('$support/faces.json').existsSync(), isFalse);
    expect(File('$support/people.json').existsSync(), isFalse);
    expect(Directory('$support/face_covers').existsSync(), isFalse);
    for (final s in ['', '-wal', '-shm']) {
      expect(File('$faceDb$s').existsSync(), isFalse, reason: '人脸库$s 要删');
    }
    expect(File('$support/scan-cache.json').existsSync(), isTrue);
    expect(Directory('$support/thumbs').existsSync(), isTrue);
    expect(File('$support/hashes.json').existsSync(), isTrue);
  });

  test('单项删除：导出副本只删副本目录', () async {
    seedAll();
    final state = newState();
    expect(await state.clearStorage('export'), isTrue);
    expect(Directory(exportDir).existsSync(), isFalse);
    expect(File('$support/scan-cache.json').existsSync(), isTrue);
    expect(File('$support/faces.json').existsSync(), isTrue);
  });

  test('清空缓存：四个缓存项清掉，人脸/封面/导出副本/设置都留着', () async {
    seedAll();
    final state = newState();
    for (final key in ['index', 'hashes', 'ocr', 'thumbs']) {
      expect(await state.clearStorage(key), isTrue);
    }
    expect(File('$support/scan-cache.json').existsSync(), isFalse);
    expect(File('$support/hashes.json').existsSync(), isFalse);
    expect(File('$support/ocr.json').existsSync(), isFalse);
    expect(File('$support/ocr.backup.json').existsSync(), isFalse);
    expect(Directory('$support/thumbs').existsSync(), isFalse);
    expect(File('$support/faces.json').existsSync(), isTrue);
    expect(File('$faceDb').existsSync(), isTrue);
    expect(Directory('$support/face_covers').existsSync(), isTrue);
    expect(Directory(exportDir).existsSync(), isTrue);
    expect((await readSettings())['themeMode'], 'light', reason: '清空缓存不动设置');
  });

  test('清除全部数据：出厂化，一个文件都不留，设置回默认', () async {
    seedAll();
    final state = newState();
    expect(await state.factoryReset(), isTrue);

    for (final f in [
      'scan-cache.json',
      'hashes.json',
      'ocr.json',
      'ocr.backup.json',
      'faces.json',
      'people.json',
      'cloud_backup.json',
    ]) {
      expect(File('$support/$f').existsSync(), isFalse, reason: '$f 没删干净');
    }
    for (final d in ['$support/thumbs', '$support/face_covers', exportDir]) {
      expect(Directory(d).existsSync(), isFalse, reason: '$d 没删干净');
    }
    for (final s in ['', '-wal', '-shm']) {
      expect(File('$faceDb$s').existsSync(), isFalse, reason: '人脸库$s 没删干净');
    }

    final s = await readSettings();
    expect(s['root'], '');
    expect(s['setupPrompt'], isTrue, reason: '要重新弹首次准备工作面板');
    expect(s['autoAnalyze'], isFalse);
    expect(s['autoThumbs'], isFalse);
    expect(s['accuratePhotos'], isFalse);
    expect(s['themeMode'], 'dark');
    expect(s['parallelism'], 0);
    expect(s['exportScope'], 'all');
    expect(s['exportYear'], isNull);
    expect(s['exportPx'], 2048);
    expect(s['exportQuality'], 0.85);
    expect(s['exportKeepMeta'], isTrue);
    expect(s['ocrCount'], 0);

    expect(state.files, isEmpty);
    expect(state.root, '');
    expect(state.exportDir, isNull);
    expect(state.cloudBackup, isNull);
    for (final k in JobKind.values) {
      expect(state.jobs.jobs[k]!.state, JobState.idle);
    }
    expect(File('$support/jobs.json').existsSync(), isTrue, reason: 'jobs.json 会以全 idle 重新写出来');
  });
}
