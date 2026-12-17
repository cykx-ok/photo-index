import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'brand.dart';
import 'jobs.dart';
import 'scanner.dart';
import 'store.dart';
import 'views.dart';

void main() => runApp(const PhotoIndexApp());

ThemeData _desktopTheme(Brightness brightness) {
  final colors = seaColors(brightness);
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
  return ThemeData(
    colorScheme: colors,
    useMaterial3: true,
    scaffoldBackgroundColor: colors.surface,
    progressIndicatorTheme: ProgressIndicatorThemeData(
      linearTrackColor: colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(8),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true, fillColor: colors.surfaceContainerLow,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: colors.primary, width: 1.5)),
    ),
    dividerTheme: DividerThemeData(color: colors.outlineVariant.withValues(alpha: 0.5), thickness: 1),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: shape)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: shape, side: BorderSide(color: colors.outlineVariant))),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: shape),
    tooltipTheme: const TooltipThemeData(waitDuration: Duration(milliseconds: 450)),
  );
}

class _ThemeSwitch extends StatelessWidget {
  const _ThemeSwitch();

  @override
  Widget build(BuildContext context) {
    final night = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      tooltip: night ? '切换到白天' : '切换到深海',
      onPressed: () => appState.setThemeMode(night ? 'light' : 'dark'),
      icon: Icon(night ? Icons.light_mode_rounded : Icons.nightlight_round, size: 19, color: night ? peach : lagoon),
    );
  }
}

class PhotoIndexApp extends StatelessWidget {
  const PhotoIndexApp({super.key});
  static final _light = _desktopTheme(Brightness.light);
  static final _dark = _desktopTheme(Brightness.dark);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) => MaterialApp(
      title: appName,
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      theme: _light,
      darkTheme: _dark,
      themeMode: switch (appState.themeMode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      home: const _Shell(),
      ),
    );
  }
}

final jobs = JobManager(File('${EnginePaths.supportDir}/jobs.json'));
final appState = AppState(jobs);

class _Shell extends StatefulWidget {
  const _Shell();

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> with WidgetsBindingObserver {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  Timer? _debounce;

  void _searchChanged(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      appState.query = '';
    } else {
      _debounce = Timer(const Duration(milliseconds: 120), () => appState.query = value);
    }
  }

  void _clearSearch() {
    _search.clear();
    _searchChanged('');
  }

  /// 按天视图：滚到哪天显示在日期胶囊上，点胶囊打开日历跳过去。
  final GlobalKey<DaysViewState> _daysKey = GlobalKey<DaysViewState>();
  final ValueNotifier<DateTime?> _currentDay = ValueNotifier<DateTime?>(null);

  @override
  void initState() {
    super.initState();
    // 主界面跟着数据和任务状态重绘。home 是常量，不会因为上层重建而刷新，
    // 所以必须在这里自己监听，否则会一直停在启动时的那一帧。
    WidgetsBinding.instance.addObserver(this);
    appState.addListener(_rebuild);
    jobs.addListener(_onJobChange);
    if (appState.loaded) return;
    appState.load().then((_) {
      // 已有相似度结果：在后台把重复/连拍分组准备好
      unawaited(appState.refreshDuplicates());
      _maybeShowSetup();
    });
  }

  final _jobStates = {for (final job in jobs.all) job.kind: job.state};

  void _onJobChange() {
    var transitioned = false;
    for (final job in jobs.jobs.values) {
      if (_jobStates[job.kind] == job.state) continue;
      _jobStates[job.kind] = job.state;
      transitioned = true;
    }
    if (transitioned || const {Section.export, Section.similar}.contains(appState.section)) {
      _rebuild();
    }
  }

  void _rebuild() {
    if (!mounted) return;
    if (_searchRoot != appState.root || (appState.files.isEmpty && _search.text.isNotEmpty)) {
      _searchRoot = appState.root;
      _debounce?.cancel();
      _search.clear();
    }
    setState(() {});
    _maybeShowSetup();
  }

  String _searchRoot = appState.root;

  /// 每个会话最多问一次：默认四项准备任务都没开，先问要不要后台跑。
  bool _setupShown = false;

