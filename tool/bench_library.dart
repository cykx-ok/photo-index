import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/jobs.dart';
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/store.dart';

void main() {
  test('两万项图库：人物路径查找与连续文字搜索', () {
    final home = Directory.systemTemp.createTempSync('library-bench-');
    addTearDown(() => home.deleteSync(recursive: true));
    final state = AppState(JobManager(File('${home.path}/jobs.json')));
    state.files = List.generate(20000, (index) {
      final name = 'IMG_$index.jpg';
      return MediaFile(
        name: name,
        fullPath: '/demo/$name',
        relPath: name,
        size: 1024,
        suffix: '.jpg',
        modified: DateTime(2025, 1, 1),
      );
    });
    state.ocr = {
      for (final file in state.files)
        file.fullPath: '旅行记录 Ticket 北京 上海 Booking ${file.name}',
    };
    state.section = Section.text;
    final paths = [for (var index = 0; index < 1000; index++) state.files[index * 19].fullPath];
    const queries = ['img_1', 'img_12', 'img_123', 'img_1234', 'img_12345'];
    final lookup = <int>[];
    final search = <int>[];
    for (var round = 0; round < 7; round++) {
      final timer = Stopwatch()..start();
      final found = paths.where((path) => state.byPath(path) != null).length;
      lookup.add(timer.elapsedMicroseconds);
      expect(found, paths.length);
      timer.reset();
      final counts = <int>[];
      for (final query in queries) {
        state.query = query;
        counts.add(state.visible.length);
      }
      search.add(timer.elapsedMicroseconds);
      expect(counts, [11111, 1111, 111, 11, 1]);
    }
    debugPrint('首轮 1000 次路径查找（含建索引）${lookup.first} µs');
    lookup.sort();
    search.sort();
    debugPrint('中位耗时：1000 次路径查找 ${lookup[3]} µs，5 次连续搜索 ${search[3]} µs');
  });
}
