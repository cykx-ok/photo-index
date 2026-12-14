import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

Future<dynamic> readIndex(String path) => Isolate.run(() => jsonDecode(File(path).readAsStringSync()));

Future<void> _writeSnapshot(String path, Object data, Object Function(Object)? encode) => Isolate.run(() {
  final temporary = File('$path.tmp');
  try {
    temporary.parent.createSync(recursive: true);
    temporary.writeAsStringSync(jsonEncode(encode == null ? data : encode(data)));
    temporary.renameSync(path);
  } finally {
    if (temporary.existsSync()) temporary.deleteSync();
  }
});

class IndexWriter {
  final String path;
  final Object Function(Object)? encode;
  IndexWriter(this.path, {this.encode});

  Future<void>? _active;
  Object? _pending;

  Future<void> save(Object data) {
    _pending = data;
    return _active ??= _drain();
  }

  Future<void> _drain() async {
    try {
      while (_pending != null) {
        final snapshot = _pending!;
        _pending = null;
        try {
          await _writeSnapshot(path, snapshot, encode);
        } on FileSystemException {
          if (_pending == null) rethrow;
        }
      }
    } finally {
      _active = null;
    }
  }

  Future<void> flush() async => await _active;
}
