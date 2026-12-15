import 'dart:io';

import 'package:flutter/foundation.dart';

import 'motion_lab.dart';

enum MotionBatchPhase {
  idle,
  preparing,
  running,
  pausing,
  paused,
  done,
  stopped,
  error,
}

typedef MotionSplitter = Future<MotionConvertResult> Function(
  String input,
  String output,
);
typedef MotionComposer = Future<MotionConvertResult> Function(
  String image,
  String video,
  String output,
);

class MotionBatch extends ChangeNotifier {
  MotionBatch({
    required this.createOutput,
    this.createArchive,
    this.splitFile = MotionLab.androidToApple,
    this.composePair = MotionLab.appleToAndroid,
  });

  final Future<String> Function() createOutput;
  final Future<String?> Function(String output)? createArchive;
  final MotionSplitter splitFile;
  final MotionComposer composePair;

  MotionBatchPhase _phase = MotionBatchPhase.idle;
  MotionBatchPhase get phase => _phase;
  MotionDirection? _direction;
  MotionDirection? get direction => _direction;
  List<String> _queue = const [];
  List<String> _failed = [];
  Map<String, List<String>> _videos = const {};
  final List<MotionConvertResult> _recent = [];
  final List<MotionConvertResult> _recentFailures = [];
  Iterable<MotionConvertResult> get recent => _recent.toList(growable: false);
  Iterable<MotionConvertResult> get recentFailures =>
      _recentFailures.toList(growable: false);

  String? _outputDirectory;
  String? get outputDirectory => _outputDirectory;
  String? _lastSplitDirectory;
  String? get lastSplitDirectory => _lastSplitDirectory;
  String? _sourceDirectory;
  String? get sourceDirectory => _sourceDirectory ?? _lastSplitDirectory;
  String? _issue;
  String? get issue => _issue;
  bool _archiving = false;
  bool get archiving => _archiving;
  String? _archivePath;
  String? get archivePath => _archivePath;
  String? _archiveIssue;
  String? get archiveIssue => _archiveIssue;
  int _processed = 0;
  int get processed => _processed;
  int get total => _queue.length;
  int get failures => _failed.length;
  int get successes => processed - failures;
  int get remaining => total - processed;
  String? get current =>
      active && _processed < _queue.length ? _queue[_processed] : null;
  bool get active => const {
    MotionBatchPhase.preparing,
    MotionBatchPhase.running,
    MotionBatchPhase.pausing,
  }.contains(phase);
  bool get busy => active || archiving;
  bool get canStart => !busy && phase != MotionBatchPhase.paused;
  bool get canRetry => canStart && failures > 0;
  bool get canArchive =>
      createArchive != null &&
      canStart &&
      _outputDirectory != null &&
      _outputs > 0;
  int _outputs = 0;

  bool setSource(String path) {
    if (!canStart || path.isEmpty) return false;
    _sourceDirectory = path;
    notifyListeners();
    return true;
  }

  Future<void> split(Iterable<String> paths) async {
    if (!canStart) return;
    final selected = paths.toSet().toList(growable: false);
    if (selected.isEmpty) return;
    _begin(MotionDirection.androidToApple);
    _queue = selected;
    await _prepare();
  }

  Future<void> compose(String source) async {
    if (!canStart) return;
    _begin(MotionDirection.appleToAndroid);
    _sourceDirectory = source;
    try {
      final images = <String>[];
      await _indexVideos(source, images: images);
      if (images.isEmpty) {
        _fail('此目录没有 JPEG 照片，请选择包含同名 JPEG 和 MOV／MP4 的文件夹。');
        return;
      }
      _queue = images..sort();
    } on FileSystemException {
      _fail('无法读取来源文件夹，请检查路径和访问权限。');
      return;
    }
    await _prepare();
  }

  void _begin(MotionDirection direction) {
    _direction = direction;
    _phase = MotionBatchPhase.preparing;
    _queue = const [];
    _processed = 0;
    _failed = [];
    _videos = const {};
    _recent.clear();
    _recentFailures.clear();
    _outputDirectory = null;
    _issue = null;
    _outputs = 0;
    _archivePath = null;
    _archiveIssue = null;
    notifyListeners();
  }

  Future<void> _prepare() async {
    try {
      _outputDirectory = await createOutput();
    } on FileSystemException {
      _fail('无法创建输出目录，请检查磁盘空间和写入权限。');
      return;
    }
    await _run();
  }

  void _fail(String message) {
    _issue = message;
    _phase = MotionBatchPhase.error;
    notifyListeners();
  }

  void pause() {
    if (phase != MotionBatchPhase.running) return;
    _phase = MotionBatchPhase.pausing;
    notifyListeners();
  }

