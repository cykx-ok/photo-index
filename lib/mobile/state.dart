import 'package:flutter/foundation.dart';

import 'media_api.dart';

/// 各页共享的一份媒体列表 + 权限状态。
class MobileState extends ChangeNotifier {
  final MediaApi api = MediaApi();

  PermState perm = const PermState();
  List<MediaItem> items = const [];

  /// 相似页算过的画面指纹（key -> 64 位 dHash），给大图页「找相似」复用
  final Map<String, int> hashes = {};
  bool loading = false;
  bool booted = false;
  String? error;

  Future<void> boot() async {
    loading = true;
    notifyListeners();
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
    notifyListeners();
  }

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      items = await api.query();
      perm = await api.permissions();
    } catch (e) {
      error = '$e';
    }
    loading = false;
    booted = true;
    notifyListeners();
  }

  Future<void> ask({bool force = false}) async {
    perm = await api.request(force: force);
    notifyListeners();
    if (perm.usable) await load();
  }

  List<MediaItem> get images => items.where((e) => !e.isVideo).toList();
  List<MediaItem> get videos => items.where((e) => e.isVideo).toList();
  /// 实况页扫出来的 id（系统没打 is_motion 标记的也算，避免两边数字打架）
  final Set<String> motionProbed = {};

  List<MediaItem> get motions =>
      items.where((e) => e.isMotion || motionProbed.contains(e.key)).toList();

  /// 实况页扫完一次就把结果记下来，首页角标和概览数字都跟着它走；
  /// 顺手存一份，下次打开不用重扫
  Future<void> setMotionProbed(Iterable<String> ids) async {
    motionProbed
      ..clear()
      ..addAll(ids);
    notifyListeners();
    try {
      await api.kvSet('motionProbed', motionProbed.join(','));
    } catch (_) {}
  }

  Future<void> _loadMotionProbed() async {
    try {
      final raw = await api.kvGet('motionProbed');
      if (raw.isEmpty) return;
      motionProbed.addAll(raw.split(',').where((e) => e.isNotEmpty));
      notifyListeners();
    } catch (_) {}
  }
}

/// 一条可暂停的后台任务（人脸 / 相似 / 文字 / 导出）
class JobInfo {
  final String key;
  final String name;
  bool running = false;
  bool paused = false;
  bool cancelled = false;
  int done = 0;
  int total = 0;
  String note = '';
  JobInfo(this.key, this.name);
}

extension JobHub on MobileState {
  static final Map<String, JobInfo> _jobs = {};
  static bool _askedNotify = false;

  Map<String, JobInfo> get jobs => _jobs;

  JobInfo job(String key, String name) =>
      _jobs.putIfAbsent(key, () => JobInfo(key, name));

  void jobStart(String key, String name, int total) {
    final j = job(key, name)
      ..running = true
      ..paused = false
      ..cancelled = false
      ..done = 0
      ..total = total
      ..note = '';
    // 安卓 13+ 通知是运行时权限：真开始干长活了再要一次，比一进应用就弹更讲道理
    if (!_askedNotify) {
      _askedNotify = true;
      api.requestNotify();
    }
    api.jobNotify(name,
        key == 'backup'
            ? (total > 0 ? '共 $total 个文件 · 正在打包' : '正在打包')
            : total > 0 ? '共 $total 张 · 切走也会继续，下拉通知栏看进度' : '正在处理 · 切走也会继续，下拉通知栏看进度',
        done: 0, total: total);
    notifyListeners();
    j.toString();
  }

  void jobProgress(String key, int done, [int? total]) {
    final j = jobs[key];
    if (j == null) return;
    j.done = done;
    if (total != null) j.total = total;
    if (key == 'backup' || done % 5 == 0) {
      final pct = j.total == 0 ? 0 : (done * 100 / j.total).round();
      api.jobNotify(j.name,
          key == 'backup' && done == j.total ? '正在完成 ZIP…' : '$done/${j.total} · $pct%',
          done: done, total: j.total);
      notifyListeners();
    }
  }

  void jobEnd(String key, [String note = '完成']) {
    final j = jobs[key];
    if (j == null) return;
    j.running = false;
    j.paused = false;
    j.note = note;
    // 还有别的任务在跑就继续挂着进度条；全干完了收掉，并补一条「完成」提示
    if (!jobs.values.any((e) => e.running)) {
      final body = (key == 'backup' || note.contains('失败') || note.startsWith('完成'))
          ? note
          : '完成 · $note';
      api.jobNotify(j.name, body, finish: true);
    }
    notifyListeners();
  }

  void jobCancel(String key) {
    final j = jobs[key];
    if (j == null) return;
    j.cancelled = true;
    j.paused = false;
    if (!jobs.values.any((e) => e.running && !e.cancelled)) {
      api.jobNotify('', '', stop: true);
    }
    notifyListeners();
  }

  void jobTogglePause(String key) {
    final j = jobs[key];
    if (j == null || !j.running) return;
    j.paused = !j.paused;
    if (j.paused) {
      api.jobNotify(j.name, '已暂停 · ${j.done}/${j.total} · 点这里回到应用继续',
          done: j.done, total: j.total);
    } else {
      api.jobNotify(j.name, '${j.done}/${j.total} · 继续中',
          done: j.done, total: j.total);
    }
    notifyListeners();
  }

  bool isPaused(String key) => jobs[key]?.paused ?? false;

  bool isCancelled(String key) => jobs[key]?.cancelled ?? false;

  /// 暂停时在这里等，直到继续或取消
  Future<void> waitIfPaused(String key) async {
    while (isPaused(key) && !isCancelled(key)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
}
