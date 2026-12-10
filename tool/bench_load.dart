import 'dart:convert';
import 'dart:io';
void main() {
  final dir = '${Platform.environment['HOME']}/Library/Application Support/相册小帮手';
  for (final n in ['scan-cache.json', 'ocr.json', 'hash 用 hashes.json']) {
    final f = File('$dir/${n.split(' ').first}');
    if (!f.existsSync()) continue;
    final sw = Stopwatch()..start();
    final s = f.readAsStringSync();
    final t1 = sw.elapsedMilliseconds;
    final o = jsonDecode(s);
    print('$n  ${(s.length/1048576).toStringAsFixed(1)}MB  读取 ${t1}ms  解析 ${sw.elapsedMilliseconds - t1}ms  ${o is Map ? o.length : (o as List).length} 项');
  }
}