  Future<void> resume() async {
    if (phase != MotionBatchPhase.paused) return;
    await _run();
  }

  void stop() {
    if (phase != MotionBatchPhase.paused) return;
    _phase = MotionBatchPhase.stopped;
    notifyListeners();
  }

  Future<void> retryFailed() async {
    if (!canRetry) return;
    final pending = _failed;
    final output = _outputDirectory!;
    final direction = _direction!;
    if (direction == MotionDirection.appleToAndroid) {
      _phase = MotionBatchPhase.preparing;
      _issue = null;
      notifyListeners();
      try {
        await _indexVideos(File(pending.first).parent.path);
      } on FileSystemException {
        _fail('无法重新读取来源文件夹，请恢复访问权限后重试。');
        return;
      }
    }
    _queue = pending;
    _outputDirectory = output;
    _processed = 0;
    _failed = [];
    _recent.clear();
    _recentFailures.clear();
    _issue = null;
    _archivePath = null;
    _archiveIssue = null;
    await _run();
  }

  Future<void> archive() async {
    if (!canArchive) return;
    _archiving = true;
    _archiveIssue = null;
    notifyListeners();
    try {
      final path = await createArchive!(_outputDirectory!);
      if (path == null) {
        _archiveIssue = '打包失败，请确认输出目录仍在，并检查桌面的写入权限和磁盘空间。';
      } else {
        _archivePath = path;
      }
    } on Exception {
      _archiveIssue = '打包失败，请确认输出目录仍在，并检查桌面的写入权限和磁盘空间。';
    } finally {
      _archiving = false;
      notifyListeners();
    }
  }

  Future<void> _run() async {
    _phase = MotionBatchPhase.running;
    notifyListeners();
    final output = _outputDirectory!;
    while (processed < total) {
      if (phase == MotionBatchPhase.pausing) {
        _phase = MotionBatchPhase.paused;
        notifyListeners();
        return;
      }
      final input = _queue[processed];
      final result = await _convert(input, output);
      _processed++;
      _remember(_recent, result);
      if (result.ok) {
        _outputs++;
        if (direction == MotionDirection.androidToApple) {
          _lastSplitDirectory = output;
        }
      } else {
        _failed.add(input);
        _remember(_recentFailures, result);
      }
      if (processed < total) notifyListeners();
    }
    _phase = MotionBatchPhase.done;
    notifyListeners();
  }

  Future<MotionConvertResult> _convert(String input, String output) async {
    try {
      if (direction == MotionDirection.androidToApple) {
        return await splitFile(input, output);
      }
      final stem = _stem(File(input).uri.pathSegments.last.toLowerCase());
      final matches = _videos[stem] ?? const [];
      if (matches.isEmpty) return _failure(input, '没找到同名 MOV 或 MP4。');
      if (matches.length > 1) return _failure(input, '找到多个同名视频，请只保留要配对的一个。');
      return await composePair(input, matches.single, output);
    } on FileSystemException catch (error) {
      final detail = error.osError?.message;
      return _failure(input, '无法读取或写入文件${detail == null ? '。' : '：$detail'}');
    } on FormatException {
      return _failure(input, '文件格式不支持或文件不完整。');
    } on Exception {
      return _failure(input, '转换失败，请检查文件后重试。');
    }
  }

  Future<void> _indexVideos(String source, {List<String>? images}) async {
    final videos = <String, List<String>>{};
    await for (final entry in Directory(source).list(followLinks: false)) {
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last.toLowerCase();
      if (name.endsWith('.mov') || name.endsWith('.mp4')) {
        (videos[_stem(name)] ??= []).add(entry.path);
      } else if (images != null && _isJpeg(name)) {
        images.add(entry.path);
      }
    }
    _videos = videos;
  }

  static bool _isJpeg(String path) =>
      RegExp(r'\.jpe?g$', caseSensitive: false).hasMatch(path);
  static String _stem(String name) => name.substring(0, name.lastIndexOf('.'));
  static MotionConvertResult _failure(String input, String message) =>
      MotionConvertResult(input: input, ok: false, message: message);

  static void _remember(
    List<MotionConvertResult> list,
    MotionConvertResult result,
  ) {
    list.insert(0, result);
    if (list.length > 80) list.removeLast();
  }

  void reset() {
    assert(!busy);
    _phase = MotionBatchPhase.idle;
    _direction = null;
    _queue = const [];
    _failed = [];
    _videos = const {};
    _recent.clear();
    _recentFailures.clear();
    _outputDirectory = null;
    _lastSplitDirectory = null;
    _sourceDirectory = null;
    _issue = null;
    _outputs = 0;
    _archivePath = null;
    _archiveIssue = null;
    _processed = 0;
    notifyListeners();
  }
}
