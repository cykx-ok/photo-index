/// 一次性恢复脚本：把真实相册的分析结果（索引 / 相似度 / 缩略图 / 人脸）重新算出来。
///
/// 背景：一次自动化验收误跑了真实 home，把派生数据删掉了（照片原图没动）。
/// 这个脚本只做「重建」，不动任何照片，也不清任何东西。
///
/// 运行（不要带 PHOTO_HOME，就是要跑在真实 home）：
///   cd ~/Projects/photo_index_app && source ~/Projects/.env-photo-tool
///   flutter test test/rebuild_real.dart
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/store.dart';

String sizeOf(String p) {
  if (!FileSystemEntity.isDirectorySync(p) && !FileSystemEntity.isFileSync(p)) return 'GONE';
  if (FileSystemEntity.isFileSync(p)) return '${(File(p).lengthSync() / 1024).toStringAsFixed(1)}KB';
  var total = 0;
  for (final f in Directory(p).listSync(recursive: true)) {
    if (f is File) total += f.lengthSync();
  }
  return '${(total / 1024 / 1024).toStringAsFixed(1)}M';
}

void main() {
  test('重建真实相册的分析结果', () async {
    final home = Platform.environment['HOME']!;
    // 双保险：绝不允许在 /tmp 沙盒里跑这个脚本（那是测试用的假 home）
    expect(EnginePaths.home, home, reason: 'EnginePaths.home 不是真实 home');
    expect(home.startsWith('/tmp'), isFalse, reason: '拒绝在临时目录里重建');
    final support = EnginePaths.supportDir;
    final album = '$home/Pictures/相册';
    expect(Directory(album).existsSync(), isTrue, reason: '相册目录不存在');

    final jobs = JobManager(File('$support/jobs.json'));
    final state = AppState(jobs);
    await state.load();
    await state.setRoot(album);
    debugPrint('[REBUILD] home=$home 相册=$album');

    // 1) 索引
    final t0 = DateTime.now();
    await jobs.start(JobKind.scan);
    debugPrint('[REBUILD] 索引完成：${state.files.length} 个文件，'
        '${DateTime.now().difference(t0).inSeconds}s，scan-cache=${sizeOf('$support/scan-cache.json')}');
    expect(state.files.isNotEmpty, isTrue, reason: '扫描没扫到照片');

    // 2) 相似度（每张的特征值）
    final t1 = DateTime.now();
    await jobs.start(JobKind.similarity);
    debugPrint('[REBUILD] 相似度完成：${state.similarity.hashes.length} 张，'
        '${DateTime.now().difference(t1).inSeconds}s，hashes=${sizeOf('$support/hashes.json')}');
    expect(state.similarity.hashes.isNotEmpty, isTrue, reason: '一张特征都没算出来');

    // 3) 缩略图缓存（744MB 那一份，重建后滚动就顺了）
    final t2 = DateTime.now();
    await jobs.start(JobKind.thumbs);
    debugPrint('[REBUILD] 缩略图完成：${DateTime.now().difference(t2).inSeconds}s，'
        'thumbs=${sizeOf('$support/thumbs')}');

    // 4) 人脸（人脸库 + 人物分组 + 封面；人物名字是用户手动起的，恢复不了）
    final t3 = DateTime.now();
    await jobs.start(JobKind.face);
    debugPrint('[REBUILD] 人脸完成：${state.clusters.length} 位人物，'
        '${DateTime.now().difference(t3).inSeconds}s，'
        'db=${sizeOf(EnginePaths.faceDb)}，covers=${sizeOf('$support/face_covers')}');

    debugPrint('[REBUILD] 汇总：scan=${sizeOf('$support/scan-cache.json')} '
        'hashes=${sizeOf('$support/hashes.json')} '
        'ocr=${sizeOf('$support/ocr.json')} '
        'faces=${sizeOf('$support/faces.json')} '
        'people=${sizeOf('$support/people.json')} '
        'thumbs=${sizeOf('$support/thumbs')} '
        'covers=${sizeOf('$support/face_covers')} '
        'db=${sizeOf(EnginePaths.faceDb)} '
        'photos=${state.files.length}');
  }, timeout: const Timeout(Duration(minutes: 90)));
}