  void _maybeShowSetup() {
    if (_setupShown || !mounted) return;
    if (!appState.loaded || appState.files.isEmpty) return;
    // 用户勾过「下次不要提醒」就不再打扰
    if (!appState.setupPrompt) return;
    final pending = [JobKind.thumbs, JobKind.face, JobKind.similarity, JobKind.ocr]
        .where((k) => appState.jobs[k].state == JobState.idle)
        .toList();
    if (pending.isEmpty) return;
    _setupShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final result = await showDialog<_SetupResult>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _SetupDialog(pending: pending),
      );
      if (result == null) return;
      if (result.noRemind) appState.setSetupPrompt(false);
      if (result.kinds.isNotEmpty) unawaited(appState.runSetupQueue(result.kinds));
    });
  }

  /// Cmd+Q / 关闭窗口 / 活动监视器里退出：先把还在跑的引擎收掉再走，
  /// 不要出现「应用已经没了、photocore 还在后台烧 CPU」。
  @override
  Future<ui.AppExitResponse> didRequestAppExit() async {
    await appState.shutdownWorkers();
    return ui.AppExitResponse.exit;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 兜底：进程被系统直接 detached 时也收一遍
    if (state == AppLifecycleState.detached) unawaited(appState.shutdownWorkers());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(appState.shutdownWorkers());
    appState.removeListener(_rebuild);
    jobs.removeListener(_onJobChange);
    _debounce?.cancel();
    _searchFocus.dispose();
    _currentDay.dispose();
    _search.dispose();
    super.dispose();
  }

  void _open(MediaFile f) {
    Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      pageBuilder: (_, _, _) => BigPicture(item: f, files: switch (appState.section) {
        Section.photos || Section.text => appState.visible,
        _ => const [],
      }),
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      transitionsBuilder: (_, anim, _, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.98, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    ));
  }

  Future<void> _playMotion(MediaFile item) async {
    try {
      final bytes = await File(item.fullPath).readAsBytes();
      var start = -1;
      for (var i = 0; i < bytes.length - 8; i++) {
        if (bytes[i + 4] == 0x66 && bytes[i + 5] == 0x74 && bytes[i + 6] == 0x79 && bytes[i + 7] == 0x70) {
          start = i;
          break;
        }
      }
      if (start < 0) {
        _toast('这张照片里没有找到实况视频');
        return;
      }
      final dir = await Directory.systemTemp.createTemp('album_motion_');
      final video = File('${dir.path}/实况.mp4');
      await video.writeAsBytes(bytes.sublist(start), flush: true);
      await Process.run('open', [video.path]);
    } catch (e) {
      _toast('播放失败：$e');
    }
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, width: 360));
  }

  @override
  Widget build(BuildContext context) {
    // 索引读完之前显示启动页（通常不到 1 秒）
    if (!appState.loaded) return const _Splash();
    // 还没有索引（第一次使用，或刚清空缓存）：显示引导页
    final needSetup = appState.root.isEmpty || appState.files.isEmpty;
    if (needSetup) return const _Welcome();

    final searchable = appState.section == Section.photos || appState.section == Section.text;
    final selection = appState.selectedPath;
    return CallbackShortcuts(
      bindings: {
        if (searchable)
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () {
            _searchFocus.requestFocus();
            _search.selection = TextSelection(baseOffset: 0, extentOffset: _search.text.length);
          },
        if (searchable && selection != null)
          const SingleActivator(LogicalKeyboardKey.keyO, meta: true): () {
            final item = appState.byPath(selection);
            if (item != null) _open(item);
          },
      },
      child: Focus(autofocus: true, child: _library()),
    );
  }

  Widget _library() {
    return Scaffold(
      body: Column(children: [
        // 有任务在运行时，顶部显示一条细细的进度线
        AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          height: jobs.anyRunning ? 3 : 0,
          child: jobs.anyRunning ? const LinearProgressIndicator(minHeight: 3) : null,
        ),
        Expanded(
          child: Row(children: [
            _Sidebar(),
            Expanded(child: Column(children: [
              _Header(controller: _search, focus: _searchFocus, onChanged: _searchChanged, onClear: _clearSearch),
              // 侧栏切换时给内容区一个短促的淡入上移，而不是硬切；
              // key 用 section，同一个小节内滚动/筛选不会触发动画。
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.012),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  ),
                  child: KeyedSubtree(key: ValueKey(appState.section), child: _body()),
                ),
              ),
            ])),
            if (appState.selectedPath != null && const [Section.photos, Section.text, Section.people, Section.similar].contains(appState.section))
              _Inspector(onOpen: _open, onPlayMotion: _playMotion, onToast: _toast),
          ]),
        ),
      ]),
    );
  }

  Widget _body() {
    final visible = appState.section == Section.photos ? appState.visible : const <MediaFile>[];
    final onSelect = (MediaFile f) => appState.select(f.fullPath);
    return switch (appState.section) {
      Section.photos => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _photosToolbar(context),
          Expanded(
            child: visible.isEmpty
                ? InfoCard(
                    icon: Icons.search_off_rounded,
                    title: appState.files.isEmpty ? '图库暂时没有照片或视频' : '没有找到匹配的项目',
                    body: '试试放宽日期范围、缩短关键词，或切换到全部类型。',
                    actionLabel: '显示全部',
                    onAction: () {
                      _clearSearch();
                      appState.resetPhotoFilters();
                    },
                  )
                : appState.byDay
                ? DaysView(
                    key: _daysKey,
                    files: visible,
                    thumbnailExtent: appState.thumbnailExtent,
                    selectedPath: appState.selectedPath,
                    onSelect: onSelect,
                    onOpen: _open,
                    currentDay: _currentDay,
                  )
                : PhotoGrid(
                    files: visible,
                    thumbnailExtent: appState.thumbnailExtent,
                    selectedPath: appState.selectedPath,
                    onSelect: onSelect,
                    onOpen: _open,
                    showDate: true),
          ),
        ]),
      Section.people => PeopleView(state: appState, onOpen: _open),
      Section.similar => SimilarView(state: appState, onOpen: _open),
      Section.text => TextView(state: appState, onOpen: _open, onClear: _clearSearch),
      Section.export => ExportView(state: appState, onToast: _toast),
      Section.lab => LabView(state: appState, onToast: _toast),
      Section.tasks => const _TasksView(),
      Section.settings => SettingsView(state: appState, onToast: _toast),
    };
  }

  Future<void> _pickPhotoDates(BuildContext context) async {
    final libraryRoot = appState.root;
    final dates = appState.photoDates;
    var earliest = DateTime.now();
    var latest = earliest;
    for (final file in appState.files) {
      final date = file.effectiveDate;
      if (date.isBefore(earliest)) earliest = date;
      if (date.isAfter(latest)) latest = date;
    }
    if (dates != null) {
      if (dates.$1.isBefore(earliest)) earliest = dates.$1;
      if (dates.$2.isAfter(latest)) latest = dates.$2;
    }
    final chosen = await showDateRangePicker(
      context: context,
      firstDate: DateTime(earliest.year),
      lastDate: DateTime(latest.year, 12, 31),
      initialDateRange: dates == null ? null : DateTimeRange(start: dates.$1, end: dates.$2),
      helpText: '按日期筛选图库',
      saveText: '应用筛选',
    );
    if (mounted && chosen != null && libraryRoot == appState.root) {
      appState.setPhotoDates(chosen.start, chosen.end);
    }
  }

  /// 照片页顶部：左边按类型筛（全部/照片/视频/实况，带数量），右边切视图（平铺/按天）。
  Widget _photosToolbar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = appState;
    final dates = state.photoDates;
    final filters = {
      'all': '全部 ${fmt(state.files.length)}',
      'image': '照片 ${fmt(state.imageCount)}',
      'video': '视频 ${fmt(state.videoCount)}',
      'motion': '实况 ${fmt(state.motionCount)}',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final filter in filters.entries)
            ChoiceChip(
              label: Text(filter.value),
              selected: state.photoKind == filter.key,
              onSelected: (_) => state.setPhotoKind(filter.key),
              visualDensity: VisualDensity.compact,
              showCheckmark: false,
              side: BorderSide.none,
              backgroundColor: scheme.surfaceContainerLow,
              selectedColor: scheme.primary,
              labelStyle: TextStyle(fontSize: 13, color: state.photoKind == filter.key ? scheme.onPrimary : scheme.onSurfaceVariant),
            ),
          PopupMenuButton<LibraryFilter>(
            tooltip: '更多筛选',
            icon: Icon(Icons.tune_rounded, color: state.filters.isEmpty ? null : scheme.primary),
            onSelected: state.toggleFilter,
            itemBuilder: (_) => [
              for (final filter in LibraryFilter.values)
                CheckedPopupMenuItem(value: filter, checked: state.filters.contains(filter), child: Text(filter.label)),
            ],
          ),
          for (final filter in state.filters)
            InputChip(label: Text(filter.label), onDeleted: () => state.toggleFilter(filter),
              deleteButtonTooltipMessage: '移除${filter.label}', visualDensity: VisualDensity.compact),
          if (state.filters.isNotEmpty || dates != null || state.photoKind != 'all')
            TextButton(onPressed: () {
              _clearSearch();
              state.resetPhotoFilters();
            }, child: const Text('清除全部条件')),
          if (dates == null)
            OutlinedButton.icon(
              onPressed: state.files.isEmpty ? null : () => _pickPhotoDates(context),
              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
              icon: const Icon(Icons.date_range_rounded, size: 16),
              label: const Text('日期范围'),
            )
          else
            InputChip(
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.date_range_rounded, size: 16),
              label: Text('${dates.$1.year}/${dates.$1.month}/${dates.$1.day} – ${dates.$2.year}/${dates.$2.month}/${dates.$2.day}'),
              onPressed: () => _pickPhotoDates(context),
              onDeleted: () => state.setPhotoDates(null, null),
              deleteButtonTooltipMessage: '清除日期筛选',
            ),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: true, icon: Icon(Icons.calendar_view_day_rounded, size: 16), label: Text('按天')),
              ButtonSegment(value: false, icon: Icon(Icons.grid_view_rounded, size: 16), label: Text('平铺')),
            ],
            selected: {state.byDay},
            onSelectionChanged: (v) => state.setByDay(v.first),
          ),
          PopupMenuButton<double>(
            tooltip: '缩略图大小',
            initialValue: state.thumbnailExtent,
            onSelected: state.setThumbnailExtent,
            icon: const Icon(Icons.photo_size_select_large_rounded, size: 19),
            itemBuilder: (_) => [
              for (final option in const {120: '紧凑', 180: '适中', 260: '大图'}.entries)
                CheckedPopupMenuItem(value: option.key.toDouble(), checked: option.key == state.thumbnailExtent, child: Text(option.value)),
            ],
          ),
          if (state.byDay && state.visible.isNotEmpty)
            ValueListenableBuilder<DateTime?>(
              valueListenable: _currentDay,
              builder: (context, d, _) => Tooltip(
                message: '打开日历，直接跳到某一天',
                child: OutlinedButton.icon(
                  key: const ValueKey('date-pill'),
                  onPressed: () => _daysKey.currentState?.pickDate(),
                  style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                  icon: const Icon(Icons.event_outlined, size: 16),
                  label: Text(d == null ? '跳到日期' : '${d.year}年${d.month}月${d.day}日'),
                ),
              ),
            ),
          if (state.photoKind == 'motion' && state.motionCount > 0)
            Text('安卓 ${fmt(state.motionAndroidCount)} · 苹果 ${fmt(state.motionIosCount)}',
                style: TextStyle(color: scheme.outline, fontSize: 12)),
        ],
      ),
    );
  }

}

