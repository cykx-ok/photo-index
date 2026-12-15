/// 任务系统：所有耗时操作都是可暂停、可恢复的后台任务。
///
/// 每个任务的状态会存到磁盘，重开应用后能接着上次的进度继续。
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

enum JobKind { scan, face, similarity, ocr, thumbs, export }

enum JobState { idle, running, paused, done, error, unavailable }

class Job extends ChangeNotifier {
  final JobKind kind;
  JobState state = JobState.idle;
  int done = 0;
  int total = 0;
  String note = '';
  DateTime? finishedAt;

  /// 正在处理的文件路径（给界面显示缩略图）
  String? current;

  /// 最近几条结果摘要，例如识别出的文字、找到的人脸数
  final List<String> recent = [];

  /// 本次运行开始的时间和当时的进度，用来估算剩余时间。
  DateTime? _startedAt;
  int _startedAtDone = 0;

  /// 运行器每处理一批前检查；为 true 时运行器应停下并保存进度。
  bool stopRequested = false;

  /// 本任务正在跑的子进程 PID（用于显示实时 CPU / 内存占用）
  final Set<int> pids = {};

  /// 由采样器定时刷新：所有子进程（含孙进程）合计的 CPU% 与常驻内存
  double cpu = 0;
  int memKb = 0;

  void setUsage(double cpuPercent, int rssKb) {
    if ((cpu - cpuPercent).abs() < 1 && (memKb - rssKb).abs() < 2048) return;
    cpu = cpuPercent;
    memKb = rssKb;
    notifyListeners();
  }

  String get usageText {
    if (pids.isEmpty) return '';
    final cpuText = cpu >= 10 ? cpu.round().toString() : cpu.toStringAsFixed(1);
    // memKb 是 KB：先换成 MB，再决定用 MB 还是 GB 显示
    final mb = memKb / 1024;
    final mem = mb < 1024
        ? '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB'
        : '${(mb / 1024).toStringAsFixed(1)} GB';
    return 'CPU $cpuText%  ·  内存 $mem';
  }

  Job(this.kind);

  bool get shouldStop => stopRequested;

  double get progress => total <= 0 ? 0 : (done / total).clamp(0.0, 1.0);

  bool get isRunning => state == JobState.running;
  bool get isBusy => state == JobState.running || state == JobState.paused;

  /// 本次运行已用时间
  Duration? get elapsed =>
      _startedAt == null ? null : DateTime.now().difference(_startedAt!);

  /// 处理速度（张/秒），刚开始时返回 null
  double? get rate {
    if (_startedAt == null || done <= _startedAtDone) return null;
    final seconds =
        DateTime.now().difference(_startedAt!).inMilliseconds / 1000;
    if (seconds < 1) return null;
    return (done - _startedAtDone) / seconds;
  }

  String get title => switch (kind) {
    JobKind.scan => '扫描照片',
    JobKind.face => '人脸分析',
    JobKind.similarity => '相似度计算',
    JobKind.ocr => '图中文字识别',
    JobKind.thumbs => '缩略图缓存',
    JobKind.export => '导出压缩副本',
  };

  String get summary => switch (kind) {
    JobKind.scan => '读取照片信息，识别实况照片',
    JobKind.face => '找出照片里的人并按人物分组',
    JobKind.similarity => '为每张照片计算特征，用于找相似图片',
    JobKind.ocr => '读出截图和图片里的文字，用于搜索',
    JobKind.thumbs => '为每张照片生成小图，浏览滚动更顺，后续分析也更快',
    JobKind.export => '按选择的范围把照片压小写出一份副本，原图不动',
  };

  /// 估算剩余时间；刚开始时返回 null。
  Duration? get remaining {
    if (!isRunning || shouldStop || total <= done || _startedAt == null || done <= _startedAtDone) return null;
    final elapsed = DateTime.now().difference(_startedAt!);
    final perItem = elapsed.inMilliseconds / (done - _startedAtDone);
    return Duration(milliseconds: (perItem * (total - done)).round());
  }

  static String formatDuration(Duration d) {
    final m = d.inMinutes, s = d.inSeconds % 60;
    if (d.inHours >= 1) return '${d.inHours} 小时 ${m % 60} 分';
    if (m >= 1) return '$m 分 $s 秒';
    return '$s 秒';
  }

  void begin() {
    state = JobState.running;
    stopRequested = false;
    finishedAt = null;
    current = null;
    note = '';
    _startedAt = DateTime.now();
    _startedAtDone = done;
    recent.clear();
    notifyListeners();
  }

  /// 更新正在处理的文件。界面据此显示缩略图。
  void setCurrent(String? path) {
    if (current == path) return;
    current = path;
    notifyListeners();
  }

  /// 记一条最近的结果摘要，最多保留 4 条。
  void addRecent(String text) {
    if (text.isEmpty) return;
    recent.insert(0, text);
    if (recent.length > 4) recent.removeLast();
    notifyListeners();
  }

  void update({int? done, int? total, String? note}) {
    this.done = done ?? this.done;
    this.total = total ?? this.total;
    if (!shouldStop) this.note = note ?? this.note;
    notifyListeners();
  }

