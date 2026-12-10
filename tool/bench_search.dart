import 'dart:convert';
import 'dart:io';

/// 量化“搜索索引”的收益：老做法每次按键都把每张照片的名字/路径/设备/日期拼一遍。
void main() {
  final f = File('${Platform.environment['HOME']}/Library/Application Support/相册小帮手/scan-cache.json');
  if (!f.existsSync()) { print('没有索引'); return; }
  final data = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  final rows = <List<String>>[];
  data.forEach((k, v) {
    final name = k.substring(k.lastIndexOf('/') + 1);
    final m = v as Map<String, dynamic>;
    final date = (m['dateTaken'] ?? '') as String? ?? '';
    rows.add([name, k, (m['make'] ?? '') as String? ?? '', (m['model'] ?? '') as String? ?? '', date]);
  });

  String blob(List<String> r) => '${r[0]} ${r[1]} ${r[2]} ${r[3]} ${r[4]} '.toLowerCase();

  // 老做法：每次按键都重新拼 + 转小写
  var sw = Stopwatch()..start();
  var hits = 0;
  for (var round = 0; round < 5; round++) {
    for (final r in rows) {
      if (blob(r).contains('img_2025')) hits++;
    }
  }
  final oldMs = sw.elapsedMilliseconds / 5;

  // 新做法：第一次用到时拼好，之后只做 contains
  sw = Stopwatch()..start();
  final cache = [for (final r in rows) blob(r)];
  final buildMs = sw.elapsedMilliseconds;
  sw = Stopwatch()..start();
  hits = 0;
  for (var round = 0; round < 5; round++) {
    for (final b in cache) {
      if (b.contains('img_2025')) hits++;
    }
  }
  final newMs = sw.elapsedMilliseconds / 5;

  final bytes = cache.fold<int>(0, (a, b) => a + b.length);
  print('照片 ${rows.length} 张，命中 $hits');
  print('老做法：${oldMs.toStringAsFixed(1)} ms/次按键');
  print('新做法：${newMs.toStringAsFixed(1)} ms/次按键（首次建索引 ${buildMs}ms，常驻 ${(bytes / 1048576).toStringAsFixed(1)} MB）');
  print('每次按键省 ${(oldMs - newMs).toStringAsFixed(1)} ms，快 ${(oldMs / newMs).toStringAsFixed(1)} 倍');
}