// ---------------------------------------------------------------- 启动页

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const FishCurrent(width: 292),
          const SizedBox(height: 14),
          Text(appName, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          Text('正在打开索引…', style: TextStyle(color: scheme.outline, fontSize: 14)),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- 首次使用

class _Welcome extends StatefulWidget {
  const _Welcome();

  @override
  State<_Welcome> createState() => _WelcomeState();
}

Future<void> _chooseFolder(BuildContext context, TextEditingController controller) async {
  try {
    final path = await const MethodChannel('photo_index/folders').invokeMethod<String>('choose');
    if (context.mounted && path != null) controller.text = path;
  } on Exception {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('无法打开文件夹选择器，请直接粘贴路径')));
    }
  }
}

class _WelcomeState extends State<_Welcome> {
  late final _controller = TextEditingController(text: appState.root);
  bool _checking = false;
  String _hint = '';

  Future<void> _browse() async {
    final previous = _controller.text;
    await _chooseFolder(context, _controller);
    if (mounted && previous != _controller.text) setState(() => _hint = '');
  }

  Future<void> _start() async {
    if (_checking || jobs[JobKind.scan].isRunning) return;
    final path = _controller.text.trim();
    setState(() { _checking = true; _hint = ''; });
    try {
      if (path.isEmpty || !await Directory(path).exists()) {
        _hint = path.isEmpty ? '请先选择照片所在的文件夹' : '找不到这个文件夹，请检查路径';
        return;
      }
      if (!mounted) return;
      await appState.setRoot(path);
      await jobs.start(JobKind.scan);
      if (jobs[JobKind.scan].state == JobState.done && appState.files.isEmpty) {
        _hint = '未找到照片或视频，请检查读取权限或换一个文件夹';
      }
    } on FileSystemException {
      _hint = '无法读取文件夹或保存索引，请检查权限和磁盘空间后重试';
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final job = jobs[JobKind.scan];
    final message = _hint.isNotEmpty ? _hint : job.state == JobState.error ? '扫描失败，请检查文件夹读取权限后重试' : '';
    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
          width: 560,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.55)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 32, offset: const Offset(0, 10))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Stack(children: [
            SeaBanner(),
            Positioned(top: 4, right: 4, child: _ThemeSwitch()),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 24, 32, 22),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(job.isBusy ? (job.isRunning ? '正在整理你的相册' : '扫描已暂停') : '从一个照片文件夹开始', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(
                  '自动整理子文件夹里的照片和视频，按日期浏览，也能按人物或图中文字查找。',
                  style: TextStyle(color: scheme.outline, fontSize: 15, height: 1.5)),
              const SizedBox(height: 24),
              ListenableBuilder(
                listenable: job,
                builder: (context, _) => job.isBusy
                    ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(job.note, style: const TextStyle(fontSize: 14)),
                        const SizedBox(height: 10),
                        ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: job.isRunning && job.total == 0 ? null : job.progress, minHeight: 6)),
                        const SizedBox(height: 8),
                        if (job.total > 0) Text('已扫描 ${fmt(job.done)} / ${fmt(job.total)} 项', style: TextStyle(color: scheme.outline, fontSize: 13)),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: job.isRunning
                              ? TextButton.icon(onPressed: job.stopRequested ? null : () => jobs.pause(JobKind.scan), icon: const Icon(Icons.pause_rounded, size: 18), label: const Text('暂停'))
                              : FilledButton.icon(onPressed: () => jobs.start(JobKind.scan), icon: const Icon(Icons.play_arrow_rounded, size: 18), label: const Text('继续扫描')),
                        ),
                      ])
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        TextField(
                          controller: _controller,
                          enabled: !_checking,
                          onSubmitted: (_) => _start(),
                          onChanged: (_) => setState(() => _hint = ''),
                          decoration: InputDecoration(
                            labelText: '照片所在的文件夹',
                            hintText: '选择文件夹或粘贴路径',
                            suffixIcon: TextButton(
                              onPressed: _checking ? null : _browse,
                              child: const Text('浏览…'),
                            ),
                            prefixIcon: const Icon(Icons.folder_open_rounded),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                        if (message.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(message, style: TextStyle(color: scheme.error, fontSize: 13))),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _checking ? null : _controller.text.trim().isEmpty ? _browse : _start,
                          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 16)),
                          icon: Icon(_controller.text.trim().isEmpty ? Icons.folder_open_rounded : Icons.search_rounded),
                          label: Text(_controller.text.trim().isEmpty ? '选择照片文件夹' : '开始扫描', style: const TextStyle(fontSize: 16)),
                        ),
                      ]),
              ),
              const SizedBox(height: 18),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.lock_outline_rounded, size: 15, color: scheme.outline),
                const SizedBox(width: 6),
                Text('仅在本机建立索引，不上传、不修改原图', style: TextStyle(color: scheme.outline, fontSize: 13)),
              ]),
            ]),
          ),
          ]),
        ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 侧栏

