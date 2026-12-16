import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show compute, kReleaseMode;
import 'package:flutter/services.dart';

import '../brand.dart';
import 'app.dart';
import 'media_api.dart';
import 'motion.dart';
import 'people.dart';
import 'similar.dart';
import 'state.dart';
import 'theme.dart';

Color get _bg => cBg;
Color get _surface => cSurface;
Color get _surfaceHi => cSurfaceHi;
Color get _accent => cAccent;
Color get _textPri => cTextPri;
Color get _textSec => cTextSec;

class MobileShellApp extends StatefulWidget {
  const MobileShellApp({super.key});

  @override
  State<MobileShellApp> createState() => _MobileShellAppState();
}

class _MobileShellAppState extends State<MobileShellApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restore();
  }

  @override
  void didChangePlatformBrightness() {
    if (themeMode == 0) themeRev.value++;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _restore() async {
    final revision = themeRev.value;
    try {
      final saved = int.tryParse(await MediaApi().kvGet('theme.mode'));
      if (mounted && revision == themeRev.value && saved != null && saved >= 0 && saved <= 2) {
        themeMode = saved;
        themeRev.value++;
      }
    } catch (_) {}
    if (!mounted) return;
    // 后台任务的进度/完成通知要用：安卓 13+ 是运行时权限，拒了也不影响应用本身。
    // iOS 走临时授权（provisional），系统不会弹窗，通知安静进通知中心；
    // 想升级成横幅，去「设置」页点「通知」那行进系统设置。
    try {
      await MediaApi().requestNotify();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: themeRev,
      builder: (context, _, __) {
        systemIsLight = WidgetsBinding
                .instance.platformDispatcher.platformBrightness ==
            Brightness.light;
        final light = isLight;
        // 状态栏/导航栏图标跟主题走，暗色下是白字（否则压在照片上看不清）
        SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
          statusBarBrightness: light ? Brightness.light : Brightness.dark,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness:
              light ? Brightness.dark : Brightness.light,
        ));
        return MaterialApp(
          title: appName,
          debugShowCheckedModeBanner: false,
          // 日期选择器、复制粘贴菜单这些系统控件跟着中文走
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
          theme: ThemeData(
            useMaterial3: true,
            brightness: light ? Brightness.light : Brightness.dark,
            scaffoldBackgroundColor: _bg,
            colorScheme: seaColors(light ? Brightness.light : Brightness.dark),
            fontFamilyFallback: const ['Noto Sans CJK SC', 'PingFang SC'],
          ),
          home: const MobileShell(),
        );
      },
    );
  }
}

class MobileShell extends StatefulWidget {
  const MobileShell({super.key});

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> {
  final _state = MobileState();
  final _settingsKey = GlobalKey<_SettingsTabState>();

  void _openTasks() {
    setState(() => _tab = 5);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tab == 5) _settingsKey.currentState?._jumpTo(3);
    });
  }
  /// 验收用：--dart-define=START_TAB=2 可以直接落在某个标签页（默认 0 照片）
  /// 发布版忽略这个编译期变量，永远从照片页进。
  static final int _startTab =
      kReleaseMode ? 0 : const int.fromEnvironment('START_TAB');
  int _tab = _startTab;

  @override
  void initState() {
    super.initState();
    _state.boot().then((_) {
      if (!mounted || kAutoOpen != 'viewer') return;
      if (_state.items.isEmpty) return;
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PhotoViewerPage(
          items: _state.items,
          index: 0,
          api: _state.api,
        ),
      ));
    });
    themeRev.addListener(_onTheme);
  }

  void _onTheme() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    themeRev.removeListener(_onTheme);
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: IndexedStack(
        index: _tab,
        children: [
          HomePage(state: _state),
          PeopleTab(state: _state),
          SimilarTab(state: _state),
          OcrTab(state: _state),
          LabTab(state: _state),
          SettingsTab(key: _settingsKey, state: _state),
        ],
      ),
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        ListenableBuilder(listenable: _state, builder: (context, child) {
          final active = _state.jobs.values.where((job) => job.running && !job.cancelled);
          if (active.isEmpty || _tab == 5) return const SizedBox.shrink();
          final job = active.first;
          return Material(color: _surface, child: Column(children: [
            LinearProgressIndicator(minHeight: 3, value: job.total == 0 ? null : (job.done / job.total).clamp(0.0, 1.0)),
            Row(children: [
              const SizedBox(width: 16),
              Expanded(child: InkWell(onTap: _openTasks, child: Text(
                '${job.name} · ${job.paused ? "已暂停" : job.total == 0 ? "处理中" : "${job.done}/${job.total}"}${active.length > 1 ? "  +${active.length - 1}" : ""}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _textPri, fontSize: 13, fontWeight: FontWeight.w600)))),
              if (job.key != 'backup' || job.total > 0 && (job.paused || job.done < job.total))
                IconButton(tooltip: job.paused ? '继续任务' : '暂停任务', onPressed: job.changing ? null : () => _state.jobTogglePause(job.key),
                  icon: Icon(job.paused ? Icons.play_arrow_rounded : Icons.pause_rounded, color: _accent)),
              IconButton(tooltip: '查看任务', onPressed: _openTasks, icon: const Icon(Icons.chevron_right_rounded)),
            ]),
          ]));
        }),
        NavigationBarTheme(
        data: NavigationBarThemeData(
          backgroundColor: _surface,
          indicatorColor: _accent.withValues(alpha: 0.18),
          labelTextStyle: WidgetStateProperty.resolveWith(
            (s) => TextStyle(
              fontSize: 11,
              color: s.contains(WidgetState.selected) ? _accent : _textSec,
              fontWeight: s.contains(WidgetState.selected)
                  ? FontWeight.w600
                  : FontWeight.w500,
            ),
          ),
          iconTheme: WidgetStateProperty.resolveWith(
            (s) => IconThemeData(
              size: 22,
              color: s.contains(WidgetState.selected) ? _accent : _textSec,
            ),
          ),
        ),
        child: NavigationBar(
          height: 68,
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.photo_library_outlined),
              selectedIcon: Icon(Icons.photo_library),
              label: '照片',
            ),
            NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(Icons.people),
              label: '人物',
            ),
            NavigationDestination(
              icon: Icon(Icons.auto_awesome_motion_outlined),
              selectedIcon: Icon(Icons.auto_awesome_motion),
              label: '相似',
            ),
            NavigationDestination(
              icon: Icon(Icons.text_fields_outlined),
              selectedIcon: Icon(Icons.text_fields),
              label: '文字',
            ),
            NavigationDestination(
              icon: Icon(Icons.motion_photos_on_outlined),
              selectedIcon: Icon(Icons.motion_photos_on_rounded),
              label: '实况',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings),
              label: '设置',
            ),
          ],
        ),
      )]),
    );
  }
}

