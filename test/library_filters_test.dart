import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/store.dart';

void main() {
  test('相似分组换库失效，旧异步结果不可覆盖新图库', () async {
    final directory = await Directory.systemTemp.createTemp('similar-test-');
    addTearDown(() => directory.delete(recursive: true));
    final manager = JobManager(File('${directory.path}/jobs.json'));
    await manager.ready;
    final state = AppState(manager);
    addTearDown(state.dispose);
    state.files = List.generate(
      3,
      (index) => MediaFile(
        name: '$index.jpg',
        fullPath: '/demo/$index.jpg',
        relPath: '$index.jpg',
        suffix: '.jpg',
        size: index + 10,
        modified: DateTime(2026),
      ),
    );
    for (final file in state.files) {
      state.similarity.hashes[file.fullPath] = 123;
    }
    await state.refreshDuplicates();
    expect(state.duplicateGroups.single, hasLength(3));
    expect(state.groupSharesFingerprint(state.duplicateGroups.single), isTrue);
    final pending = state.refreshDuplicates();
    state.files = [state.files.first];
    await state.refreshDuplicates();
    await pending;
    expect(state.duplicateGroups, isEmpty);
    expect(state.duplicatesReady, isTrue);
  });
  test('换库后不恢复同前缀旧目录、越界路径，时间相同时按路径排序', () async {
    final directory = await Directory.systemTemp.createTemp('library-root-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/cache.json');
    final row = MediaFile(
      name: 'sample.jpg',
      fullPath: '/demo/sample.jpg',
      relPath: 'sample.jpg',
      suffix: '.jpg',
      size: 900,
      modified: DateTime(2026),
    ).toJson();
    await file.writeAsString(
      jsonEncode({
        for (final path in [
          '/demo-old/a.jpg',
          '/demo/z.jpg',
          '/demo/../old.jpg',
          '/demo/a.jpg',
        ])
          path: row,
      }),
    );
    for (final root in ['/demo/', '/demo']) {
      final (cache, photos) = await AppState.restoreLibrary(file.path, root);
      expect(cache.length, 2);
      expect(photos.map((item) => item.relPath), ['a.jpg', 'z.jpg']);
    }
  });
  test('人物索引只保留当前图库的唯一文件，失效封面不回显', () {
    final group = FaceCluster.fromIndex({
      'files': ['old', 'new', 'new', null],
      'id': 4,
      'cover': 'old.jpg',
    }, (path) => path == 'new');
    expect(group!.files, ['new']);
    expect(group.count, 1);
    expect(group.cover, isNull);
    for (final row in [
      null,
      1,
      {},
      {
        'id': 4,
        'files': ['removed'],
      },
    ]) {
      expect(FaceCluster.fromIndex(row, (_) => false), isNull);
    }
  });

  test('多条件交集、反复切换、日期与文字页隔离', () async {
    final seed = int.parse(Platform.environment['PHOTO_SEED'] ?? '42');
    final random = Random(seed);
    final directory = await Directory.systemTemp.createTemp('filter-test-');
    addTearDown(() => directory.delete(recursive: true));
    final manager = JobManager(File('${directory.path}/jobs.json'));
    await manager.ready;
    final state = AppState(manager);
    addTearDown(state.dispose);
    final library = List.generate(
      20000,
      (index) =>
          MediaFile(
              name: 'image$index.jpg',
              fullPath: '/demo/$index.jpg',
              relPath: '$index.jpg',
              suffix: '.jpg',
              size: (index % 20) * 1048576,
              modified: DateTime(2025, 1, 1 + index % 31),
            )
            ..gpsLat = (index % 3 == 0 ? 999 : 0)
            ..gpsLon = (index.isEven ? 0 : null)
            ..make = (index % 5 == 0 ? '  ' : 'Apple')
            ..dateSource = (index % 7 == 0 ? 'filename' : 'exif'),
    );
    state.files = library;
    final active = <LibraryFilter>{};
    for (var round = 0; round < 40; round++) {
      final filter = LibraryFilter.values[random.nextInt(4)];
      if (!active.add(filter)) active.remove(filter);
      state.toggleFilter(filter);
      final dated = random.nextBool();
      state.setPhotoDates(
        dated ? DateTime(2025, 1, 11) : null,
        dated ? DateTime(2025, 1, 20) : null,
      );
      final query = ['', 'image1', 'image12', '"image2"'][random.nextInt(4)];
      state.query = query;
      final expected = <MediaFile>[];
      for (var index = 0; index < library.length; index++) {
        if (dated && (index % 31 < 10 || index % 31 >= 20)) continue;
        if (active.contains(LibraryFilter.large) && index % 20 < 10) continue;
        if (active.contains(LibraryFilter.located) &&
            (index.isOdd || index % 3 == 0))
          continue;
        if (active.contains(LibraryFilter.camera) && index % 5 == 0) continue;
        if (active.contains(LibraryFilter.missingDate) && index % 7 != 0)
          continue;
        if (library[index].name.contains(query.replaceAll('"', '')))
          expected.add(library[index]);
      }
      expect(
        state.visible,
        orderedEquals(expected),
        reason: 'seed=$seed round=$round',
      );
      expect(state.visible, same(state.visible));
    }
    state.section = Section.text;
    state.query = '';
    state.ocr = {library.first.fullPath: 'receipt'};
    expect(state.visible, [library.first]);
  });
}