class _Sidebar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 用 ocrCount（settings 里记的数），这样没进过「图中文字」也有徽标
    final withText = appState.ocrCount;
    Widget item(Section section, IconData icon, String label, String? badge) {
      final selected = appState.section == section;
      final job = switch (section) {
        Section.people => jobs[JobKind.face],
        Section.similar => jobs[JobKind.similarity],
        Section.text => jobs[JobKind.ocr],
        Section.export => jobs[JobKind.export],
        Section.lab => null,
        Section.tasks => null,
        _ => null,
      };
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        // ListTile 的水波纹要画在最近的 Material 上；侧栏外层是带底色的 Container，
        // 中间没有 Material 会看不到选中/点击反馈（debug 下还会抛断言）。
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
          dense: true,
          selected: selected,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          horizontalTitleGap: 10,
          minLeadingWidth: 22,
          selectedTileColor: scheme.primaryContainer,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          leading: Icon(icon, size: 20, color: selected ? scheme.primary : scheme.onSurfaceVariant),
          title: Text(label, style: TextStyle(fontSize: 14, fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
          trailing: job?.isRunning == true
              ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2))
              : job?.state == JobState.paused
                  ? Tooltip(message: '已暂停', child: Icon(Icons.pause_circle_rounded, size: 15, color: scheme.outline))
                  : job?.state == JobState.error
                      ? Tooltip(message: '出错了，到任务中心重试', child: Icon(Icons.error_outline_rounded, size: 15, color: scheme.error))
                      : (badge == null ? null : Text(badge, style: TextStyle(color: scheme.outline, fontSize: 12))),
          onTap: () => appState.goTo(section),
          ),
        ),
      );
    }

    Widget header(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(26, 18, 20, 4),
          child: Text(text, style: TextStyle(color: scheme.outline, fontSize: 12, fontWeight: FontWeight.w600)),
        );

    return Container(
      width: 196,
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, border: Border(right: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45)))),
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 18, 10, 0),
            child: Row(children: [
              const FishMark(42),
              const SizedBox(width: 9),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                FittedBox(fit: BoxFit.scaleDown, child: Text(appName, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                const SizedBox(height: 3),
                Text('CAIYU  /  PHOTOS', style: TextStyle(fontSize: 9, letterSpacing: 1.4, fontWeight: FontWeight.w600, color: scheme.primary)),
              ])),
            ]),
          ),
          const FishCurrent(ripplesOnly: true),
          Expanded(
            child: ListView(padding: const EdgeInsets.only(bottom: 12), children: [
              // 「照片 / 按天 / 实况」合并成一个「照片」页，里面的按钮区分类型和视图
              item(Section.photos, Icons.grid_view_rounded, '照片', fmt(appState.files.length)),
              header('智能整理'),
              item(Section.people, Icons.face_rounded, '人物', null),
              item(Section.similar, Icons.photo_library_outlined, '相似', null),
              item(Section.text, Icons.text_fields_rounded, '图中文字', withText > 0 ? fmt(withText) : null),
              header('工具'),
              item(Section.export, Icons.cloud_upload_outlined, '导出与备份', null),
              item(Section.lab, Icons.science_rounded, '实况互转', null),
              const Divider(indent: 20, endIndent: 20, height: 24),
              item(Section.tasks, Icons.pending_actions_rounded, '任务', jobs.anyRunning ? '${jobs.all.where((job) => job.isRunning).length}' : null),
            ]),
          ),
          ListenableBuilder(listenable: jobs, builder: (context, child) {
            final current = jobs.all.where((job) => job.isRunning).firstOrNull ??
                jobs.all.where((job) => job.state == JobState.paused).firstOrNull;
            if (current == null || appState.section == Section.tasks) return const SizedBox.shrink();
            final paused = !current.isRunning;
            return Container(
              margin: const EdgeInsets.fromLTRB(10, 4, 10, 12),
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 12),
              decoration: BoxDecoration(color: scheme.surfaceContainerLowest, borderRadius: BorderRadius.circular(16)),
              child: Column(children: [
                Row(children: [
                  Expanded(child: InkWell(onTap: () => appState.goTo(Section.tasks), child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(current.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(paused ? '已暂停' : current.stopRequested ? '正在暂停…' : current.total > 0 ? '${current.done} / ${current.total}' : '准备中…', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    ]))),
                  IconButton(tooltip: paused ? '继续任务' : '暂停任务',
                    onPressed: paused ? () => jobs.start(current.kind) : current.stopRequested ? null : () => jobs.pause(current.kind),
                    icon: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, color: scheme.primary)),
                ]),
                LinearProgressIndicator(value: !paused && current.total == 0 ? null : current.progress),
              ]),
            );
          }),
          const Divider(height: 1),
          Row(children: [
            Expanded(child: item(Section.settings, Icons.settings_outlined, '设置', null)),
            const _ThemeSwitch(),
            const SizedBox(width: 8),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
            child: Row(children: [
              Icon(Icons.folder_open_rounded, size: 16, color: scheme.outline),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  appState.root.isEmpty ? '未选择文件夹' : appState.root.split('/').last,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: scheme.outline, fontSize: 12),
                ),
              ),
              IconButton(
                tooltip: '更换照片文件夹',
                visualDensity: VisualDensity.compact,
                onPressed: () => _changeFolder(context),
                icon: Icon(Icons.more_horiz_rounded, size: 18, color: scheme.outline),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Future<void> _changeFolder(BuildContext context) async {
    final controller = TextEditingController(text: appState.root);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('照片所在的文件夹'),
        content: TextField(controller: controller, autofocus: true,
          onSubmitted: (path) => Navigator.pop(ctx, path),
          decoration: InputDecoration(hintText: '选择文件夹或粘贴路径',
            suffixIcon: TextButton(onPressed: () => _chooseFolder(ctx, controller), child: const Text('浏览…')))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('扫描')),
        ],
      ),
    );
    final path = result?.trim() ?? '';
    if (path.isEmpty || !context.mounted) return;
    if (!Directory(path).existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('找不到文件夹：$path'), behavior: SnackBarBehavior.floating));
      return;
    }
    await appState.setRoot(path);
    await jobs.start(JobKind.scan);
  }
}