class _PageHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget? trailing;

  const _PageHeader({required this.title, required this.subtitle, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: _textPri,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(subtitle, style: TextStyle(color: _textSec, fontSize: 13, height: 1.4)),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  final int done;
  final int total;
  final String label;

  const _Progress({required this.done, required this.total, required this.label});

  @override
  Widget build(BuildContext context) {
    final p = total == 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(label, style: TextStyle(color: _textSec, fontSize: 12)),
              const Spacer(),
              Text('$done/$total',
                  style: TextStyle(color: _textSec, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: p,
              minHeight: 5,
              backgroundColor: _surfaceHi,
              valueColor: AlwaysStoppedAnimation(_accent),
            ),
          ),
        ],
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _PrimaryButton({required this.icon, required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: FilledButton.icon(
        onPressed: onTap,
        style: FilledButton.styleFrom(
          backgroundColor: onTap == null ? _surfaceHi : _accent,
          foregroundColor: onTap == null ? _textSec : cOnAccent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(horizontal: 14),
        ),
        icon: Icon(icon, size: 17),
        label: Text(label,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _MiniThumb extends StatelessWidget {
  final MediaApi api;
  final MediaItem item;
  final double size;

  const _MiniThumb({required this.api, required this.item, this.size = 64});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: FutureBuilder<Uint8List?>(
        future: api.thumb(item, 180),
        builder: (context, snap) {
          final b = snap.data;
          return Container(
            color: _surfaceHi,
            child: b == null
                ? const SizedBox.shrink()
                : Image.memory(b, fit: BoxFit.cover, gaplessPlayback: true),
          );
        },
      ),
    );
  }
}

class _JobControls extends StatelessWidget {
  final MobileState state;
  final String jobKey;
  const _JobControls({required this.state, required this.jobKey});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(listenable: state, builder: (context, child) => _controls());
  }

  Widget _controls() {
    final j = state.jobs[jobKey];
    if (j == null || !j.running) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              j.cancelled ? '正在停止…' : j.paused ? '已暂停 · 当前批次结束后停下' : '切换页面不影响进度',
              style: TextStyle(color: _textSec, fontSize: 11),
            ),
          ),
          TextButton(
            onPressed: j.cancelled ? null : () => state.jobTogglePause(jobKey),
            child: Text(j.paused ? '继续' : '暂停',
                style: const TextStyle(fontSize: 12)),
          ),
          TextButton(
            onPressed: j.cancelled ? null : () => state.jobCancel(jobKey),
            child: const Text('停止', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── 相似 ─────────────────────────────

/// 验收/演示用：--dart-define=AUTORUN=people|similar|ocr|lab
/// 进到对应页面就自动跑一次，方便无 GUI 环境下截图取证（默认空，不影响正常使用）
/// 发布版恒为空：这套开关只存在于 Debug/Profile 构建，正式包里没有任何入口能触发。
const String _kAutoRunRaw = String.fromEnvironment('AUTORUN');

/// 验收用：--dart-define=AUTO_OPEN=viewer 首屏加载完自动打开第一张的查看器
const String _kAutoOpenRaw = String.fromEnvironment('AUTO_OPEN');

final String kAutoRun = kReleaseMode ? '' : _kAutoRunRaw;
final String kAutoOpen = kReleaseMode ? '' : _kAutoOpenRaw;

void autoRunIf(String name, void Function() go) {
  // 用前缀匹配：lab 和 lab_split 都会触发实况页的扫描
  if (name.isEmpty || !kAutoRun.startsWith(name)) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    Future.delayed(const Duration(milliseconds: 1200), go);
  });
}

class SimilarTab extends StatefulWidget {
  final MobileState state;
  const SimilarTab({super.key, required this.state});

  @override
  State<SimilarTab> createState() => _SimilarTabState();
}

class _SimilarTabState extends State<SimilarTab> {
  @override
  void initState() {
    super.initState();
    autoRunIf('similar', () { if (mounted) _run(); });
  }

  bool _running = false;
  int _done = 0;
  int _total = 0;
  List<List<MediaItem>> _exact = const [];
  List<List<MediaItem>> _similar = const []; // 相似 / 连拍
  String? _note;

  Future<void> _run() async {
    final state = widget.state;
    if (!state.booted) await state.boot();
    if (!mounted || _running) return;
    var images = state.images;
    if (images.isEmpty) {
      await state.load();
      if (!mounted || _running) return;
      images = state.images;
    }
    if (images.isEmpty) {
      setState(() => _note = '相册里还没读到照片，先到「照片」页允许访问相册');
      return;
    }
    setState(() {
      _running = true;
      _done = 0;
      _total = images.length;
      _exact = const [];
      _similar = const [];
      _note = null;
    });
    state.jobStart('similar', '分析相似照片', images.length);
    final hashes = <String, int>{};
    final byKey = <String, MediaItem>{};
    var cursor = 0;
    Future<void> worker() async {
      while (true) {
        await state.waitIfPaused('similar');
        if (state.isCancelled('similar') || !identical(images, state.images)) return;
        final i = cursor++;
        if (i >= images.length) return;
        final it = images[i];
        final h = state.hashes[it.key] ?? await dHash(state.api, it);
        if (h != null) {
          hashes[it.key] = h;
          byKey[it.key] = it;
        }
        _done++;
        state.jobProgress('similar', _done);
        if (mounted && _done % 5 == 0) setState(() {});
      }
    }

    await Future.wait([for (var k = 0; k < 4; k++) worker()]);
    if (identical(images, state.images)) state.hashes.addAll(hashes);
    await state.waitIfPaused('similar');
    final raw = state.isCancelled('similar') || !identical(images, state.images)
        ? const <List<String>>[]
        : await compute(clusterHashes, hashes);
    await state.waitIfPaused('similar');
    if (!identical(images, state.images)) {
      state.jobEnd('similar', '图库已更新，请重新分析');
      if (mounted) setState(() { _running = false; _note = '图库已更新，请重新分析'; });
      return;
    }
    if (state.isCancelled('similar')) {
      state.jobEnd('similar');
      if (mounted) setState(() { _running = false; _note = '已停止'; });
      return;
    }
    final exact = <List<MediaItem>>[];
    final similar = <List<MediaItem>>[];
    for (final g in raw) {
      final buckets = <int, List<String>>{};
      for (final k in g) {
        (buckets[hashes[k]!] ??= []).add(k);
      }
      final rest = <MediaItem>[];
      for (final list in buckets.values) {
        final items = list
            .map((k) => byKey[k]!)
            .toList()
          ..sort((a, b) => b.dateMs.compareTo(a.dateMs));
        if (items.length >= 2) {
          exact.add(items);
        } else {
          rest.addAll(items);
        }
      }
      if (rest.length >= 2) {
        rest.sort((a, b) => b.dateMs.compareTo(a.dateMs));
        similar.add(rest);
      }
    }
    exact.sort((a, b) => b.length.compareTo(a.length));
    similar.sort((a, b) => b.length.compareTo(a.length));
    state.jobEnd('similar', '${exact.length + similar.length} 组');
    if (!mounted) return;
    setState(() {
      _exact = exact;
      _similar = similar;
      _running = false;
      final total = exact.fold<int>(0, (s, g) => s + g.length) +
          similar.fold<int>(0, (s, g) => s + g.length);
      _note = (exact.isEmpty && similar.isEmpty)
          ? '没有找到明显重复的照片'
          : '指纹相同 ${exact.length} 组（${exact.fold<int>(0, (s, g) => s + g.length)} 张）'
              ' · 相似或连拍 ${similar.length} 组（${similar.fold<int>(0, (s, g) => s + g.length)} 张）'
              ' · 共占 $total 张';
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final empty = _exact.isEmpty && _similar.isEmpty;
    final rows = <Widget>[];
    void section(String title, String sub, List<List<MediaItem>> groups, Color c) {
      if (groups.isEmpty) return;
      rows.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Row(
          children: [
            Container(
              width: 3,
              height: 12,
              decoration: BoxDecoration(
                  color: c, borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(width: 7),
            Text(title,
                style: TextStyle(
                    color: _textPri,
                    fontSize: 13,
                    fontWeight: FontWeight.w700)),
            const SizedBox(width: 6),
            Text(sub, style: TextStyle(color: _textSec, fontSize: 11)),
          ],
        ),
      ));
      for (final g in groups) {
        rows.add(InkWell(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  PhotoViewerPage(items: g, index: 0, api: state.api),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 7, 16, 7),
            child: Row(
              children: [
                for (final it in g.take(3))
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child:
                          _MiniThumb(api: state.api, item: it, size: 74),
                    ),
                  ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          groups == _exact
                              ? '${g.length} 张指纹相同'
                              : '${g.length} 张相似',
                          style: TextStyle(
                              color: _textPri,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Text(_fmtDate(g.first.date),
                          style: TextStyle(
                              color: _textSec, fontSize: 11.5)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 18, color: _textSec),
              ],
            ),
          ),
        ));
      }
    }

    section('指纹相同', '文件可能不同，请对照原图', _exact, const Color(0xFFFF9F6B));
    section('相似或连拍', '构图接近，可能是同一次快门', _similar, _accent);

    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _PageHeader(
              title: '相似照片',
              subtitle: '按画面指纹找重复：缩放、裁切、轻微调色都能认出来',
              trailing: _PrimaryButton(
                icon: _running ? Icons.hourglass_top : Icons.play_arrow_rounded,
                label: _running ? '分析中' : (empty ? '开始分析' : '重新分析'),
                onTap: _running ? null : _run,
              ),
            ),
            if (_running) _Progress(done: _done, total: _total, label: '正在分析'),
            _JobControls(state: state, jobKey: 'similar'),
            if (_note != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(_note!,
                    style: TextStyle(color: _textSec, fontSize: 12)),
              ),
            Expanded(
              child: empty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 34),
                        child: Text(
                          _running
                              ? '正在读 ${state.images.length} 张照片的画面指纹…'
                              : '点右上角「开始分析」，它会先算每张照片的画面指纹，再把长得像的归成一组。'
                                  '\n\n画面指纹相同不代表文件完全相同。请对照清晰度、实况和原图信息。'
                                  '\n\n只在手机本地算，不上传。',
                          style: TextStyle(
                              color: _textSec, fontSize: 13, height: 1.7),
                        ),
                      ),
                    )
                  : ListView(children: rows),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── 文字 ─────────────────────────────

class OcrTab extends StatefulWidget {
  final MobileState state;
  const OcrTab({super.key, required this.state});

  @override
  State<OcrTab> createState() => _OcrTabState();
}

class _OcrTabState extends State<OcrTab> {
  final _results = <String, String>{}; // key -> 识别出的完整文字
  final _items = <String, MediaItem>{}; // key -> 媒体项
  bool _running = false;
  int _done = 0;
  int _total = 0;
  String _query = '';
  String? _note;

  /// 识别结果落盘用的键；结构变了就换版本号，旧数据自动作废
  static const _kvKey = 'ocr.index.v1';

  /// 验收用：--dart-define=START_QUERY=关键词 打开就把搜索框填上（发布版忽略）
  static final String _seedQuery =
      kReleaseMode ? '' : const String.fromEnvironment('START_QUERY');

  @override
  void initState() {
    super.initState();
    _query = _seedQuery;
    _restore();
    autoRunIf('ocr', () { if (mounted) _run(); });
  }

  /// 读回上次的识别结果。
  /// 以前结果只活在内存里，搜索只覆盖「这次点过识别」的那几张，
  /// 于是搜出来的候选集永远只有几个；现在认过的照片全部参与搜索。
  Future<void> _restore() async {
    final state = widget.state;
    try {
      if (!state.booted) await state.boot();
      final raw = await state.api.kvGet(_kvKey);
      if (raw.isEmpty || !mounted) return;
      final m = jsonDecode(raw);
      if (m is! Map) return;
      final byKey = {for (final it in state.items) it.key: it};
      final loaded = <String, String>{};
      final loadedItems = <String, MediaItem>{};
      m.forEach((k, v) {
        final it = byKey['$k'];
        if (it == null) return;
        final t = '$v'.trim();
        if (t.isEmpty) return;
        loaded['$k'] = t;
        loadedItems['$k'] = it;
      });
      if (!mounted || loaded.isEmpty) return;
      setState(() {
        _results.addAll(loaded);
        _items.addAll(loadedItems);
      });
    } catch (_) {
      // 索引读坏了就当没存过，重新识别会整体覆盖
    }
  }

  Future<void> _persist() async {
    try {
      await widget.state.api.kvSet(_kvKey, jsonEncode(_results));
    } catch (_) {}
  }

  Future<void> _run() async {
    final state = widget.state;
    if (!state.booted) await state.boot();
    var images = state.images;
    if (images.isEmpty) {
      await state.load();
      images = state.images;
    }
    if (images.isEmpty) {
      setState(() => _note = '相册里还没读到照片，先到「照片」页允许访问相册');
      return;
    }
    // 只补没认过的那部分，认过的直接跳过（断点续跑）
    final todo = images.where((it) => !_results.containsKey(it.key)).toList();
    if (todo.isEmpty) {
      setState(() => _note = '${images.length} 张已经全部认过了，直接搜就行');
      return;
    }
    setState(() {
      _running = true;
      _done = 0;
      _total = todo.length;
      _note = null;
    });
    state.jobStart('ocr', '识别文字', todo.length);
    var failed = 0;
    String? firstError;
    for (final it in todo) {
      if (!_running) break;
      await state.waitIfPaused('ocr');
      if (state.isCancelled('ocr')) break;
      try {
        final r = await state.api.ocr(it);
        final text = (r?['text'] as String?)?.trim() ?? '';
        if (text.isNotEmpty) {
          _results[it.key] = text;
          _items[it.key] = it;
        }
      } catch (e) {
        failed++;
        firstError ??= '$e';
      }
      _done++;
      state.jobProgress('ocr', _done);
      // 每 8 张落一次盘：中途切走/杀进程也不至于白认
      if (_done % 8 == 0) await _persist();
      if (mounted && _done % 3 == 0) setState(() {});
    }
    await _persist();
    state.jobEnd('ocr', '认出 ${_results.length} 张');
    if (!mounted) return;
    final left = images.length - _results.length;
    setState(() {
      _running = false;
      _note = failed > 0
          ? '有 $failed 张没读成功（$firstError）'
          : left > 0
              ? '这一轮认了 ${_done} 张，还有 $left 张没识别的文字搜不到'
              : '全部 ${images.length} 张认完，认出了 ${_results.length} 张带文字的';
    });
  }

  /// 搜索词：空格/逗号/顿号分隔，多个词要同时命中（AND）
  List<String> get _terms => _query
      .toLowerCase()
      .split(RegExp(r'[\s,，、;；:：]+'))
      .where((e) => e.isNotEmpty)
      .toList();

  bool _matches(String text) {
    final t = text.toLowerCase();
    for (final w in _terms) {
      if (!t.contains(w)) return false;
    }
    return true;
  }

  /// 把展示窗口裁到命中词附近，否则卡片永远只显示开头两行，
  /// 命中在文中时看着像「没搜到」。
  ({int start, int end}) _window(String text) {
    final t = text.toLowerCase();
    var hit = -1;
    for (final w in _terms) {
      final p = t.indexOf(w);
      if (p >= 0 && (hit < 0 || p < hit)) hit = p;
    }
    if (hit < 0) hit = 0;
    final start = hit > 16 ? hit - 16 : 0;
    var end = start + 46;
    if (end > text.length) end = text.length;
    return (start: start, end: end);
  }

  Widget _snippet(String text) {
    final w = _window(text);
    final body = text.substring(w.start, w.end).replaceAll(RegExp(r'\s+'), ' ');
    final head = w.start > 0 ? '…' : '';
    final tail = w.end < text.length ? '…' : '';
    final style = TextStyle(color: _textPri, fontSize: 13, height: 1.45);
    if (_terms.isEmpty) {
      return Text('$head$body$tail',
          maxLines: 2, overflow: TextOverflow.ellipsis, style: style);
    }
    // 命中词逐个高亮（同一位置只标一次）
    final low = body.toLowerCase();
    final marks = <int, int>{};
    for (final term in _terms) {
      var from = 0;
      while (marks.length < 60) {
        final p = low.indexOf(term, from);
        if (p < 0) break;
        marks[p] = term.length;
        from = p + term.length;
      }
    }
    final starts = marks.keys.toList()..sort();
    final spans = <TextSpan>[];
    if (head.isNotEmpty) spans.add(TextSpan(text: head));
    var i = 0;
    for (final s in starts) {
      if (s < i) continue;
      if (s > i) spans.add(TextSpan(text: body.substring(i, s)));
      spans.add(TextSpan(
        text: body.substring(s, s + marks[s]!),
        style: TextStyle(color: _accent, fontWeight: FontWeight.w600),
      ));
      i = s + marks[s]!;
    }
    if (i < body.length) spans.add(TextSpan(text: body.substring(i)));
    if (tail.isNotEmpty) spans.add(TextSpan(text: tail));
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final all = _results.keys.toList()
      ..sort((a, b) {
        final da = _items[a]?.date ?? DateTime(0);
        final db = _items[b]?.date ?? DateTime(0);
        return db.compareTo(da);
      });
    final keys = _terms.isEmpty ? all : all.where((k) => _matches(_results[k]!)).toList();
    final pending = state.images.length - _results.length;
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _PageHeader(
              title: '图中文字',
              subtitle: '离线中文识别 · 已认 ${_results.length} / ${state.images.length} 张',
              trailing: _PrimaryButton(
                icon: _running ? Icons.stop_rounded : Icons.text_fields,
                label: _running ? '停止' : (pending > 0 ? '识别剩余' : '开始识别'),
                onTap: () {
                  if (_running) {
                    setState(() => _running = false);
                  } else {
                    _run();
                  }
                },
              ),
            ),
            if (_running) _Progress(done: _done, total: _total, label: '正在识别'),
            _JobControls(state: state, jobKey: 'ocr'),
            if (_note != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(_note!,
                    style: TextStyle(color: _textSec, fontSize: 12)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                onChanged: (v) => setState(() => _query = v.trim()),
                style: TextStyle(color: _textPri, fontSize: 13.5),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索图片里的文字，空格分隔多个词',
                  hintStyle: TextStyle(color: _textSec, fontSize: 13.5),
                  prefixIcon: Icon(Icons.search, size: 18, color: _textSec),
                  filled: true,
                  fillColor: _surface,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            if (_terms.isNotEmpty && keys.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Row(
                  children: [
                    Text('找到 ${keys.length} 张',
                        style: TextStyle(color: _accent, fontSize: 12)),
                    if (pending > 0) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('另有 $pending 张还没识别',
                            style: TextStyle(color: _textSec, fontSize: 12)),
                      ),
                      TextButton(
                        onPressed: _running ? null : _run,
                        child: const Text('补识别', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ],
                ),
              ),
            if (!_running && pending > 0 && _terms.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _run,
                    child: Text('还有 $pending 张没识别，认完才能搜到 · 点这里补上',
                        style: TextStyle(fontSize: 12, color: _accent)),
                  ),
                ),
              ),
            Expanded(
              child: keys.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 34),
                        child: Text(
                          _running
                              ? '正在识别第 $_done 张…'
                              : _terms.isNotEmpty
                                  ? '没有图片包含「${_query}」${pending > 0 ? '\n\n还有 $pending 张没识别，可能就藏在那儿' : ''}'
                                  : '点右上角「开始识别」，把相册里带文字的照片认出来，之后可以直接搜文字找图。\n\n识别在手机本地完成，结果会存下来，下次打开直接能搜。',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              color: _textSec, fontSize: 13, height: 1.7),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.only(bottom: 20),
                      itemCount: keys.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 1),
                      itemBuilder: (context, i) {
                        final k = keys[i];
                        final it = _items[k]!;
                        return InkWell(
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => PhotoViewerPage(
                                  items: [it], index: 0, api: state.api),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: _MiniThumb(
                                      api: state.api, item: it, size: 56),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      _snippet(_results[k]!),
                                      const SizedBox(height: 4),
                                      Text(_fmtDate(it.date),
                                          style: TextStyle(
                                              color: _textSec, fontSize: 11)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── 实况实验室 ─────────────────────────────

class LabTab extends StatefulWidget {
  final MobileState state;
  const LabTab({super.key, required this.state});

  @override
  State<LabTab> createState() => _LabTabState();
}

class _LabTabState extends State<LabTab> {
  @override
  void initState() {
    super.initState();
    autoRunIf('lab', () { if (mounted) _scan(); });
  }

  bool _scanning = false;
  bool _working = false;
  int _done = 0;
  int _total = 0;
  final _found = <MediaItem>[];
  final _log = <String>[];
  String? _note;

  MediaItem? _pickPhoto;
  MediaItem? _pickVideo;

  Future<void> _scan() async {
    if (_scanning || _working) return;
    setState(() => _scanning = true);
    final state = widget.state;
    if (!state.booted) await state.boot();
    var images = state.images;
    if (images.isEmpty) {
      await state.load();
      images = state.images;
    }
    if (!mounted) return;
    setState(() {
      _done = 0;
      _total = images.length;
      _found.clear();
      _note = null;
      _log.clear();
    });
    state.jobStart('motion', '扫描实况', images.length);
    for (final it in images) {
      await state.waitIfPaused('motion');
      if (state.isCancelled('motion')) break;
      // 先看头部的 XMP（真机实况都在这里），再退回看尾部 2MB 里有没有 MP4 头
      final head = await state.api.tail(it, n: 262144);
      var isMotion = hasMotionHead(head) || hasMotionTail(head);
      if (!isMotion && it.size > 262144) {
        final tail = await state.api.tail(it, n: 2097152);
        isMotion = hasMotionTail(tail);
      }
      // 视频段可能十几 MB，2MB 尾部够不着，大文件补一次全量扫
      if (!isMotion && it.size > 2097152) {
        final all = await state.api.readBytes(it);
        isMotion = all != null && findVideoStart(all) != null;
      }
      if (isMotion) _found.add(it);
      _done++;
      state.jobProgress('motion', _done);
      if (mounted && _done % 12 == 0) setState(() {});
    }
    state.jobEnd('motion', '找到 ${_found.length} 张实况');
    if (!mounted) return;
    setState(() {
      _scanning = false;
      if (state.isCancelled('motion')) {
        _found.clear();
        _note = '扫描已停止，原有实况索引未改变';
      } else if (_found.isEmpty) {
        state.setMotionProbed(const []);
        _note = '这 ${images.length} 张照片里没找到带视频的实况文件';
      } else {
        _found.sort((a, b) => b.dateMs.compareTo(a.dateMs));
        _note = '找到 ${_found.length} 张实况照片（看文件里有没有藏视频段，不依赖系统标记）';
        widget.state.setMotionProbed(_found.map((e) => e.key));
      }
    });
    // 验收用：扫完顺手拆第一张，方便在「文件」App 里核对字节数
    if (kAutoRun.startsWith('lab_split')) {
      for (final it in _found) {
        await _splitOne(it);
      }
    }
  }

  Future<void> _splitOne(MediaItem it) async {
    final api = widget.state.api;
    final bytes = await api.readBytes(it);
    final split = bytes == null ? null : splitMotion(bytes);
    if (split == null) {
      if (mounted) setState(() => _log.insert(0, '${it.name} · 没读到视频段'));
      return;
    }
    final base = baseNameWithoutExt(it.name.isEmpty ? 'motion_${it.id}' : it.name);
    final j = await api.saveBytes('$base.jpg', 'image/jpeg',
        Uint8List.fromList(split.jpeg), folder: '相册小帮手/实况');
    final v = await api.saveBytes('$base.mp4', 'video/mp4',
        Uint8List.fromList(split.video), folder: '相册小帮手/实况');
    if (!mounted) return;
    setState(() {
      _log.insert(
          0,
          j != null && v != null
              ? '${it.name} · 已拆开（照片 ${(split.jpeg.length / 1024).round()} KB + 视频 ${(split.video.length / 1024).round()} KB）'
              : '${it.name} · 写入失败');
      if (_log.length > 40) _log.removeLast();
    });
  }

  Future<void> _splitAll() async {
    if (_found.isEmpty) return;
    setState(() {
      _working = true;
      _done = 0;
      _total = _found.length;
      _log.clear();
    });
    final state = widget.state;
    state.jobStart('split', '拆开实况', _total);
    for (final it in List<MediaItem>.from(_found)) {
      await state.waitIfPaused('split');
      if (state.isCancelled('split')) break;
      await _splitOne(it);
      _done++;
      state.jobProgress('split', _done);
      if (mounted) setState(() {});
    }
    state.jobEnd('split');
    if (!mounted) return;
    setState(() {
      _working = false;
      _log.insert(0, state.isCancelled('split') ? '已停止 · 已处理 $_done 张' : '已处理 $_done 张 · 请核对下方写入结果');
    });
  }

  Future<void> _compose() async {
    final photo = _pickPhoto;
    final video = _pickVideo;
    if (photo == null || video == null) return;
    final api = widget.state.api;
    setState(() {
      _working = true;
      _done = 0;
      _total = 2;
    });
    final pb = await api.readBytes(photo);
    setState(() => _done = 1);
    final vb = await api.readBytes(video);
    setState(() => _done = 2);
    if (pb == null || vb == null) {
      setState(() {
        _working = false;
        _log.insert(0, '读取原文件失败');
      });
      return;
    }
    final out = composeMotion(pb, vb);
    final base = baseNameWithoutExt(
        photo.name.isEmpty ? 'motion_${photo.id}' : photo.name);
    final saved = await api.saveBytes(
      '${base}_动态照片.jpg',
      'image/jpeg',
      out,
      folder: '相册小帮手/实况',
    );
    if (!mounted) return;
    setState(() {
      _working = false;
      _log.insert(
          0,
          saved == null
              ? '合成失败，写不进下载目录'
              : '合成完成：${base}_动态照片.jpg（${(out.length / 1048576).toStringAsFixed(1)} MB），iPhone 用安卓互转工具或相册类 App 能直接识别');
      if (_log.length > 40) _log.removeLast();
    });
  }

  Future<void> _pick({required bool video}) async {
    final state = widget.state;
    final list = video ? state.videos : state.images;
    final picked = await showModalBottomSheet<MediaItem>(
      context: context,
      backgroundColor: _surface,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
              child: Row(
                children: [
                  Text(video ? '选一段视频' : '选一张照片',
                      style: TextStyle(
                          color: _textPri,
                          fontSize: 16,
                          fontWeight: FontWeight.w700)),
                  const Spacer(),
                  Text('${list.length} 个',
                      style: TextStyle(color: _textSec, fontSize: 12)),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                gridDelegate:
                    const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                ),
                itemCount: list.length,
                itemBuilder: (c, i) {
                  final it = list[i];
                  return GestureDetector(
                    onTap: () => Navigator.of(ctx).pop(it),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _MiniThumb(api: state.api, item: it, size: 148),
                          if (it.isVideo)
                            const Align(
                              alignment: Alignment.bottomRight,
                              child: Padding(
                                padding: EdgeInsets.all(4),
                                child: Icon(Icons.videocam,
                                    size: 15, color: Colors.white),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (video) {
        _pickVideo = picked;
      } else {
        _pickPhoto = picked;
      }
    });
  }

  Widget _pickTile(String title, MediaItem? item, bool video) {
    return Expanded(
      child: GestureDetector(
        onTap: _working ? null : () => _pick(video: video),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: _surface,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: _textPri.withValues(alpha: 0.07)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(video ? Icons.movie_outlined : Icons.image_outlined,
                      size: 15, color: _accent),
                  const SizedBox(width: 5),
                  Text(title,
                      style: TextStyle(
                          color: _textSec, fontSize: 11.5)),
                ],
              ),
              const SizedBox(height: 8),
              if (item == null)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Center(
                    child: Icon(Icons.add, size: 22, color: _textSec),
                  ),
                )
              else
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: _MiniThumb(
                          api: widget.state.api, item: item, size: 46),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        item.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: _textPri, fontSize: 11.5),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _PageHeader(
              title: '实况实验室',
              subtitle: '拆开动态照片、把照片+视频合回动态照片',
              trailing: _PrimaryButton(
                icon: _scanning
                    ? Icons.hourglass_top
                    : (_found.isEmpty
                        ? Icons.search
                        : Icons.call_split_rounded),
                label: _scanning
                    ? '扫描中'
                    : (_found.isEmpty ? '扫描实况' : '拆开全部'),
                onTap: _scanning || _working
                    ? null
                    : (_found.isEmpty ? _scan : _splitAll),
              ),
            ),
            if (_scanning || _working)
              _JobControls(state: state, jobKey: _scanning ? 'motion' : 'split'),
            if (_scanning || _working)
              _Progress(
                  done: _done,
                  total: _total,
                  label: _scanning ? '正在读文件尾部' : '正在处理'),
            if (_note != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Text(_note!,
                    style: TextStyle(color: _textSec, fontSize: 12)),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  if (_found.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _surface,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('本机实况照片：${_found.length} 张',
                              style: TextStyle(
                                  color: _textPri,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 6),
                          Text(
                            '安卓的动态照片就是一张 JPEG，末尾藏了一段 MP4。拆开是纯字节操作，'
                            '视频段一个字节都不改，拆出来的画面和原视频都完好。',
                            style: TextStyle(
                                color: _textSec, fontSize: 12, height: 1.55),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    ...(_found.take(60).map((it) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(7),
                                child: _MiniThumb(
                                    api: state.api, item: it, size: 48),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(it.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            color: _textPri, fontSize: 12.5)),
                                    Text(
                                        '${_fmtDate(it.date)} · ${sizeText(it.size)}',
                                        style: TextStyle(
                                            color: _textSec, fontSize: 11)),
                                  ],
                                ),
                              ),
                              TextButton(
                                onPressed: _working
                                    ? null
                                    : () async {
                                        setState(() => _working = true);
                                        await _splitOne(it);
                                        if (mounted) {
                                          setState(() => _working = false);
                                        }
                                      },
                                child: const Text('拆开',
                                    style: TextStyle(fontSize: 12.5)),
                              ),
                            ],
                          ),
                        ))),
                    const SizedBox(height: 8),
                  ],
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _surface,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('合成动态照片',
                            style: TextStyle(
                                color: _textPri,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600)),
                        const SizedBox(height: 4),
                        Text(
                          '从相册里挑一张照片和一段视频，合成一张安卓动态照片，'
                          '存到「${outPlace('实况')}」。发给 iPhone 也一样能认出画面和那段小视频。',
                          style: TextStyle(
                              color: _textSec, fontSize: 12, height: 1.55),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            _pickTile('照片', _pickPhoto, false),
                            const SizedBox(width: 8),
                            _pickTile('视频', _pickVideo, true),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: (_pickPhoto == null ||
                                    _pickVideo == null ||
                                    _working)
                                ? null
                                : _compose,
                            style: FilledButton.styleFrom(
                              backgroundColor: _accent,
                              foregroundColor: cOnAccent,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10)),
                            ),
                            child: const Text('合成',
                                style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_log.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text('记录',
                        style: TextStyle(
                            color: _textPri,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    ..._log.map((l) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(l,
                              style: TextStyle(
                                  color: _textSec, fontSize: 11.5)),
                        )),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── 设置 ─────────────────────────────

class SettingsTab extends StatefulWidget {
  final MobileState state;
  const SettingsTab({super.key, required this.state});

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  bool _busy = false;
  bool _backupConfirming = false;
  bool _backupWriting = false;
  bool _backupCancelling = false;
  int _backupBytes = 0;
  String? _backupMessage;
  String? _backupUri;
  String? _backupFailureCode;
  int _done = 0;
  int _total = 0;
  String _label = '';
  String? _note;

  // 占用分析
  static const _usageDims = ['类型', '年份', '月份', '设备', '地点'];
  int _usageDim = 0;
  Map<String, int>? _usage;
  bool _usageBusy = false;
  int _usageDone = 0;
  final Map<String, Map<String, dynamic>?> _exifCache = {};
  Map<String, int>? _cache;
  String? _notify;

  @override
  void initState() {
    super.initState();
    autoRunIf('backup', () { if (mounted) _backup(); });
    if (Platform.isIOS) {
      widget.state.api.notifyStatus().then((s) {
        if (mounted) setState(() => _notify = s);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _usage == null) _loadUsage(0);
      _refreshCache();
    });
  }

  String _stamp() {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}${two(n.month)}${two(n.day)}_${two(n.hour)}${two(n.minute)}';
  }

  double _lastRatio = 0.28; // 上次实测的 输出/输入 体积比，用来预估

  /// 体积格式化：≥1GB 用 GB，否则 MB / KB
  String _size(int bytes) {
    if (bytes >= 1073741824) {
      final g = bytes / 1073741824;
      return '${g.toStringAsFixed(g >= 10 ? 1 : 2)} GB';
    }
    if (bytes >= 1048576) return '${(bytes / 1048576).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  String _mb(int bytes) => _size(bytes);

  // ── 设置页：一级分类锚点
  final List<GlobalKey> _secKeys = List.generate(6, (_) => GlobalKey());
  void _jumpTo(int i) {
    final c = _secKeys[i].currentContext;
    if (c == null) return;
    Scrollable.ensureVisible(c,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 280),
        alignment: 0.0);
  }

  /// 生成缩略图缓存：把每张照片按 300px 过一遍，落盘到 files/thumbs
  Future<void> _warmThumbs() async {
    final state = widget.state;
    final list = state.images;
    if (list.isEmpty) return;
    final ok = await _confirm('生成缩略图缓存',
        '把 ${list.length} 张照片各生成一张 300px 缩略图存到本机，'
            '之后列表滑动不用每次重新解码。可以随时暂停。');
    if (!ok) return;
    state.jobStart('thumbs', '生成缩略图缓存', list.length);
    for (final it in list) {
      await state.waitIfPaused('thumbs');
      if (state.isCancelled('thumbs')) break;
      await state.api.thumb(it, 300);
      final j = state.jobs['thumbs'];
      if (j != null) state.jobProgress('thumbs', j.done + 1);
    }
    state.jobEnd('thumbs', '已生成 ${state.jobs['thumbs']?.done ?? 0} 张');
    await _refreshCache();
  }

  Future<void> _loadUsage(int dim) async {
    final state = widget.state;
    final images = state.images;
    final all = state.items;
    setState(() {
      _usageDim = dim;
      _usage = null;
      _usageBusy = dim >= 3;
      _usageDone = 0;
    });
    Map<String, int> out = {};
    if (dim == 0) {
      for (final it in all) {
        final k = it.isVideo
            ? '视频'
            : it.isMotion
                ? '实况照片'
                : '普通照片';
        out[k] = (out[k] ?? 0) + it.size;
      }
    } else if (dim == 1) {
      for (final it in images) {
        final k = '${it.date.year} 年';
        out[k] = (out[k] ?? 0) + it.size;
      }
    } else if (dim == 2) {
      final now = DateTime.now();
      final keys = <String>[
        for (var i = 0; i < 8; i++)
          () {
            final d = DateTime(now.year, now.month - i, 1);
            return '${d.year} 年 ${d.month} 月';
          }()
      ];
      for (final it in images) {
        final d = it.date;
        final k = '${d.year} 年 ${d.month} 月';
        if (keys.contains(k)) out[k] = (out[k] ?? 0) + it.size;
      }
      out = {
        for (final k in keys)
          if (out.containsKey(k)) k: out[k]!
      };
    } else if (dim == 3) {
      for (var i = 0; i < images.length; i++) {
        final it = images[i];
        if (it.isVideo) continue;
        final ex = _exifCache.containsKey(it.key)
            ? _exifCache[it.key]
            : (_exifCache[it.key] = await state.api.exif(it));
        final model = (ex?['model'] as String?)?.trim() ?? '';
        final make = (ex?['make'] as String?)?.trim() ?? '';
        final k = model.isEmpty
            ? (make.isEmpty ? '未知设备' : make)
            : (make.isEmpty || model.startsWith(make) ? model : '$make $model');
        out[k] = (out[k] ?? 0) + it.size;
        _usageDone = i + 1;
        if (i % 4 == 0 && mounted) setState(() {});
      }
    } else {
      var withGps = 0;
      var noGps = 0;
      for (var i = 0; i < images.length; i++) {
        final it = images[i];
        if (it.isVideo) continue;
        final ex = _exifCache.containsKey(it.key)
            ? _exifCache[it.key]
            : (_exifCache[it.key] = await state.api.exif(it));
        if (ex?['lat'] != null) {
          withGps += it.size;
        } else {
          noGps += it.size;
        }
        _usageDone = i + 1;
        if (i % 4 == 0 && mounted) setState(() {});
      }
      out = {'有 GPS 定位': withGps, '没有定位信息': noGps};
    }
    final sorted = out.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (!mounted) return;
    setState(() {
      _usage = {for (final e in sorted) e.key: e.value};
      _usageBusy = false;
    });
  }

  Widget _themeCard() {
    const opts = [('深海', 2), ('白天', 1), ('跟随系统', 0)];
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Center(child: FishCurrent(width: 190)),
          Text('外观',
              style: TextStyle(
                  color: _textPri,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final o in opts)
                Expanded(
                  child: GestureDetector(
                    onTap: () => setMobileTheme(o.$2),
                    child: Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: themeMode == o.$2
                            ? _accent.withValues(alpha: 0.20)
                            : _surfaceHi,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: themeMode == o.$2
                                ? _accent
                                : Colors.transparent),
                      ),
                      child: Text(o.$1,
                          style: TextStyle(
                              color: themeMode == o.$2 ? _accent : _textPri,
                              fontSize: 12.5)),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _refreshCache() async {
    final c = await widget.state.api.cacheInfo();
    if (!mounted) return;
    setState(() => _cache = c);
  }

  /// 类型/年份/月份不依赖 EXIF，直接在 build 里算，翻开设置页就有数
  Map<String, int> _computeSync(int dim) {
    final all = widget.state.items;
    final out = <String, int>{};
    if (dim == 0) {
      for (final it in all) {
        final k = it.isVideo
            ? '视频'
            : it.isMotion
                ? '实况照片'
                : '普通照片';
        out[k] = (out[k] ?? 0) + it.size;
      }
    } else if (dim == 1) {
      for (final it in all) {
        final k = '${it.date.year} 年';
        out[k] = (out[k] ?? 0) + it.size;
      }
    } else {
      final now = DateTime.now();
      final keys = <String>[
        for (var i = 0; i < 8; i++)
          () {
            final d = DateTime(now.year, now.month - i, 1);
            return '${d.year} 年 ${d.month} 月';
          }()
      ];
      for (final it in all) {
        final d = it.date;
        final k = '${d.year} 年 ${d.month} 月';
        if (keys.contains(k)) out[k] = (out[k] ?? 0) + it.size;
      }
      return {
        for (final k in keys)
          if (out.containsKey(k)) k: out[k]!
      };
    }
    final sorted = out.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return {for (final e in sorted) e.key: e.value};
  }

  Widget _usageCard() {
    final items = widget.state.items;
    final total = items.fold<int>(0, (a, b) => a + b.size);
    final rows = _usageDim < 3
        ? _computeSync(_usageDim).entries.toList()
        : (_usage ?? const {}).entries.toList();
    final maxV = rows.isEmpty
        ? 0
        : rows.map((e) => e.value).reduce((a, b) => a > b ? a : b);
    final sumV = rows.fold<int>(0, (a, e) => a + e.value);
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('占用分析',
                  style: TextStyle(
                      color: _textPri,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600)),
              const Spacer(),
              Text('共 ${_mb(total)}',
                  style: TextStyle(color: _textSec, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < _usageDims.length; i++)
                GestureDetector(
                  onTap: () => _loadUsage(i),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                    decoration: BoxDecoration(
                      color: _usageDim == i
                          ? _accent.withValues(alpha: 0.22)
                          : _surfaceHi,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color:
                              _usageDim == i ? _accent : Colors.transparent),
                    ),
                    child: Text(_usageDims[i],
                        style: TextStyle(
                            color: _usageDim == i ? _accent : _textPri,
                            fontSize: 12)),
                  ),
                ),
            ],
          ),
          if (_usageBusy) ...[
            const SizedBox(height: 10),
            Text('正在读 EXIF… $_usageDone / ${widget.state.images.length}',
                style: TextStyle(color: _textSec, fontSize: 11.5)),
          ],
          if (rows.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final e in rows) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(e.key,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: _textPri, fontSize: 12)),
                        ),
                        Text(
                            '${_mb(e.value)}  ${(e.value * 100 / (sumV == 0 ? 1 : sumV)).toStringAsFixed(0)}%',
                            style: TextStyle(
                                color: _textSec, fontSize: 11)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: Stack(
                        children: [
                          Container(height: 5, color: _surfaceHi),
                          FractionallySizedBox(
                            widthFactor:
                                maxV == 0 ? 0 : (e.value / maxV).clamp(0.02, 1),
                            child: Container(height: 5, color: _accent),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> _exportDialog() async {
    final state = widget.state;
    final images = state.images;
    if (images.isEmpty) {
      setState(() => _note = '相册里还没读到照片，先到「照片」页允许访问相册');
      return;
    }
    final years = <int>{for (final it in images) it.date.year}.toList()
      ..sort((a, b) => b.compareTo(a));
    var scope = 0; // 0 全部 1 实况 2+ 年份
    var maxDim = 2048;
    var quality = 85;

    List<MediaItem> pick() {
      if (scope == 0) return images;
      if (scope == 1) return images.where((e) => e.isMotion).toList();
      final y = years[scope - 2];
      return images.where((e) => e.date.year == y).toList();
    }

    final go = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: _surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final list = pick();
          final inBytes = list.fold<int>(0, (a, b) => a + b.size);
          final est = inBytes * _lastRatio;
          return Padding(
            padding: EdgeInsets.fromLTRB(
                16, 16, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('导出压缩副本',
                    style: TextStyle(
                        color: _textPri,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('只写副本，原图一张都不动。',
                    style: TextStyle(color: _textSec, fontSize: 11.5)),
                const SizedBox(height: 14),
                _optRow('范围', [
                  ('全部照片', 0),
                  ('仅实况', 1),
                  for (var i = 0; i < years.length && i < 3; i++)
                    ('${years[i]} 年', i + 2),
                ], scope, (v) => setLocal(() => scope = v)),
                _optRow('长边', [
                  ('原尺寸', 20000),
                  ('2048', 2048),
                  ('1600', 1600),
                  ('1080', 1080),
                ], maxDim, (v) => setLocal(() => maxDim = v)),
                _optRow('质量', [
                  ('95 最高', 95),
                  ('85 推荐', 85),
                  ('75 省流量', 75),
                ], quality, (v) => setLocal(() => quality = v)),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _surfaceHi,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Text('${list.length} 张',
                          style: TextStyle(
                              color: _textPri,
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(width: 10),
                      Text(
                          '原 ${(inBytes / 1048576).toStringAsFixed(1)} MB'
                          ' → 约 ${(est / 1048576).toStringAsFixed(1)} MB',
                          style: TextStyle(
                              color: _textSec, fontSize: 12)),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text('按上一次实测的压缩率估算，截图多的话会偏小。',
                    style: TextStyle(color: _textSec, fontSize: 10.5)),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: list.isEmpty
                        ? null
                        : () => Navigator.pop(ctx, true),
                    child: Text(list.isEmpty ? '这个范围里没有照片' : '开始导出'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (go != true || !mounted) return;
    await _runExport(pick(), maxDim, quality);
  }

  Widget _optRow(String label, List<(String, int)> opts, int cur,
      ValueChanged<int> onPick) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(color: _textSec, fontSize: 11.5)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in opts)
                GestureDetector(
                  onTap: () => onPick(o.$2),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 11, vertical: 6),
                    decoration: BoxDecoration(
                      color: cur == o.$2
                          ? _accent.withValues(alpha: 0.22)
                          : _surfaceHi,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: cur == o.$2 ? _accent : Colors.transparent),
                    ),
                    child: Text(o.$1,
                        style: TextStyle(
                            color: cur == o.$2 ? _accent : _textPri,
                            fontSize: 12)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _runExport(
      List<MediaItem> list, int maxDim, int quality) async {
    final state = widget.state;
    if (list.isEmpty) return;
    setState(() {
      _busy = true;
      _label = '正在压缩导出';
      _done = 0;
      _total = list.length;
      _note = null;
    });
    state.jobStart('export', '导出压缩副本', list.length);
    final sw = Stopwatch()..start();
    var n = 0;
    var outBytes = 0;
    var inBytes = 0;
    String? err;
    for (final it in list) {
      await state.waitIfPaused('export');
      if (state.isCancelled('export')) break;
      try {
        final r = await state.api.compress(it,
            maxDim: maxDim,
            quality: quality,
            name: '${baseNameWithoutExt(it.name)}_small.jpg');
        if (r != null) {
          n++;
          outBytes += (r['bytes'] as num).toInt();
          inBytes += it.size;
        }
      } catch (e) {
        err ??= '$e';
      }
      _done++;
      state.jobProgress('export', _done);
      if (mounted) {
        final sec = sw.elapsedMilliseconds / 1000;
        final rate = sec > 0.5 ? _done / sec : 0.0;
        setState(() {
          _label = rate > 0
              ? '正在压缩导出 · ${rate.toStringAsFixed(1)} 张/秒 · '
                  '剩 ${((_total - _done) / rate).ceil()} 秒'
              : '正在压缩导出';
        });
      }
    }
    sw.stop();
    state.jobEnd('export', '导出 $n 张');
    if (inBytes > 0) _lastRatio = outBytes / inBytes;
    if (!mounted) return;
    final sec = sw.elapsedMilliseconds / 1000;
    setState(() {
      _busy = false;
      _note = err != null
          ? '导出了 $n/${list.length} 张，有失败（$err）'
          : '导出了 $n 张：${(inBytes / 1048576).toStringAsFixed(1)} MB → '
              '${(outBytes / 1048576).toStringAsFixed(1)} MB'
              '${inBytes > 0 ? '（省 ${(100 - outBytes * 100 / inBytes).round()}%）' : ''}'
              ' · 用时 ${sec.toStringAsFixed(1)} 秒';
    });
  }

  bool get _androidBackup => !Platform.isIOS;

  Future<void> _backup() async {
    final state = widget.state;
    if (_busy || _backupConfirming || state.loading || state.error != null) return;
    if (!state.perm.usable) {
      await state.ask();
      return;
    }
    final items = List<MediaItem>.of(state.items, growable: false);
    if (items.isEmpty) return;
    final android = _androidBackup;
    final place = outPlace('备份');
    final totalBytes = items.fold<int>(
        0, (sum, item) => sum + (item.size > 0 ? item.size : 0));
    final unknown = items.any((item) => item.size <= 0);
    final estimate = totalBytes == 0
        ? '相册未报告文件大小，请确认手机有足够空间。'
        : '需要约 ${_size(totalBytes)}${unknown ? ' 以上（部分文件大小未知）' : ' 的可用空间（另有少量 ZIP 开销）'}。';
    final count = '${items.length} 个文件（含照片和视频）';
    final privacy = android ? '\n\nZIP 未加密；系统可能隐藏照片的定位信息。' : '';
    _backupConfirming = true;
    final bool ok;
    try {
      ok = kAutoRun == 'backup' ||
          await _confirm(
            '备份到本地 ZIP',
            '${state.perm.partial ? '仅备份已授权的 $count，不是整部手机的相册。' : '备份当前可访问的 $count。'}\n\n'
                '$estimate ZIP 将存到「$place」，不会删除原件，也不会自动腾出空间。\n\n'
                '要腾空间，先把 ZIP 转存到电脑或其他存储，解压检查后再处理手机上的原件。$privacy',
            action: '开始备份',
          );
    } finally {
      _backupConfirming = false;
    }
    if (!ok || !mounted || _busy) return;
    setState(() {
      _busy = true;
      _backupWriting = true;
      _backupCancelling = false;
      _backupBytes = 0;
      _done = 0;
      _total = items.length;
      _note = null;
      _backupMessage = null;
      _backupUri = null;
      _backupFailureCode = null;
    });
    state.jobStart('backup', '本地照片备份', android ? items.length : 0);
    String? uri;
    String? failureCode;
    String note;
    try {
      final name = '${appName}备份_${_stamp()}_${DateTime.now().millisecondsSinceEpoch % 60000}.zip';
      var lastNotified = -1;
      final result = await state.api.backupZip(items, name,
          onProgress: android ? (done, bytes) {
        if (!mounted) return;
        setState(() {
          _done = done;
          _backupBytes = bytes;
        });
        if (done != lastNotified) {
          lastNotified = done;
          state.jobProgress('backup', done);
        }
      } : null);
      final path = result?['path'] as String?;
      final bytes = result?['bytes'] as int? ?? 0;
      final saved = result?['count'] as int? ?? 0;
      if (path == null || path.isEmpty || bytes <= 0 || saved == 0 ||
          (android && (saved != items.length || !path.startsWith('content://')))) {
        throw const BackupFailure('backup_write');
      }
      final actualName = result?['name'] as String? ?? name;
      if (android) uri = path;
      note = saved == items.length
          ? '已备份 $saved 个文件 · ${_size(bytes)}'
          : '备份不完整：已保存 $saved/${items.length} 个文件，请勿据此删除原件';
      note += '\n$place\n$actualName';
    } on BackupFailure catch (error) {
      failureCode = error.code;
      note = _backupError(error);
    } catch (_) {
      failureCode = 'backup_write';
      note = _backupError(const BackupFailure('backup_write'));
    }
    state.jobEnd('backup', note.split('\n').first);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _backupWriting = false;
      _backupCancelling = false;
      _backupMessage = note;
      _backupUri = uri;
      _backupFailureCode = failureCode;
    });
  }

  String _backupError(BackupFailure error) {
    final entry = error.entry == null ? '' : '「${error.entry}」';
    return switch (error.code) {
      'backup_cancelled' => '已取消备份，原件未改动。',
      'backup_space' => '备份失败：手机空间不足。请先移走其他文件腾出空间，再重试。',
      'backup_permission' => '备份失败：无法访问$entry。请在系统设置中检查相册权限，再刷新相册重试。',
      'backup_source' => '备份失败：读不到$entry。请确认文件仍在本机且能打开，再刷新相册重试。',
      'backup_changed' => '备份失败：$entry大小已变化。请刷新相册后重试。',
      'backup_unsupported' => '备份失败：保存到下载需要 Android 10 或更新版本。请用 USB 将原件复制到电脑。',
      'backup_busy' => '备份已在进行，请等当前任务结束。',
      _ => '备份失败：未确认 ZIP 已保存。请检查手机空间后重试，不要删除原件。',
    };
  }

  Future<void> _cancelBackup() async {
    setState(() => _backupCancelling = true);
    final accepted = await widget.state.api.cancelBackup();
    if (!mounted || !_backupWriting || accepted) return;
    setState(() => _backupCancelling = false);
  }

  Widget _backupTile() {
    final state = widget.state;
    final uri = _backupUri;
    final supported = !_androidBackup || state.perm.sdk == 0 || state.perm.sdk >= 29;
    final subtitle = switch (state) {
      _ when !supported => '需要 Android 10 或更新版本。较旧系统可用 USB 复制到电脑。',
      _ when state.loading => '正在读取相册…',
      _ when state.error != null => '相册读取失败，点此刷新',
      _ when !state.perm.usable => '先允许访问照片和视频',
      _ when state.items.isEmpty => '没有可备份的文件，点此刷新相册',
      _ when state.perm.partial => '仅备份已授权的 ${state.items.length} 个文件',
      _ => '整包保存到本机，不上传、不删除原件',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.archive_outlined, size: 19, color: _accent),
          title: Text('备份到本地 ZIP',
              style: TextStyle(color: _textPri, fontSize: 13.5)),
          subtitle: Text(subtitle,
              style: TextStyle(color: _textSec, fontSize: 11.5)),
          onTap: _busy || !supported || state.loading
              ? null
              : state.error != null || (state.perm.usable && state.items.isEmpty)
                  ? state.load
                  : _backup,
        ),
        if (_backupWriting) ...[
          Text(
              !_androidBackup ? '正在打包…' : _backupCancelling
                  ? '正在取消，请等待当前读写结束…'
                  : state.isPaused('backup') ? '备份已暂停 · $_done/$_total 个文件'
                  : _done == _total ? '正在完成 ZIP…'
                  : '已打包 $_done/$_total 个文件 · 已读取 ${_size(_backupBytes)}',
              style: TextStyle(color: _textSec, fontSize: 12),
          ),
          if (_androidBackup)
            Row(
              children: [
                Expanded(
                  child: LinearProgressIndicator(
                    value: _total == 0 ? 0 : _done / _total,
                    semanticsLabel: '已打包的文件',
                    semanticsValue: '${_total == 0 ? 0 : (_done * 100 / _total).round()}%',
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: _backupCancelling || state.jobs['backup']?.changing == true || (_done == _total && !state.isPaused('backup')) ? null : () => state.jobTogglePause('backup'),
                  child: Text(state.isPaused('backup') ? '继续备份' : '暂停备份'),
                ),
                TextButton(
                  onPressed: _backupCancelling || (_done == _total && !state.isPaused('backup')) ? null : _cancelBackup,
                  child: const Text('取消备份'),
                ),
              ],
            ),
        ],
        if (_backupMessage != null)
          Semantics(
            liveRegion: true,
            child: Text(_backupMessage!, style: TextStyle(color: _textSec, fontSize: 12)),
          ),
        if (_backupFailureCode == 'backup_permission')
          TextButton(
            onPressed: state.api.openSettings,
            child: const Text('打开系统设置'),
          ),
        if (const {'backup_permission', 'backup_source', 'backup_changed'}
            .contains(_backupFailureCode))
          TextButton(
            onPressed: state.loading ? null : state.load,
            child: const Text('刷新相册'),
          ),
        if (uri != null) ...[
          const SizedBox(height: 6),
          Text('ZIP 还在这部手机上。转存并解压检查后，再处理原件。',
              style: TextStyle(color: _textSec, fontSize: 12)),
          TextButton.icon(
            onPressed: () async {
              final shared = await state.api.shareBackup(uri);
              if (!shared && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text('打不开分享面板，请在「${outPlace('备份')}」中找到 ZIP。'),
                ));
              }
            },
            icon: const Icon(Icons.ios_share, size: 16),
            label: const Text('分享或转存 ZIP'),
          ),
        ],
      ],
    );
  }

  /// iOS 专属：通知授权状态一行，点一下跳系统设置。
  /// iOS 的通知权限弹窗只会弹一次，用户点了「不允许」之后代码再问也不弹了，
  /// 所以这里得给个入口让他能自己改回来。
  Widget _notifyRow() {
    final v = _notify;
    return InkWell(
      onTap: () async {
        await widget.state.api.openSettings();
        Future<void>.delayed(const Duration(milliseconds: 1200), () async {
          final s = await widget.state.api.notifyStatus();
          if (mounted) setState(() => _notify = s);
        });
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Text('通知', style: TextStyle(color: _textSec, fontSize: 12.5)),
            const Spacer(),
            Text(v ?? '读取中',
                style: TextStyle(
                    color: (v == '已允许') ? _textPri : _accent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600)),
            const SizedBox(width: 2),
            Icon(Icons.chevron_right, size: 14, color: _textSec),
          ],
        ),
      ),
    );
  }

  Widget _row(String k, String v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Text(k, style: TextStyle(color: _textSec, fontSize: 12.5)),
          const Spacer(),
          Text(v,
              style: TextStyle(
                  color: _textPri,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Future<bool> _confirm(String title, String body, {String action = '开始'}) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surface,
        title: Text(title,
            style: TextStyle(color: _textPri, fontSize: 16)),
        scrollable: true,
        content: Text(body,
            style: TextStyle(color: _textSec, fontSize: 13, height: 1.6)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(action)),
        ],
      ),
    );
    return r ?? false;
  }

  Widget _thumbCacheCard() {
    final c = _cache ?? const <String, int>{};
    final t = c['thumbs'] ?? 0;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('缩略图缓存',
                  style: TextStyle(
                      color: _textPri,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600)),
              const Spacer(),
              Text(_size(t),
                  style: TextStyle(
                      color: _accent, fontSize: 12.5, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '什么时候生成：只有你点「生成缩略图缓存」，或列表/人物页真正用到某张图时，'
            '才会按需生成 300px 小图，存在「files/thumbs」，以后不再重复解码。'
            '从没点过、也没滑过，就是 0。',
            style: TextStyle(color: _textSec, fontSize: 11, height: 1.55),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonal(
                  onPressed: _busy ? null : _warmThumbs,
                  child: const Text('生成缩略图缓存', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () async {
                    await widget.state.api.clearCacheKind('thumbs');
                    widget.state.api.clearCache();
                    await _refreshCache();
                    if (!mounted) return;
                    setState(() {});
                  },
                  child: const Text('清空缩略图', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _cacheRow(String label, String kind, int bytes, String hint) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(color: _textPri, fontSize: 12.5)),
                Text(hint,
                    style: TextStyle(color: _textSec, fontSize: 10.5)),
              ],
            ),
          ),
          Text(_size(bytes),
              style: TextStyle(color: _textSec, fontSize: 12)),
          const SizedBox(width: 6),
          TextButton(
            onPressed: bytes == 0
                ? null
                : () async {
                    await widget.state.api.clearCacheKind(kind);
                    await _refreshCache();
                    if (!mounted) return;
                    setState(() {});
                  },
            child: const Text('清空', style: TextStyle(fontSize: 11.5)),
          ),
        ],
      ),
    );
  }

  Widget _jobsCard() {
    final state = widget.state;
    const order = [
      ['face', '人脸识别与聚类'],
      ['similar', '相似照片分析'],
      ['ocr', '文字识别'],
      ['thumbs', '缩略图缓存'],
      ['motion', '扫描实况'],
      ['split', '拆开实况'],
      ['export', '导出压缩副本'],
      ['backup', '本地照片备份'],
    ];
    final rows = <Widget>[];
    for (final e in order) {
      final j = state.jobs[e[0]];
      final total = j?.total ?? 0;
      final done = j?.done ?? 0;
      final pct = total == 0 ? 0 : (done * 100 / total).round();
      rows.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e[1],
                      style: TextStyle(color: _textPri, fontSize: 12.5)),
                  Text(
                    j == null
                        ? '未运行'
                        : (!j.running
                            ? '${j.note.isEmpty ? "空闲" : j.note}'
                                '${total > 0 ? " · $done/$total" : ""}'
                            : '${j.cancelled ? "正在停止" : j.paused ? "已暂停" : "进行中"}${total > 0 ? " · $done/$total · $pct%" : ""}'),
                    style: TextStyle(
                        color: (j?.running ?? false) ? _accent : _textSec,
                        fontSize: 10.5),
                  ),
                ],
              ),
            ),
            if (j != null && j.running && !j.cancelled && (j.key != 'backup' || _androidBackup && !_backupCancelling && (j.paused || done < total))) ...[
              TextButton(
                onPressed: j.changing ? null : () => state.jobTogglePause(e[0]),
                child: Text(j.paused ? '继续' : '暂停',
                    style: const TextStyle(fontSize: 11.5)),
              ),
              TextButton(
                onPressed: j.key == 'backup' ? _cancelBackup : () => state.jobCancel(e[0]),
                child: const Text('取消', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ],
        ),
      ));
    }
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('任务',
              style: TextStyle(
                  color: _textPri,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text('暂停后不再开始下一批。继续时请保持应用开启。',
              style: TextStyle(color: _textSec, fontSize: 10.5, height: 1.5)),
          ...rows,
        ],
      ),
    );
  }

  Widget _sec(int i, String title, IconData ic, List<Widget> kids) {
    return KeyedSubtree(
      key: _secKeys[i],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
            child: Row(
              children: [
                Icon(ic, size: 15, color: _accent),
                const SizedBox(width: 6),
                Text(title,
                    style: TextStyle(
                        color: _textPri,
                        fontSize: 14,
                        fontWeight: FontWeight.w700)),
                const SizedBox(width: 8),
                Expanded(
                    child: Container(height: 1, color: cSurfaceHi)),
              ],
            ),
          ),
          ...kids,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final c = _cache ?? const <String, int>{};
    const tabs = [
      ['概览', Icons.info_outline],
      ['外观', Icons.palette_outlined],
      ['存储', Icons.sd_storage_outlined],
      ['任务', Icons.task_alt],
      ['导出', Icons.ios_share],
      ['关于', Icons.more_horiz],
    ];
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            final items = state.items;
            final buckets =
                items.map((e) => e.bucket).where((b) => b.isNotEmpty).toSet();
            final totalBytes = items.fold<int>(0, (a, e) => a + e.size);
            return Column(
              children: [
                _PageHeader(
                  title: '设置',
                  subtitle: state.loading ? '正在刷新…' : '共 ${items.length} 项',
                ),
                // 一级分类快捷跳转：用 Wrap 自动换行，窄屏不会把最后一个 chip 切一半
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 2),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (var i = 0; i < tabs.length; i++)
                          ActionChip(
                            onPressed: () => _jumpTo(i),
                            avatar: Icon(tabs[i][1] as IconData,
                                size: 12, color: _accent),
                            label: Text(tabs[i][0] as String,
                                style: TextStyle(color: _textPri, fontSize: 11.5)),
                            backgroundColor: _surface,
                            side: BorderSide(color: cSurfaceHi),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                      ],
                    ),
                  ),
                ),
                if (_busy && !_backupWriting)
                  _Progress(done: _done, total: _total, label: _label),
                if (_note != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: Text(_note!,
                        style: TextStyle(color: _textSec, fontSize: 12)),
                  ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 30),
                    child: Column(children: [
                      _sec(0, '概览', Icons.info_outline, [
                        _Card(
                          child: Column(
                            children: [
                              _row('照片', '${state.images.length} 张'),
                              _row('视频', '${state.videos.length} 个'),
                              _row('动态照片', '${state.motions.length} 张'),
                              _row('所在相册', '${buckets.length} 个'),
                              _row('相册总占用', _size(totalBytes)),
                              if (Platform.isIOS) _notifyRow(),
                              const SizedBox(height: 4),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: state.load,
                                  icon: Icon(Icons.refresh,
                                      size: 15, color: _accent),
                                  label: Text('重新读取相册',
                                      style: TextStyle(
                                          color: _accent, fontSize: 12)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ]),
                      _sec(1, '外观', Icons.palette_outlined, [_themeCard()]),
                      _sec(2, '存储与缓存', Icons.sd_storage_outlined, [
                        _usageCard(),
                        const SizedBox(height: 12),
                        _thumbCacheCard(),
                        const SizedBox(height: 12),
                        _Card(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text('本应用缓存明细',
                                      style: TextStyle(
                                          color: _textPri,
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600)),
                                  const Spacer(),
                                  TextButton(
                                    onPressed: _refreshCache,
                                    style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8),
                                        minimumSize: const Size(0, 28),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap),
                                    child: Text(
                                        _cache == null ? '计算体积' : '刷新',
                                        style: TextStyle(
                                            color: _accent, fontSize: 12)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              _cacheRow('人脸特征库', 'face', c['faceCache'] ?? 0,
                                  '聚类结果 + 512 维特征，删了要重新找人物'),
                              _cacheRow('缩略图', 'thumbs', c['thumbs'] ?? 0,
                                  'files/thumbs，删了下次滑动重新生成'),
                              _cacheRow('设置项', 'kv', c['kv'] ?? 0,
                                  '主题、人物命名、隐藏记录'),
                              _cacheRow('内置人脸模型', 'models', c['models'] ?? 0,
                                  '安装包里带来的，删掉会重新解包'),
                              _cacheRow('导出副本', 'export', c['export'] ?? 0,
                                  '${outPlace('导出')}'),
                              const Divider(height: 18),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () async {
                                        final ok = await _confirm('清空全部缓存',
                                            '清掉人脸特征、缩略图、设置项，不动原图和导出副本。'
                                            '清了之后人脸要重新「找人物」。');
                                        if (!ok) return;
                                        await state.api.clearCacheKind('all');
                                        state.api.clearCache();
                                        await _refreshCache();
                                        if (!mounted) return;
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(const SnackBar(
                                                content:
                                                    Text('缓存已清空')));
                                      },
                                      icon: const Icon(Icons.delete_sweep_outlined,
                                          size: 16),
                                      label: const Text('清空全部缓存',
                                          style: TextStyle(fontSize: 12)),
                                    ),
                                  ),
                                ],
                              ),
                              Text('清缓存不动原图，也不删导出副本。',
                                  style: TextStyle(
                                      color: _textSec,
                                      fontSize: 10.5,
                                      height: 1.5)),
                            ],
                          ),
                        ),
                      ]),
                      _sec(3, '任务', Icons.task_alt, [_jobsCard()]),
                      _sec(4, '导出与备份', Icons.ios_share, [
                        _Card(
                          child: Material(
                            type: MaterialType.transparency,
                            child: Column(
                            children: [
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(Icons.photo_size_select_large,
                                    size: 19, color: _accent),
                                title: Text('导出压缩副本',
                                    style: TextStyle(
                                        color: _textPri, fontSize: 13.5)),
                                subtitle: Text(
                                    '范围、长边、质量可选，先看体积预估（只写副本）',
                                    style: TextStyle(
                                        color: _textSec, fontSize: 11.5)),
                                onTap: _busy ? null : _exportDialog,
                              ),
                              _backupTile(),
                            ],
                            ),
                          ),
                        ),
                      ]),
                      _sec(5, '关于', Icons.more_horiz, [
                        _Card(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                Platform.isIOS
                                    ? '$appName · iOS 版 0.6.5'
                                    : '$appName · 安卓版 0.6.5',
                                  style: TextStyle(
                                      color: _textPri,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600)),
                              const SizedBox(height: 6),
                              Text(
                                '只读取本机的照片和视频，不上传、不改动、不删除原文件。'
                                '人脸识别在本机完成，模型已随安装包内置。',
                                style: TextStyle(
                                    color: _textSec, fontSize: 12, height: 1.6),
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  final ok = await _confirm('重置全部设置',
                                      '会清掉主题、人物命名、隐藏记录、缓存和索引，'
                                      '下次打开像第一次安装一样。原图不动。');
                                  if (!ok) return;
                                  await state.api.clearCacheKind('all');
                                  await state.api.kvSet('theme.mode', '');
                                  state.api.clearCache();
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text('已重置，重启应用生效')));
                                },
                                icon: const Icon(Icons.restart_alt, size: 16),
                                label: const Text('重置全部设置',
                                    style: TextStyle(fontSize: 12)),
                              ),
                            ],
                          ),
                        ),
                      ]),
                    ]),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _textPri.withValues(alpha: 0.09)),
      ),
      child: child,
    );
  }
}

