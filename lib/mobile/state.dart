import 'dart:async';

import 'package:flutter/foundation.dart';

import 'media_api.dart';

/// 各页共享的一份媒体列表 + 权限状态。
class MobileState extends ChangeNotifier {
  final MediaApi api = MediaApi();

  PermState perm = const PermState();
  final Map<String, JobInfo> jobs = {};
  int motionRevision = 0;
  List<MediaItem> _items = const [];
  List<MediaItem>? _images, _videos, _motions;
  List<MediaItem> get items => _items;
  set items(List<MediaItem> value) {
    _items = List.unmodifiable(value);
    _images = _videos = _motions = null;
    hashes.clear();
  }

  /// 相似页算过的画面指纹（key -> 64 位 dHash），给大图页「找相似」复用
  final Map<String, int> hashes = {};
  bool loading = false;
  bool booted = false;
  String? error;
  bool _disposed = false;
  bool _askedNotify = false;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final job in jobs.values) {
      job.cancelled = true;
      job.wake();
    }
    super.dispose();
  }

  Future<void> boot() async {
    loading = true;
    _changed();
    try {
      perm = await api.permissions();
      booted = true;
      if (perm.usable) {
        await load();
        await _loadMotionProbed();
        return;
      }
    } catch (e) {
      error = '$e';
    }
    loading = false;
    _changed();
  }

  Future<void>? _pendingLoad;
  Future<void> load() =>
      _pendingLoad ??= _load().whenComplete(() => _pendingLoad = null);

  Future<void> _load() async {
    loading = true;
    error = null;
    _changed();
    try {
      items = await api.query();
      perm = await api.permissions();
    } catch (e) {
      error = '$e';
    }
    loading = false;
    booted = true;
    _changed();
  }

  Future<void> ask({bool force = false}) async {
    perm = await api.request(force: force);
    _changed();
    if (perm.usable) await load();
  }

  List<MediaItem> get images =>
      _images ??= List.unmodifiable(items.where((item) => !item.isVideo));
  List<MediaItem> get videos =>
      _videos ??= List.unmodifiable(items.where((item) => item.isVideo));

  /// 实况页扫出来的 id（系统没打 is_motion 标记的也算，避免两边数字打架）
  final Set<String> motionProbed = {};

  List<MediaItem> get motions => _motions ??= List.unmodifiable(
    items.where((item) => item.isMotion || motionProbed.contains(item.key)),
  );

  /// 实况页扫完一次就把结果记下来，首页角标和概览数字都跟着它走；
  /// 顺手存一份，下次打开不用重扫
  Future<void> setMotionProbed(Iterable<String> ids) async {
    motionRevision++;
    _motions = null;
    motionProbed
      ..clear()
      ..addAll(ids);
    _changed();
    try {
      await api.kvSet('motionProbed', motionProbed.join(','));
    } catch (_) {}
  }

  Future<void> _loadMotionProbed() async {
    try {
      final raw = await api.kvGet('motionProbed');
      if (raw.isEmpty) return;
      motionRevision++;
      _motions = null;
      motionProbed.addAll(raw.split(',').where((e) => e.isNotEmpty));
      _changed();
    } catch (_) {}
  }
}

/// 一条可暂停的后台任务（人脸 / 相似 / 文字 / 导出）
class JobInfo {
  final String key;
  final String name;
  bool running = false;
  bool paused = false;
  bool changing = false;
  Completer<void>? _resume;
  final Stopwatch _refresh = Stopwatch();
  void wake() {
    paused = false;
    _resume?.complete();
    _resume = null;
  }

  bool cancelled = false;
  int done = 0;
  int total = 0;
  String note = '';
  JobInfo(this.key, this.name);
}

extension JobHub on MobileState {
  JobInfo job(String key, String name) =>
      jobs.putIfAbsent(key, () => JobInfo(key, name));

  void jobStart(String key, String name, int total) {
    if (_disposed) return;
    final j = job(key, name)
      ..running = true
      ..wake()
      ..cancelled = false
      ..done = 0
      ..total = total
      ..note = '';
    // 安卓 13+ 通知是运行时权限：真开始干长活了再要一次，比一进应用就弹更讲道理
    if (!_askedNotify) {
      _askedNotify = true;
      api.requestNotify();
    }
    api.jobNotify(
      name,
      key == 'backup'
          ? (total > 0 ? '共 $total 个文件 · 正在打包' : '正在打包')
          : total > 0
          ? '共 $total 张 · 切走也会继续，下拉通知栏看进度'
          : '正在处理 · 切走也会继续，下拉通知栏看进度',
      done: 0,
      total: total,
    );
    j._refresh
      ..reset()
      ..start();
    _changed();
  }

  void jobProgress(String key, int done, [int? total]) {
    final j = jobs[key];
    if (j == null) return;
    j.done = done;
    if (total != null) j.total = total;
    if (j.paused || j.cancelled || !j.running) return;
    if (done == j.total || j._refresh.elapsedMilliseconds >= 180) {
      j._refresh.reset();
      final pct = j.total == 0 ? 0 : (done * 100 / j.total).round();
      api.jobNotify(
        j.name,
        key == 'backup' && done == j.total
            ? '正在完成 ZIP…'
            : '$done/${j.total} · $pct%',
        done: done,
        total: j.total,
      );
      _changed();
    }
  }

  void jobEnd(String key, [String note = '完成']) {
    final j = jobs[key];
    if (j == null) return;
    j.running = false;
    j.wake();
    j.note = j.cancelled ? '已停止' : note;
    // 还有别的任务在跑就继续挂着进度条；全干完了收掉，并补一条「完成」提示
    if (!jobs.values.any((job) => job.running && !job.cancelled)) {
      final body = j.cancelled
          ? j.note
          : (key == 'backup' || note.contains('失败') || note.startsWith('完成'))
          ? note
          : '完成 · $note';
      api.jobNotify(j.name, body, finish: true);
    }
    _changed();
  }

  void jobCancel(String key) {
    final j = jobs[key];
    if (j == null || !j.running || j.cancelled) return;
    j.cancelled = true;
    j.wake();
    if (!jobs.values.any((e) => e.running && !e.cancelled)) {
      api.jobNotify('', '', stop: true);
    }
    _changed();
  }

  Future<void> jobTogglePause(String key) async {
    final j = jobs[key];
    if (j == null || !j.running || j.cancelled || j.changing) return;
    if (key == 'backup') {
      j.changing = true;
      _changed();
      final accepted = await api.pauseBackup(!j.paused);
      j.changing = false;
      if (!accepted || !j.running || j.cancelled) {
        _changed();
        return;
      }
    }
    j.paused = !j.paused;
    if (j.paused) {
      j._resume = Completer<void>();
      api.jobNotify(
        j.name,
        '已暂停 · ${j.done}/${j.total} · 点这里回到应用继续',
        done: j.done,
        total: j.total,
      );
    } else {
      j.wake();
      api.jobNotify(
        j.name,
        '${j.done}/${j.total} · 继续中',
        done: j.done,
        total: j.total,
      );
    }
    _changed();
  }

  bool isPaused(String key) => jobs[key]?.paused ?? false;

  bool isCancelled(String key) => jobs[key]?.cancelled ?? false;

  /// 暂停时在这里等，直到继续或取消
  Future<void> waitIfPaused(String key) async {
    while (isPaused(key) && !isCancelled(key)) {
      await jobs[key]!._resume!.future;
    }
  }
}