// ---------------------------------------------------------------- 顶栏

class _Header extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  const _Header({required this.controller, required this.focus, required this.onChanged, required this.onClear});

  /// 相似页的顶部计数：选了某张照片显示相似张数，否则显示重复/连拍组数。
  String _similarCountText() {
    final t = appState.similarTarget;
    if (t != null) {
      final f = appState.byPath(t);
      if (f != null) return '与这张相似 ${fmt(appState.similarTo(f).length)} 张';
    }
    final n = appState.duplicateGroups.length;
    return n == 0 ? '还没有结果' : '${fmt(n)} 组重复和连拍';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final titles = {
      Section.photos: '照片',
      Section.people: '人物',
      Section.similar: '相似照片',
      Section.text: '图中文字',
      Section.export: '导出与备份',
      Section.lab: '实验室',
      Section.tasks: '任务',
      Section.settings: '设置',
    };
    final searchable = const [Section.photos, Section.text].contains(appState.section);

    Widget _ellipsis(String text, Color color, double size) => Text(text,
        style: TextStyle(color: color, fontSize: size), maxLines: 1, overflow: TextOverflow.ellipsis);
    return LayoutBuilder(builder: (context, constraints) {
    final compact = searchable && constraints.maxWidth < 550;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Row(children: [
        // 标题 + 计数占左边的弹性区域：窗口窄时省略，而不是把搜索框挤出去
        if (!compact) Expanded(
          child: Row(children: [
            Text(titles[appState.section]!, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(width: 14),
            if (appState.section == Section.people)
              Flexible(
                  child: _ellipsis('${fmt(appState.clusters.length)} 位人物', scheme.outline, 13))
            else if (appState.section == Section.similar)
              Flexible(child: _ellipsis(_similarCountText(), scheme.outline, 13))
            else if (appState.section == Section.photos)
              Flexible(child: _ellipsis('${fmt(appState.visible.length)} 项', scheme.outline, 13))
            else if (!const [Section.tasks, Section.settings, Section.lab, Section.export].contains(appState.section))
              Flexible(child: _ellipsis('${fmt(appState.visible.length)} 张', scheme.outline, 13)),
          ]),
        ),
        if (!compact) const SizedBox(width: 12),
        if (searchable) SizedBox(
            width: compact ? constraints.maxWidth - 40 : 300,
            child: CallbackShortcuts(bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () {
                if (controller.text.isEmpty) { focus.unfocus(); } else { onClear(); }
              },
            }, child: TextField(
              controller: controller,
              focusNode: focus,
              onChanged: onChanged,
              decoration: InputDecoration(
                isDense: true,
                hintText: appState.section == Section.text ? '搜索图片中的文字' : '文件名、设备或 "完整短语"',
                prefixIcon: const Tooltip(message: '搜索（⌘F）· 空格分隔多个关键词', child: Icon(Icons.search_rounded, size: 20)),
                suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (appState.section == Section.photos) IconButton(
                    tooltip: appState.searchInImageText ? '不再搜索图中文字' : '同时搜索图片里的文字',
                    isSelected: appState.searchInImageText,
                    onPressed: () => appState.searchInImageText = !appState.searchInImageText,
                    icon: const Icon(Icons.text_fields_rounded, size: 18),
                  ),
                  ValueListenableBuilder<TextEditingValue>(valueListenable: controller, builder: (_, value, _) => value.text.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(tooltip: '清除搜索', onPressed: onClear, icon: const Icon(Icons.close_rounded, size: 18))),
                ]),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                filled: true,
                fillColor: scheme.surfaceContainerHigh,
              ),
            )),
          ),
      ]),
    );
    });
  }
}

// ---------------------------------------------------------------- 任务中心

class _TasksView extends StatefulWidget {
  const _TasksView();

  @override
  State<_TasksView> createState() => _TasksViewState();
}

class _TasksViewState extends State<_TasksView> {
  Timer? _timer;
  int _rss = 0;