String _fmtDate(DateTime d) =>
    '${d.year}年${d.month}月${d.day}日 '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

// ───────────────────────────── 人物 ─────────────────────────────

class PeopleTab extends StatefulWidget {
  final MobileState state;
  const PeopleTab({super.key, required this.state});

  @override
  State<PeopleTab> createState() => _PeopleTabState();
}

class _PeopleTabState extends State<PeopleTab> {
  bool _running = false;
  int _done = 0;
  int _total = 0;
  int _noFace = 0;
  int _faceCount = 0;
  List<PersonGroup> _groups = const [];
  String? _note;
  Map<String, dynamic>? _engine;
  bool _hideShots = true; // 截图里的人物默认不显示（游戏角色、表情包）
  int _shotsHidden = 0;

  /// 最近一次的人脸记录（拆组时要用原始特征重算）
  List<FaceRec> _recs = const [];

  /// 人工拆过的组：组签名 -> 子组（每子组是一堆照片 id）
  final Map<String, List<Set<int>>> _splits = {};

  /// 手动隐藏的人（照片 id 集合）
  final Set<int> _hidden = {};

  /// 保存过的人物名：[{ids: [照片 id...], name: '妈妈'}]
  final List<MapEntry<List<int>, String>> _saved = [];

  @override
  void initState() {
    super.initState();
    _checkEngine();
    _loadNames();
    _loadCustom();
    autoRunIf('people', () { if (mounted) _run(); });
  }

