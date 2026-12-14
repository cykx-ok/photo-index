import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/index_io.dart';
import 'package:photo_index_app/scanner.dart';
import 'package:photo_index_app/similarity.dart';

void main() {
  late Directory directory;
  setUp(() => directory = Directory.systemTemp.createTempSync('photo-index-'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('并发检查点只保留最新快照，失败不会覆盖已有索引', () async {
    final path = '${directory.path}/nested/ocr.json';
    final writer = IndexWriter(path);
    await Future.wait([for (var index = 0; index < 100; index++) writer.save({'序号': index})]);
    await writer.flush();
    expect(await readIndex(path), {'序号': 99});
    await expectLater(writer.save({'bad': Object()}), throwsA(isA<JsonUnsupportedObjectError>()));
    expect(await readIndex(path), {'序号': 99});
    expect(File('$path.tmp').existsSync(), isFalse);
    await writer.save({'序号': 100});
    expect(await readIndex(path), {'序号': 100});
  });

  test('相似度索引保持版本和高位哈希值', () async {
    final file = File('${directory.path}/hashes.json');
    await file.writeAsString('{"v":3,"h":{"a":"ffffffffffffffff","b":"a1","old":"-2","min":"8000000000000000"}}');
    final engine = await SimilarityEngine.load(file, helperPath: '');
    expect(engine.hashes, {'a': -1, 'b': 161, 'old': -2, 'min': -9223372036854775808});
    engine.hashes['c'] = 42;
    await engine.save();
    final restored = await SimilarityEngine.load(file, helperPath: '');
    expect(restored.hashes, engine.hashes);
    expect((await readIndex(file.path))['h']['old'], 'fffffffffffffffe');
    expect((await readIndex(file.path))['v'], 3);
  });

  test('仅未变化的相册复用列表，修改、同量替换和删除都会刷新', () async {
    final cache = <String, Map<String, dynamic>>{};
    final file = File('${directory.path}/测试.mov')..writeAsStringSync('one');
    final first = await scanDirectory(directory.path, cache: cache);
    final unchanged = await scanDirectory(directory.path, cache: cache, previousFiles: first.files);
    expect(unchanged.files, same(first.files));
    expect(unchanged.cacheHits, 1);
    await file.writeAsString('changed');
    final modified = await scanDirectory(directory.path, cache: cache, previousFiles: unchanged.files);
    expect(modified.files.single.size, 7);
    final moved = await file.rename('${directory.path}/不同.mov');
    final replaced = await scanDirectory(directory.path, cache: cache, previousFiles: modified.files);
    expect(replaced.files.single.fullPath, moved.path);
    await moved.delete();
    final empty = await scanDirectory(directory.path, cache: cache, previousFiles: replaced.files);
    expect(empty.files, isEmpty);
    expect(cache, isEmpty);
  });
}