  void finish(JobState result, {String? note}) {
    state = result;
    current = null;
    this.note = note ?? this.note;
    // 完成时把进度补满：任务中途停顿过的话 done 会停在检查点，
    // 界面上就会出现“已完成 20%”这种自相矛盾的进度条
    if (result == JobState.done && total > 0 && done < total) done = total;
    if (result == JobState.done) finishedAt = DateTime.now();
    if (result == JobState.paused && (this.note.isEmpty || this.note == '正在暂停…'))
      this.note = '已暂停，可以从这里继续';
    notifyListeners();
  }

  Map<String, dynamic> toJson() => {
    'state': state.name,
    'done': done,
    'total': total,
    'note': note,
    'finishedAt': finishedAt?.toIso8601String(),
  };

  void restore(Map<String, dynamic> j) {
    final s = j['state'] as String?;
    // 上次退出时还在运行的任务，现在视为暂停
    state = switch (s) {
      'running' => JobState.paused,
      'unavailable' when kind == JobKind.face => JobState.error,
      _ => JobState.values.firstWhere(
        (value) => value.name == s,
        orElse: () => JobState.idle,
      ),
    };
    done = j['done'] as int? ?? 0;
    total = j['total'] as int? ?? 0;
    note = j['note'] as String? ?? '';
    finishedAt = DateTime.tryParse(j['finishedAt'] as String? ?? '');
    if (state == JobState.paused) note = '上次没有做完，可以从这里继续';
  }
}

class JobManager extends ChangeNotifier {
  final Map<JobKind, Job> jobs = {for (final k in JobKind.values) k: Job(k)};
  final Map<JobKind, Future<void> Function(Job)> _runners = {};
  final File _stateFile;
  late final Future<void> ready;

  JobManager(this._stateFile) {
    ready = _load();
    for (final job in jobs.values) {
      job.addListener(notifyListeners);
    }
  }

  Job operator [](JobKind kind) => jobs[kind]!;

  bool get anyRunning => jobs.values.any((j) => j.isRunning);

  List<Job> get all => jobs.values.toList();

  void register(JobKind kind, Future<void> Function(Job job) runner) =>
      _runners[kind] = runner;

  Future<void> start(JobKind kind, {bool retryUnavailable = false}) async {
    final generation = _pauseGeneration;
    await ready;
    if (generation != _pauseGeneration) return;
    final job = jobs[kind]!;
    final runner = _runners[kind];
    if (runner == null ||
        job.isRunning ||
        (job.state == JobState.unavailable && !retryUnavailable))
      return;
    job.begin();
    try {
      await runner(job);
    } catch (e) {
      job.finish(JobState.error, note: '出错了：$e');
    }
    await save();
  }

  /// 请求暂停。运行器会在下一批处理前停下并保存进度。
  void pause(JobKind kind) {
    final job = jobs[kind]!;
    if (!job.isRunning || job.stopRequested) return;
    job.stopRequested = true;
    job.note = '正在暂停…';
    // 直接把子进程结束掉：引擎都是按批提交的（人脸 64 行一个事务、
    // 文字每 500 张落一次盘），杀进程不会丢已完成的部分，
    // 否则用户点了暂停要等后台把手里那几千张跑完才停。
    for (final pid in job.pids.toList()) {
      try {
        Process.killPid(pid);
      } catch (_) {}
    }
    job.notifyListeners();
  }

  int _pauseGeneration = 0;
  int get pauseGeneration => _pauseGeneration;

  void pauseAll() {
    _pauseGeneration++;
    for (final kind in JobKind.values) {
      pause(kind);
    }
  }

  /// 清空结果，回到未开始状态。
  void reset(JobKind kind) {
    final job = jobs[kind]!;
    if (job.isRunning) return;
    job
      ..state = JobState.idle
      ..stopRequested = false
      ..done = 0
      ..total = 0
      ..note = ''
      ..current = null
      ..finishedAt = null;
    job.recent.clear();
    job.notifyListeners();
    save();
  }

  void markUnavailable(JobKind kind, String reason) {
    final job = jobs[kind]!;
    job.state = JobState.unavailable;
    job.note = reason;
    job.notifyListeners();
  }

  Future<void> _saving = Future.value();

  Future<void> save() => _saving = _saving.then((_) async {
    final temp = File('${_stateFile.path}.tmp');
    try {
      await _stateFile.parent.create(recursive: true);
      final data = {
        for (final entry in jobs.entries) entry.key.name: entry.value.toJson(),
      };
      await temp.writeAsString(jsonEncode(data), flush: true);
      await temp.rename(_stateFile.path);
    } catch (_) {}
  });

  Future<void> _load() async {
    try {
      if (!_stateFile.existsSync()) return;
      final data =
          jsonDecode(await _stateFile.readAsString()) as Map<String, dynamic>;
      data.forEach((k, v) {
        final kind = JobKind.values.where((e) => e.name == k).firstOrNull;
        if (kind != null && v is Map<String, dynamic>) jobs[kind]!.restore(v);
      });
    } catch (_) {}
  }
}