  Future<void> _loadNames() async {
    try {
      final raw = await widget.state.api.kvGet('people.names');
      if (raw.isEmpty) return;
      final list = (jsonDecode(raw) as List?) ?? const [];
      _saved.clear();
      for (final e in list) {
        final m = e as Map;
        final ids = [for (final v in (m['ids'] as List)) (v as num).toInt()];
        _saved.add(MapEntry(ids, '${m['name']}'));
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _loadCustom() async {
    try {
      final rawSplit = await widget.state.api.kvGet('people.splits');
      if (rawSplit.isNotEmpty) {
        final list = (jsonDecode(rawSplit) as List?) ?? const [];
        _splits.clear();
        for (final e in list) {
          final m = e as Map;
          final sig = '${m['sig']}';
          final subs = <Set<int>>[];
          for (final sub in (m['subs'] as List)) {
            subs.add({for (final v in (sub as List)) (v as num).toInt()});
          }
          _splits[sig] = subs;
        }
      }
      final rawHidden = await widget.state.api.kvGet('people.hidden');
      if (rawHidden.isNotEmpty) {
        _hidden
          ..clear()
          ..addAll([
            for (final v in (jsonDecode(rawHidden) as List? ?? const []))
              (v as num).toInt()
          ]);
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _saveCustom() async {
    await widget.state.api.kvSet(
        'people.splits',
        jsonEncode([
          for (final e in _splits.entries)
            {
              'sig': e.key,
              'subs': [
                for (final sub in e.value) sub.toList()
              ]
            }
        ]));
    await widget.state.api.kvSet('people.hidden', jsonEncode(_hidden.toList()));
  }

  String _sig(PersonGroup g) {
    final ids = [for (final f in g.faces) f.item.id]..sort();
    return ids.join(',');
  }

  bool _isHidden(PersonGroup g) {
    if (_hidden.isEmpty) return false;
    final ids = [for (final f in g.faces) f.item.id];
    var hit = 0;
    for (final id in ids) {
      if (_hidden.contains(id)) hit++;
    }
    return hit >= (ids.length * 0.6).ceil();
  }

  /// 把整组人的脸换成「一拆为多」后的子组
  List<PersonGroup> _expand(PersonGroup g) {
    final subs = _splits[_sig(g)];
    if (subs == null) return [g];
    final byId = <int, List<FaceRec>>{};
    for (final f in g.faces) {
      (byId[f.item.id] ??= []).add(f);
    }
    final out = <PersonGroup>[];
    for (final sub in subs) {
      final faces = <FaceRec>[];
      for (final id in sub) {
        final l = byId[id];
        if (l != null) faces.addAll(l);
      }
      if (faces.isNotEmpty) out.add(PersonGroup(faces));
    }
    return out.isEmpty ? [g] : out;
  }

  /// 用更严的阈值把这一组重新切开（0.45 vs 默认 0.865）
  Future<void> _split(PersonGroup g) async {
    final ids = {for (final f in g.faces) f.item.id};
    final subset = _recs.where((f) => ids.contains(f.item.id)).toList();
    if (subset.length < 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('这一组只有两三张脸，拆不出两拨人')),
      );
      return;
    }
    final subs = clusterFaces(subset, cut: 0.45, minSize: 2);
    if (subs.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('这一组已经很纯了，提高阈值也拆不开')),
      );
      return;
    }
    _splits[_sig(g)] = [
      for (final s in subs) {for (final f in s.faces) f.item.id}
    ];
    await _saveCustom();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('拆成 ${subs.length} 组：${subs.map((s) => '${s.faces.length} 张脸').join(' / ')}')),
    );
  }