  @override
  void initState() {
    super.initState();
    _rss = ProcessInfo.currentRss;
    // 每 2 秒刷新一次内存占用和速度
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) setState(() => _rss = ProcessInfo.currentRss);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final icons = {
      JobKind.scan: Icons.folder_open_rounded,
      JobKind.face: Icons.face_rounded,
      JobKind.similarity: Icons.photo_library_outlined,
      JobKind.ocr: Icons.text_fields_rounded,
      JobKind.thumbs: Icons.photo_size_select_large_rounded,
      JobKind.export: Icons.drive_folder_upload_outlined,
    };
    return ListenableBuilder(listenable: jobs, builder: (context, child) {
    final running = JobKind.values.where((k) => jobs[k].isRunning).toList();
    // 正在处理的那张图：取第一个有“当前文件”的运行中任务
    final active = running.where((k) => jobs[k].current != null).toList();
    final speed = running.fold<double>(0, (s, k) => s + (jobs[k].rate ?? 0));

    return ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          Row(children: [
            Expanded(
              child: Text('${running.length} 项进行中  ·  ${jobs.all.where((job) => job.state == JobState.paused).length} 项已暂停',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ),
            if (running.isNotEmpty) ...[
              const SizedBox(width: 12),
              Text('内存 ${fmtBytes(_rss)}', style: TextStyle(color: scheme.outline, fontSize: 13)),
            ],
            const SizedBox(width: 12),
            ListenableBuilder(
              listenable: jobs[JobKind.scan],
              builder: (_, _) => TextButton.icon(
                onPressed: jobs[JobKind.scan].isRunning ? null : appState.checkForNewPhotos,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(jobs[JobKind.scan].isRunning ? '正在检查…' : '检查新增照片'),
              ),
            ),
          ]),
          // 开关单独一行，放在说明文字下面，避免挤在一行里互相遮挡
          Row(children: [
            SizedBox(
              height: 32,
              child: Switch(
                value: appState.autoAnalyze,
                activeTrackColor: scheme.primary,
                onChanged: appState.setAutoAnalyze,
              ),
            ),
            const SizedBox(width: 6),
            Text('扫描后自动开始分析', style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          ]),
          if (running.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: running.any((kind) => !jobs[kind].stopRequested) ? jobs.pauseAll : null,
                icon: const Icon(Icons.pause_rounded, size: 18),
                label: const Text('暂停所有索引与导出任务'),
              ),
            ),

          // 正在处理：让用户看到软件此刻在做什么，而不是只看到一个进度条
          if (running.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final k in active.take(1))
              _LiveCard(job: jobs[k], speed: speed, icon: icons[k]!),
          ],

          const SizedBox(height: 12),
          for (final kind in JobKind.values)
            ListenableBuilder(
              listenable: jobs[kind],
              builder: (context, _) {
                final job = jobs[kind];
                final isRunning = job.isRunning;
                final paused = job.state == JobState.paused;
                final done = job.state == JobState.done;
                final errored = job.state == JobState.error;
                final idle = job.state == JobState.idle;
                final remaining = job.remaining;
                final rate = job.rate;
                final elapsed = job.elapsed;
                final stats = <String>[
                  // 增量检查只处理变动的文件，完成后显示总数而不是“3778 / 18893”这种像没做完的样子
                  if (job.total > 0 && done && job.done != job.total) '${fmt(job.total)} 张',
                  if (job.total > 0 && (isRunning || paused || (done && job.done == job.total)))
                    '${fmt(job.done)} / ${fmt(job.total)}',
                  if (rate != null) '${rate.toStringAsFixed(rate >= 10 ? 0 : 1)} 张/秒',
                  if (remaining != null) '剩余约 ${Job.formatDuration(remaining)}',
                  if (isRunning && elapsed != null && elapsed.inSeconds >= 1) '已用 ${Job.formatDuration(elapsed)}',
                  // 实时占用：让用户知道现在到底吃多少 CPU / 内存
                  if (isRunning && job.usageText.isNotEmpty) job.usageText,
                ];
                return Container(
                  // 给每张任务卡一个稳定 key，方便自动化逐卡点验（不影响界面）
                  key: ValueKey('jobcard-${kind.name}'),
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(color: scheme.surfaceContainerLowest, borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: (isRunning ? scheme.primary : errored ? scheme.error : scheme.outlineVariant).withValues(alpha: 0.55))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      SizedBox(
                        width: 46,
                        height: 46,
                        child: isRunning
                            ? CircularProgressIndicator(value: job.progress, strokeWidth: 4, backgroundColor: scheme.surfaceContainerHighest)
                            : Container(
                                decoration: BoxDecoration(
                                  color: done
                                      ? scheme.primaryContainer
                                      : paused
                                          ? scheme.tertiaryContainer
                                          : scheme.surfaceContainerHighest,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(done ? Icons.check_rounded : icons[kind], color: done ? scheme.onPrimaryContainer : scheme.onSurfaceVariant),
                              ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Text(job.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                            const SizedBox(width: 10),
                            // 进度/速度/剩余时间拼起来很长，窄窗口下会把这一行撑爆（右侧被截掉），
                            // 所以要占满剩余宽度并省略，而不是让它自由撑开。
                            if (stats.isNotEmpty)
                              Expanded(
                                child: Text(stats.join('  ·  '),
                                    style: TextStyle(color: scheme.outline, fontSize: 13),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                              ),
                          ]),
                          const SizedBox(height: 4),
                          Text(job.note.isNotEmpty ? job.note : job.summary,
                              style: TextStyle(color: errored ? scheme.error : scheme.outline, fontSize: 13)),
                        ]),
                      ),
                      const SizedBox(width: 12),
                      if (isRunning)
                        OutlinedButton.icon(onPressed: job.stopRequested ? null : () => jobs.pause(kind), icon: const Icon(Icons.pause_rounded, size: 18), label: Text(job.stopRequested ? '正在暂停' : '暂停'))
                      else if (errored)
                        FilledButton.icon(onPressed: () => jobs.start(kind), icon: const Icon(Icons.refresh_rounded, size: 18), label: const Text('重试'))
                      else if (paused)
                        FilledButton.icon(onPressed: () => jobs.start(kind), icon: const Icon(Icons.play_arrow_rounded, size: 18), label: const Text('继续'))
                      else if (idle)
                        FilledButton.tonal(onPressed: () => jobs.start(kind), child: const Text('开始'))
                      else if (done)
                        TextButton(onPressed: () => jobs.start(kind), child: const Text('重新运行')),
                    ]),
                    if ((isRunning || paused) && job.total > 0) ...[
                      const SizedBox(height: 14),
                      ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: job.progress, minHeight: 6)),
                    ],
                    if (isRunning && job.current != null) ...[
                      const SizedBox(height: 12),
                      Row(children: [
                        _MiniThumb(path: job.current!),
                        const SizedBox(width: 10),
                        Expanded(child: Text(job.current!.split('/').last, style: TextStyle(color: scheme.outline, fontSize: 12), overflow: TextOverflow.ellipsis)),
                      ]),
                    ],
                    if (job.recent.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final r in job.recent)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(8)),
                            child: Text(r, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                          ),
                      ]),
                    ],
                  ]),
                );
              },
            ),
        ],
      );
    });
  }
}