  /// 合并到另一个已有名字的人
  Future<void> _merge(PersonGroup g) async {
    final others = _groups.where((e) => !identical(e, g)).toList();
    if (others.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('现在只有这一位人物，没有可合并的对象')),
      );
      return;
    }
    final picked = await showModalBottomSheet<PersonGroup>(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 10),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
              child: Text('把这一组并到谁？',
                  style: TextStyle(
                      color: _textPri,
                      fontSize: 14,
                      fontWeight: FontWeight.w600)),
            ),
            for (var i = 0; i < others.length; i++)
              ListTile(
                leading: _FaceThumb(api: widget.state.api, face: others[i].cover, size: 40),
                title: Text(_nameOf(others[i]) ?? '人物 ${i + 1}',
                    style: TextStyle(color: _textPri, fontSize: 13)),
                subtitle: Text('${others[i].faces.length} 张脸',
                    style: TextStyle(color: _textSec, fontSize: 11)),
                onTap: () => Navigator.pop(ctx, others[i]),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    final targetName = _nameOf(picked);
    final unionIds = <int>{
      for (final f in g.faces) f.item.id,
      for (final f in picked.faces) f.item.id,
    }.toList();
    // 两边都记上同一个名字，靠名字把两个人绑在一起
    _saved.removeWhere((e) => e.key.any(unionIds.contains));
    if (targetName != null && targetName.isNotEmpty) {
      _saved.add(MapEntry(unionIds, targetName));
    }
    for (final f in g.faces) {
      _hidden.add(f.item.id);
    }
    await _saveNames();
    await _saveCustom();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(targetName == null
              ? '已合并（两边都还没起名，先起个名字更清楚）'
              : '已合并到「$targetName」')),
    );
  }

  Future<void> _hideGroup(PersonGroup g) async {
    for (final f in g.faces) {
      _hidden.add(f.item.id);
    }
    await _saveCustom();
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('这位人物不再显示（照片不动）')));
  }

  Future<void> _menu(PersonGroup g) async {
    final name = _nameOf(g);
    final act = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
              child: Row(
                children: [
                  _FaceThumb(api: widget.state.api, face: g.cover, size: 40),
                  const SizedBox(width: 10),
                  Text(name ?? '未命名人物',
                      style: TextStyle(
                          color: _textPri,
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            ListTile(
              leading: Icon(Icons.badge_outlined, size: 19, color: _accent),
              title: Text('起名字', style: TextStyle(color: _textPri, fontSize: 13)),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              leading: Icon(Icons.merge_type, size: 19, color: _accent),
              title: Text('合并到其他人物',
                  style: TextStyle(color: _textPri, fontSize: 13)),
              onTap: () => Navigator.pop(ctx, 'merge'),
            ),
            ListTile(
              leading: Icon(Icons.call_split, size: 19, color: _accent),
              title: Text('拆开这一组',
                  style: TextStyle(color: _textPri, fontSize: 13)),
              subtitle: Text('按更严的阈值（0.45）重算，分的可能是两个人',
                  style: TextStyle(color: _textSec, fontSize: 11)),
              onTap: () => Navigator.pop(ctx, 'split'),
            ),
            ListTile(
              leading: Icon(Icons.visibility_off_outlined, size: 19, color: _textSec),
              title: Text('不显示这位', style: TextStyle(color: _textPri, fontSize: 13)),
              subtitle: Text('只是从人物列表里收起，照片一张不动',
                  style: TextStyle(color: _textSec, fontSize: 11)),
              onTap: () => Navigator.pop(ctx, 'hide'),
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
    if (!mounted || act == null) return;
    switch (act) {
      case 'rename':
        await _rename(g, name ?? '');
      case 'merge':
        await _merge(g);
      case 'split':
        await _split(g);
      case 'hide':
        await _hideGroup(g);
    }
  }

  Future<void> _saveNames() async {
    final list = [
      for (final e in _saved) {'ids': e.key, 'name': e.value}
    ];
    await widget.state.api.kvSet('people.names', jsonEncode(list));
  }

  /// 用"照片 id 集合"认人：聚类每次重算，但同一批照片还是同一批 id
  String? _nameOf(PersonGroup g) {
    final ids = [for (final f in g.faces) f.item.id].toSet();
    String? best;
    var bestOverlap = 0.0;
    for (final e in _saved) {
      final saved = e.key.toSet();
      var inter = 0;
      for (final id in ids) {
        if (saved.contains(id)) inter++;
      }
      final overlap = inter / (ids.length < saved.length ? ids.length : saved.length);
      if (overlap > bestOverlap) {
        bestOverlap = overlap;
        best = e.value;
      }
    }
    return bestOverlap >= 0.6 ? best : null;
  }

  Future<void> _rename(PersonGroup g, String current) async {
    final ctrl = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _surfaceHi,
        title: Text('给这位人物起个名字',
            style: TextStyle(color: _textPri, fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              style: TextStyle(color: _textPri),
              decoration: InputDecoration(
                hintText: '例如：妈妈',
                hintStyle: TextStyle(color: _textSec),
              ),
            ),
            const SizedBox(height: 8),
            Text('只记在本地，不上传。',
                style: TextStyle(color: _textSec, fontSize: 11.5)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: TextStyle(color: _textSec)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (name == null) return;
    final ids = [for (final f in g.faces) f.item.id];
    _saved.removeWhere((e) {
      final saved = e.key.toSet();
      var inter = 0;
      for (final id in ids) {
        if (saved.contains(id)) inter++;
      }
      return inter >= 1;
    });
    if (name.isNotEmpty) _saved.add(MapEntry(ids, name));
    await _saveNames();
    if (mounted) setState(() {});
  }

  bool _isShot(MediaItem it) {
    final t = '${it.name} ${it.bucket}'.toLowerCase();
    return t.contains('screenshot') ||
        t.contains('screen_shot') ||
        t.contains('截图') ||
        t.contains('屏幕截图');
  }

  Future<void> _checkEngine() async {
    try {
      final st = await widget.state.api.faceStatus();
      if (mounted) setState(() => _engine = st);
    } catch (_) {}
  }

  bool get _engineReady => _engine?['ready'] == true;

  Future<void> _run() async {
    final state = widget.state;
    if (!state.booted) await state.boot();
    var images = state.images;
    if (images.isEmpty) {
      await state.load();
      images = state.images;
    }
    if (images.isEmpty) {
      setState(() => _note = '相册里还没读到照片，先到「照片」页允许访问相册');
      return;
    }
    await _checkEngine();
    if (!_engineReady) {
      setState(() => _note = '人脸模型还没就位，先按下面提示把模型放进手机');
      return;
    }
    final shots = _hideShots ? images.where(_isShot).toList() : const <MediaItem>[];
    final work = _hideShots ? images.where((it) => !_isShot(it)).toList() : images;
    setState(() {
      _running = true;
      _done = 0;
      _total = work.length;
      _groups = const [];
      _note = null;
      _noFace = 0;
      _faceCount = 0;
      _shotsHidden = shots.length;
    });
    state.jobStart('face', '识别人脸', work.length);
    final sw = Stopwatch()..start();
    final recs = <FaceRec>[];
    var failed = 0;
    String? firstError;
    var cursor = 0;
    // 三路并发：单张要跑检测+对齐+512 维推理，串行太慢
    Future<void> worker() async {
      while (true) {
        await state.waitIfPaused('face');
        if (state.isCancelled('face')) return;
        final i = cursor++;
        if (i >= work.length) return;
        final it = work[i];
        try {
          final r = await state.api.faces(it);
          final faces = (r?['faces'] as List?) ?? const [];
          if (faces.isEmpty) _noFace++;
          for (final f in faces) {
            final m = f as Map;
            final raw = m['vec'];
            Float64List? vec;
            if (raw is Float64List) {
              vec = raw;
            } else if (raw is List) {
              vec = Float64List.fromList(
                  [for (final v in raw) (v as num).toDouble()]);
            } else if (raw is String && raw.isNotEmpty) {
              // iOS 侧特征是逗号分隔的字符串（2048 维 featurePrint / 256 维像素特征）
              vec = Float64List.fromList(
                  [for (final v in raw.split(',')) double.tryParse(v) ?? 0]);
            }
            if (vec == null || vec.length < 128) continue;
            recs.add(FaceRec(
              it,
              (m['x'] as num).toDouble(),
              (m['y'] as num).toDouble(),
              (m['w'] as num).toDouble(),
              (m['h'] as num).toDouble(),
              ((m['score'] as num?) ?? 1).toDouble(),
              vec,
            ));
          }
        } catch (e) {
          failed++;
          firstError ??= '$e';
        }
        _done++;
        state.jobProgress('face', _done);
        if (mounted && _done % 3 == 0) {
          setState(() => _faceCount = recs.length);
        }
      }
    }

    await Future.wait([for (var k = 0; k < 4; k++) worker()]);
    sw.stop();
    if (!mounted) return;
    // 模拟器上特征退化（pixel=true），换一套标定过的阈值
    final pixel = _engine?['pixel'] == true;
    final groups = clusterFaces(
      recs,
      cut: pixel ? kClusterCutPixel : null,
      minSize: pixel ? kClusterMinSizePixel : null,
      expandThr: pixel ? kClusterExpandThrPixel : null,
      expandMargin: pixel ? kClusterExpandMarginPixel : null,
    );
    await state.api.faceFlush(); // 特征落盘，下次重扫只做聚类
    state.jobEnd('face', groups.isEmpty ? '没找到人' : '${groups.length} 位人物');
    final openFirst = kAutoRun.startsWith('people_detail') && groups.isNotEmpty;
    setState(() {
      _running = false;
      _faceCount = recs.length;
      _recs = recs;
      _groups = groups;
      _note = '扫了 ${work.length} 张，找到 $_faceCount 张脸，'
          '出现 ≥$kClusterMinSize 次的人 ${groups.length} 位'
          '${_noFace > 0 ? '；$_noFace 张没人脸' : ''}'
          '${_shotsHidden > 0 ? '；已跳过 $_shotsHidden 张截图' : ''}'
          '${failed > 0 ? '；$failed 张没读成（$firstError）' : ''}'
          '  ·  用时 ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} 秒';
    });
    // 验收用：跑完直接进第一个人的详情页
    if (openFirst && mounted) {
      final g = groups.first;
      final photos = <String, MediaItem>{};
      for (final f in g.faces) {
        photos[f.item.key] = f.item;
      }
      final label = _nameOf(g) ?? '人物 1';
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => _PersonPage(
          title: label,
          state: state,
          items: photos.values.toList(),
          name: _nameOf(g),
          onRename: (v) => _rename(g, v),
        ),
      ));
    }
  }

  List<PersonGroup> get _visible {
    final out = <PersonGroup>[];
    for (final g in _groups) {
      for (final sub in _expand(g)) {
        if (!_isHidden(sub)) out.add(sub);
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _PageHeader(
              title: '人物',
              subtitle: Platform.isIOS
                  ? '系统视觉找人脸 + 特征比对，与 Mac 版同一套聚类，本地算'
                  : 'YuNet + ArcFace R50 512 维，与 Mac 版同一套权重，本地算',
              trailing: _PrimaryButton(
                icon: _running ? Icons.hourglass_top : Icons.people_alt,
                label: _running ? '找人中' : (_groups.isEmpty ? '开始找人' : '重新找'),
                onTap: _running ? null : _run,
              ),
            ),
            if (_running)
              _Progress(done: _done, total: _total, label: '正在逐张识别人脸'),
            if (_note != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Text(_note!,
                    style: TextStyle(color: _textSec, fontSize: 12)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
              child: Row(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: _running
                        ? null
                        : () => setState(() => _hideShots = !_hideShots),
                    child: Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: Row(
                        children: [
                          Icon(
                            _hideShots
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            size: 15,
                            color: _hideShots ? _accent : _textSec,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _hideShots ? '不显示截图中的人' : '显示截图中的人',
                            style: TextStyle(
                                color: _hideShots ? _accent : _textSec,
                                fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (!_running && _groups.isNotEmpty)
                    Text(
                      '长按头像可起名字',
                      style: TextStyle(
                          color: _textSec.withValues(alpha: 0.8), fontSize: 11),
                    ),
                ],
              ),
            ),
            Expanded(
              child: !_engineReady
                  ? _EngineHint(engine: _engine, onRetry: _checkEngine)
                  : _groups.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 34),
                        child: Text(
                          _running
                              ? '手上这 ${_total} 张，已经认出 $_faceCount 张脸…'
                              : Platform.isIOS
                          ? '点右上角「开始找人」：系统视觉先框人脸，再出特征向量，'
                              '按和 Mac 版同一套平均链接聚类归人。只保留出现 ≥2 次的人。'
                              '\n\n全在本机算，不联网、不上传。'
                          : '点右上角「开始找人」：YuNet 找人脸、ArcFace R50 出 512 维特征，'
                              '再按和 Mac 版同一套平均链接聚类归人。只保留出现 ≥3 次的人。'
                              '\n\n权重和阈值与 Mac 版一致，不联网、不上传。',
                          style: TextStyle(
                              color: _textSec, fontSize: 13, height: 1.7),
                        ),
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 10,
                        // 固定高度而不是宽高比：头像 96 + 间距 + 两行字，窄屏（如 360dp）也不会溢出
                        mainAxisExtent: 144,
                      ),
                      itemCount: _visible.length,
                      itemBuilder: (context, i) {
                        final g = _visible[i];
                        final cover = g.cover;
                        final photos = <String, MediaItem>{};
                        for (final f in g.faces) {
                          photos[f.item.key] = f.item;
                        }
                        final savedName = _nameOf(g);
                        final label = savedName ?? '人物 ${i + 1}';
                        return GestureDetector(
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => _PersonPage(
                                title: label,
                                state: state,
                                items: photos.values.toList(),
                                name: savedName,
                                onRename: (v) => _rename(g, v),
                              ),
                            ),
                          ),
                          onLongPress: () => _menu(g),
                          child: Column(
                            children: [
                              Stack(
                                children: [
                                  _FaceThumb(
                                    api: state.api,
                                    face: cover,
                                    size: 96,
                                  ),
                                  if (savedName != null)
                                    Positioned(
                                      right: 4,
                                      bottom: 4,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 5, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: _accent,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: const Icon(Icons.edit,
                                            size: 10, color: Colors.white),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: _textPri,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600)),
                              Text('${photos.length} 张照片 · ${g.faces.length} 张脸',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: _textSec, fontSize: 11)),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 模型没就位时，告诉用户模型该放哪儿、怎么放（APK 不带 166MB 权重）
class _EngineHint extends StatelessWidget {
  final Map<String, dynamic>? engine;
  final Future<void> Function() onRetry;

  const _EngineHint({required this.engine, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final err = (engine?['error'] as String?) ?? '';
    final rec = (engine?['rec'] as String?) ?? '';
    final det = (engine?['det'] as String?) ?? '';
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _surface,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.download_for_offline_outlined,
                      color: _accent, size: 20),
                  const SizedBox(width: 8),
                  Text('人脸模型还没放进手机',
                      style: TextStyle(
                          color: _textPri,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700)),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                '检测模型（YuNet）已内置；特征模型 w600k_r50.onnx 有 166MB，'
                '不塞进安装包，一次导入即可，之后完全本地运算。',
                style: TextStyle(color: _textSec, fontSize: 12.5, height: 1.6),
              ),
              const SizedBox(height: 12),
              _kv('放在这个目录', rec.isEmpty
                  ? '/sdcard/Android/data/com.photoindex.photo_index_app/files/models/'
                  : rec),
              _kv('文件名必须是', 'w600k_r50.onnx'),
              if (err.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(err,
                    style: const TextStyle(
                        color: Color(0xFFFF8A80), fontSize: 12, height: 1.5)),
              ],
              if (det.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('检测模型已落地：$det',
                    style: TextStyle(color: _textSec, fontSize: 11)),
              ],
              const SizedBox(height: 14),
              _PrimaryButton(
                icon: Icons.refresh,
                label: '我放好了，重新检测',
                onTap: () async {
                  await onRetry();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          '桌面端（Mac）一条命令就推过去：\n'
          'adb push w600k_r50.onnx /sdcard/Android/data/com.photoindex.photo_index_app/files/models/\n\n'
          '也可以直接拷进手机的文件管理器同名目录。',
          style: TextStyle(color: _textSec, fontSize: 12, height: 1.7),
        ),
      ],
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: TextStyle(color: _textSec, fontSize: 11.5)),
          const SizedBox(height: 2),
          Text(v,
              style: TextStyle(
                  color: _textPri, fontSize: 11.5, fontFamily: 'monospace')),
        ],
      ),
    );
  }
}

/// 把人脸那块裁出来当头像：先把整张缩略图 cover 铺满，再按人脸比例放大+平移
class _FaceThumb extends StatelessWidget {
  final MediaApi api;
  final FaceRec face;
  final double size;

  const _FaceThumb({required this.api, required this.face, this.size = 96});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: size,
        height: size,
        child: FutureBuilder<Uint8List?>(
          future: api.thumb(face.item, 360),
          builder: (context, snap) {
            final bytes = snap.data;
            if (bytes == null) {
              return Container(color: _surface);
            }
            final fw = face.w.clamp(0.06, 1.0);
            final k = (1 / fw).clamp(1.0, 8.0);
            final nx = face.x + face.w / 2;
            final ny = face.y + face.h / 2;
            final m = Matrix4.identity()
              ..translate(size / 2 - nx * size * k, size / 2 - ny * size * k)
              ..scale(k, k);
            return ClipRect(
              child: Transform(
                alignment: Alignment.topLeft,
                transform: m,
                child: Image.memory(
                  bytes,
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PersonPage extends StatefulWidget {
  final String title;
  final MobileState state;
  final List<MediaItem> items;
  final String? name;
  final Future<void> Function(String)? onRename;

  const _PersonPage({
    required this.title,
    required this.state,
    required this.items,
    this.name,
    this.onRename,
  });

  @override
  State<_PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<_PersonPage> {
  int _mode = 0; // 0 按月分段，1 只看时间顺序
  int _filter = 0; // 0 全部，1 实况，2 普通
  late String _title = widget.title;

  List<MediaItem> get _filtered {
    final all = widget.items;
    if (_filter == 0) return all;
    if (_filter == 1) return all.where((e) => e.isMotion).toList();
    return all.where((e) => !e.isMotion).toList();
  }

  @override
  Widget build(BuildContext context) {
    final items = _filtered;
    final months = <String, List<MediaItem>>{};
    for (final it in items) {
      final d = DateTime.fromMillisecondsSinceEpoch(it.dateMs);
      final k = '${d.year} 年 ${d.month} 月';
      (months[k] ??= []).add(it);
    }
    final monthKeys = months.keys.toList();

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        title: Text('$_title · ${items.length} 张',
            style: TextStyle(color: _textPri, fontSize: 16)),
        iconTheme: IconThemeData(color: _textPri),
        actions: [
          if (widget.onRename != null)
            IconButton(
              tooltip: '改名',
              icon: const Icon(Icons.edit_outlined, size: 19),
              onPressed: () async {
                final ctrl = TextEditingController(text: _title);
                final name = await showDialog<String>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    backgroundColor: _surfaceHi,
                    title: Text('给这位人物起个名字',
                        style: TextStyle(color: _textPri, fontSize: 16)),
                    content: TextField(
                      controller: ctrl,
                      autofocus: true,
                      style: TextStyle(color: _textPri),
                      decoration: InputDecoration(
                        hintText: '例如：妈妈',
                        hintStyle: TextStyle(color: _textSec),
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text('取消',
                            style: TextStyle(color: _textSec)),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                );
                if (name == null || name.isEmpty) return;
                await widget.onRename!(name);
                if (mounted) setState(() => _title = name);
              },
            ),
          PopupMenuButton<int>(
            icon: const Icon(Icons.view_agenda_outlined, size: 20),
            color: _surfaceHi,
            initialValue: _mode,
            onSelected: (v) => setState(() => _mode = v),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 0, child: Text('按月分段')),
              PopupMenuItem(value: 1, child: Text('只看时间顺序')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
            child: Row(
              children: [
                for (var i = 0; i < 3; i++) ...[
                  _chip(
                    label: ['全部', '实况', '普通图片'][i],
                    on: _filter == i,
                    onTap: () => setState(() => _filter = i),
                  ),
                  const SizedBox(width: 8),
                ],
                const Spacer(),
                Text('${items.length} 张',
                    style: TextStyle(color: _textSec, fontSize: 11.5)),
              ],
            ),
          ),
          Expanded(
            child: _mode == 0
                ? CustomScrollView(
                    slivers: [
                      for (final k in monthKeys) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                            child: Text('$k · ${months[k]!.length} 张',
                                style: TextStyle(
                                    color: _textPri,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700)),
                          ),
                        ),
                        _grid(months[k]!),
                      ],
                      const SliverToBoxAdapter(child: SizedBox(height: 20)),
                    ],
                  )
                : _grid(items, sliver: false),
          ),
        ],
      ),
    );
  }

  Widget _chip(
      {required String label, required bool on, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: on ? _accent.withValues(alpha: 0.22) : _surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
              color: on ? _accent : Colors.transparent, width: 1),
        ),
        child: Text(label,
            style: TextStyle(
                color: on ? _accent : _textSec,
                fontSize: 11.5,
                fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
      ),
    );
  }

  Widget _grid(List<MediaItem> list, {bool sliver = true}) {
    const delegate = SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      mainAxisSpacing: 3,
      crossAxisSpacing: 3,
    );
    Widget tile(BuildContext context, int i) => GestureDetector(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) =>
                  PhotoViewerPage(items: list, index: i, api: widget.state.api),
            ),
          ),
          child: _MiniThumb(api: widget.state.api, item: list[i], size: 148),
        );
    if (sliver) {
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        sliver: SliverGrid.builder(
          gridDelegate: delegate,
          itemCount: list.length,
          itemBuilder: tile,
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(3),
      gridDelegate: delegate,
      itemCount: list.length,
      itemBuilder: tile,
    );
  }
}

/// 模型没就位时，告诉用户模型该放哪儿、怎么放（APK 不带 166MB 权重）