/// 正在处理的缩略图
class _MiniThumb extends StatelessWidget {
  final String path;
  const _MiniThumb({required this.path});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 44,
        height: 44,
        child: Image.file(File(path), fit: BoxFit.cover, cacheWidth: 88,
            errorBuilder: (_, _, _) => ColoredBox(color: scheme.surfaceContainerHighest, child: Icon(Icons.image_not_supported_outlined, size: 18, color: scheme.outline))),
      ),
    );
  }
}

/// 顶部“正在处理”卡片：当前照片、总速度、内存
class _LiveCard extends StatelessWidget {
  final Job job;
  final double speed;
  final IconData icon;
  const _LiveCard({required this.job, required this.speed, required this.icon});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final path = job.current;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [scheme.primaryContainer, scheme.tertiaryContainer], begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(children: [
        if (path != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 96,
              height: 96,
              child: Image.file(File(path), fit: BoxFit.cover, cacheWidth: 192,
                  errorBuilder: (_, _, _) => ColoredBox(color: scheme.surfaceContainerHighest, child: Icon(Icons.image_not_supported_outlined, color: scheme.outline))),
            ),
          ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 18, color: scheme.onPrimaryContainer),
              const SizedBox(width: 8),
              Text(job.title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer)),
              const Spacer(),
              if (job.total > 0)
                Text('${(job.progress * 100).round()}%', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer)),
            ]),
            const SizedBox(height: 6),
            Text(path == null ? job.note : path.split('/').last,
                style: TextStyle(fontSize: 13, color: scheme.onPrimaryContainer.withValues(alpha: 0.8)),
                maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 10),
            Row(children: [
              if (speed > 0) _pill(context, '${speed.toStringAsFixed(speed >= 10 ? 0 : 1)} 张/秒'),
              if (job.remaining != null) _pill(context, '剩余约 ${Job.formatDuration(job.remaining!)}'),
              if (job.total > 0) _pill(context, '${fmt(job.done)} / ${fmt(job.total)}'),
            ]),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: job.progress, minHeight: 6, color: scheme.primary, backgroundColor: scheme.surfaceContainerHighest),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _pill(BuildContext context, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: scheme.surface.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: TextStyle(fontSize: 12, color: scheme.onSurface)),
      ),
    );
  }
}

// ---------------------------------------------------------------- 右侧信息面板

/// 视频时长（信息面板用中文说法，网格里用 0:12 这种紧凑写法）
String _videoDurationText(int ms) {
  final total = (ms / 1000).round();
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final sec = total % 60;
  return h > 0 ? '$h 小时 $m 分 $sec 秒' : (m > 0 ? '$m 分 $sec 秒' : '$sec 秒');
}

class _Inspector extends StatelessWidget {
  final void Function(MediaFile) onOpen;
  final void Function(MediaFile) onPlayMotion;
  final void Function(String) onToast;
  const _Inspector({required this.onOpen, required this.onPlayMotion, required this.onToast});

  @override
  Widget build(BuildContext context) {
    final item = appState.byPath(appState.selectedPath!);
    if (item == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    Widget row(String label, String value, {String? hint}) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(color: scheme.outline, fontSize: 12)),
            const SizedBox(height: 2),
            Text(value.isEmpty ? '—' : value, style: const TextStyle(fontSize: 14)),
            if (hint != null) Text(hint, style: TextStyle(color: scheme.outline, fontSize: 11)),
          ]),
        );
    final sourceName = switch (item.dateSource) { 'exif' => '拍摄信息', 'filename' => '文件名', _ => '文件修改时间' };
    final text = appState.ocr[item.fullPath] ?? '';
    final similarityReady = appState.jobs[JobKind.similarity].state == JobState.done;

    return Container(
      width: 300,
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, border: Border(left: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)))),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(item.isVideo ? '视频信息' : '照片信息', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const Spacer(),
            IconButton(tooltip: '关闭', visualDensity: VisualDensity.compact, onPressed: () => appState.select(null), icon: const Icon(Icons.close_rounded, size: 18)),
          ]),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: GestureDetector(
              onTap: () => onOpen(item),
              child: AspectRatio(
                aspectRatio: 4 / 3,
                child: item.isVideo
                    ? const ColoredBox(color: Colors.black26, child: Icon(Icons.play_arrow_rounded, size: 48))
                    : Image.file(File(AppState.thumbOf(item.fullPath) ?? item.fullPath), fit: BoxFit.contain, cacheWidth: 480,
                        errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black12, child: Icon(Icons.broken_image_outlined, size: 48))),
              ),
            ),
          ),
          const SizedBox(height: 16),
          SelectionArea(
            child: Text(item.name, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(onPressed: () => onOpen(item), icon: const Icon(Icons.fullscreen_rounded, size: 18), label: const Text('预览')),
            OutlinedButton.icon(
              onPressed: () => Process.run('open', ['-R', item.fullPath]),
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('访达中显示'),
            ),
          ]),
          const Divider(height: 28),
          row('时间', dayTitle(item.effectiveDate)),
          row('时间来源', sourceName),
          if (item.make != null || item.model != null)
            row('设备', '${item.make ?? ''} ${item.model ?? ''}'.trim(), hint: item.lens ?? ''),
          if (item.fNumber != null || item.exposureSec != null || item.iso != null || item.focalMm != null)
            row('拍摄参数', [
              if (item.focalMm != null) '${item.focalMm!.toStringAsFixed(item.focalMm! < 10 ? 1 : 0)}mm',
              if (item.fNumber != null) 'f/${item.fNumber!.toStringAsFixed(item.fNumber! < 10 ? 1 : 0)}',
              if (item.exposureSec != null)
                item.exposureSec! >= 1 ? '${item.exposureSec!.toStringAsFixed(1)}s' : '1/${(1 / item.exposureSec!).round()}s',
              if (item.iso != null) 'ISO ${item.iso}',
            ].join('  ·  ')),
          if (item.width > 0) row('尺寸', '${item.width} × ${item.height}'),
          if (item.isVideo && AppState.durationOf(item.fullPath) != null)
            row('时长', _videoDurationText(AppState.durationOf(item.fullPath)!)),
          row('占用磁盘', item.sizeText),
          if (item.width > 0)
            row('解码后内存', fmtBytes(item.width * item.height * 4),
                hint: '按 8 位色深估算：编辑或预览时要占用这么多内存'),
          row('格式', '${item.suffix.replaceFirst('.', '').toUpperCase()}${item.isVideo ? ' 视频' : ''}'),
          if (item.isMotion) ...[
            row('实况', '${item.motionPlatform == 'iOS' ? '苹果实况' : '安卓实况'}（${item.motionVendor}）'),
            FilledButton.tonalIcon(onPressed: () => onPlayMotion(item), icon: const Icon(Icons.play_arrow_rounded, size: 18), label: const Text('播放实况视频')),
            const SizedBox(height: 12),
          ],
          if (item.gpsLat != null && item.gpsLon != null) ...[
            Row(children: [
              Text('拍摄地点', style: TextStyle(color: scheme.outline, fontSize: 12)),
              const SizedBox(width: 6),
              Expanded(child: Text('${item.gpsLat!.toStringAsFixed(4)}, ${item.gpsLon!.toStringAsFixed(4)}',
                  style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
              TextButton.icon(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: () => Process.run('open', ['https://maps.apple.com/?ll=${item.gpsLat},${item.gpsLon}&q=${item.gpsLat},${item.gpsLon}']),
                icon: const Icon(Icons.place_outlined, size: 15),
                label: const Text('在「地图」中查看', style: TextStyle(fontSize: 12)),
              ),
            ]),
            const SizedBox(height: 8),
          ],
          const Divider(),
          Row(children: [
            Text('文件位置', style: TextStyle(color: scheme.outline, fontSize: 12)),
            const Spacer(),
            IconButton(
              tooltip: '复制完整路径',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                Clipboard.setData(ClipboardData(text: item.fullPath));
                onToast('已复制文件路径');
              },
              icon: const Icon(Icons.copy_rounded, size: 15),
            ),
          ]),
          SelectionArea(
            child: Text(item.fullPath, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, height: 1.4)),
          ),
          const SizedBox(height: 12),
          if (text.isNotEmpty) ...[
            const Divider(),
            Row(children: [
              Expanded(child: Text('图中的文字', style: TextStyle(color: scheme.outline, fontSize: 12))),
              IconButton(tooltip: '复制图中文字', icon: const Icon(Icons.copy_rounded, size: 16), onPressed: () async {
                await Clipboard.setData(ClipboardData(text: text));
                if (context.mounted) onToast('已复制图中文字');
              }),
            ]),
            const SizedBox(height: 4),
            SelectionArea(
              child: Text(text, style: const TextStyle(fontSize: 13), maxLines: 12),
            ),
          ],
          const Divider(),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              onPressed: similarityReady ? () { appState.goTo(Section.similar); appState.similarTarget = item.fullPath; } : null,
              icon: const Icon(Icons.image_search_rounded, size: 18),
              label: Text(similarityReady ? '找相似' : '找相似（需先计算）'),
            ),
            OutlinedButton.icon(
              onPressed: () => Process.run('open', [item.fullPath]),
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: const Text('用系统应用打开'),
            ),
          ]),
          const SizedBox(height: 12),
          Text('原图只读取，不会被修改。', style: TextStyle(color: scheme.outline, fontSize: 12)),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------ 首次启动：准备工作

class _SetupResult {
  final List<JobKind> kinds;
  final bool noRemind;
  const _SetupResult(this.kinds, this.noRemind);
}

/// 第一次打开（索引已经有了、准备任务都还没做）时问一句：
/// 这些很吃 CPU 的活要不要在后台跑。默认一个都不勾，不选就什么都不做。
class _SetupDialog extends StatefulWidget {
  const _SetupDialog({required this.pending});

  final List<JobKind> pending;

  @override
  State<_SetupDialog> createState() => _SetupDialogState();
}

class _SetupDialogState extends State<_SetupDialog> {
  final Set<JobKind> picked = {};
  bool noRemind = false;

  static const _title = {
    JobKind.thumbs: '缩略图缓存',
    JobKind.face: '人脸分析',
    JobKind.similarity: '相似度计算',
    JobKind.ocr: '图中文字识别',
  };

  static const _why = {
    JobKind.thumbs: '为每张照片生成小图，浏览滚动更顺；全库约 750 MB',
    JobKind.face: '找出照片里的人并按人物分组；全库约 20 分钟，最耗 CPU',
    JobKind.similarity: '算特征，用来找相似图和连拍；约 1 分钟',
    JobKind.ocr: '读出截图和图片里的文字，之后能按文字搜；全库约 15 分钟，随时可以暂停',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('先做哪些准备工作？'),
      content: SizedBox(
        width: 480,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            '这些任务都很吃 CPU，默认全部关闭，什么都不做也能正常浏览照片。'
            '勾选的会在后台按顺序跑（不会同时抢 CPU），进度在「任务」页，随时能暂停。',
            style: TextStyle(color: scheme.outline, fontSize: 12.5, height: 1.5),
          ),
          const SizedBox(height: 8),
          for (final k in widget.pending)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: picked.contains(k),
              onChanged: (v) => setState(() => v ? picked.add(k) : picked.remove(k)),
              title: Text(_title[k] ?? '', style: const TextStyle(fontSize: 14)),
              subtitle: Text(_why[k] ?? '', style: TextStyle(color: scheme.outline, fontSize: 12)),
            ),
          const Divider(height: 18),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: noRemind,
            onChanged: (v) => setState(() => noRemind = v ?? false),
            title: const Text('下次不要提醒', style: TextStyle(fontSize: 14)),
            subtitle: Text('以后打开不再问；要用时到「任务」页手动开始', style: TextStyle(color: scheme.outline, fontSize: 12)),
          ),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, _SetupResult(const [], noRemind)),
          child: const Text('先不做'),
        ),
        FilledButton(
          onPressed: picked.isEmpty
              ? null
              : () => Navigator.pop(context, _SetupResult(picked.toList(), noRemind)),
          child: Text(picked.isEmpty ? '后台开始' : '后台开始 ${picked.length} 项'),
        ),
      ],
    );
  }
}
