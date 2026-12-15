import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../brand.dart';
import 'media_api.dart';
import 'motion.dart';
import 'similar.dart';
import 'state.dart';
import 'theme.dart';

Color get _bg => cBg;
Color get _surface => cSurface;
Color get _surfaceHi => cSurfaceHi;
Color get _accent => cAccent;
Color get _textPri => cTextPri;
Color get _textSec => cTextSec;

enum MediaFilter { all, photo, video, motion }

class MobileApp extends StatelessWidget {
  const MobileApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(valueListenable: themeRev, builder: (_, _, _) => MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: _bg,
        colorScheme: seaColors(isLight ? Brightness.light : Brightness.dark),
        fontFamilyFallback: const ['Noto Sans CJK SC', 'PingFang SC'],
      ),
      home: HomePage(),
    ));
  }
}

class HomePage extends StatefulWidget {
  final MobileState? state;
  const HomePage({super.key, this.state});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final MediaApi _api = widget.state?.api ?? MediaApi();
  final _searchCtrl = TextEditingController();

  PermState _perm = const PermState();
  bool _booted = false;
  bool _loading = false;
  String? _error;
  List<MediaItem> _all = const [];

  MediaFilter _filter = MediaFilter.all;
  String? _bucket;
  String _query = '';
  bool _searching = false;
  Timer? _searchDebounce;
  Object? _filterKey;
  List<MediaItem> _filtered = const [];
  List<int> _years = const [];
  Map<DateTime, List<MediaItem>> _days = const {};

  void _updateSearch(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 150), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  bool get _hasFilters => _dayOnly != null || _bucket != null ||
      _filter != MediaFilter.all || _query.isNotEmpty;

  void _clearFilters() {
    _searchDebounce?.cancel();
    _searchCtrl.clear();
    setState(() {
      _dayOnly = null;
      _bucket = null;
      _filter = MediaFilter.all;
      _query = '';
      _searching = false;
    });
  }

  /// 手势缩放出来的列数；null = 按屏宽自动
  int? _cols;

  /// 顶栏那个网格按钮：3 → 4 → 5 → 6 → 自动，循环。
  /// 双指缩放走的是另一条路，两处改的是同一个 _cols。
  void _cycleCols() {
    final cur = _cols ?? _autoCols(context);
    final next = cur >= 6 ? null : cur + 1;
    setState(() => _cols = next);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 1),
          content: Text(next == null ? '每行张数：自动（跟屏幕宽度）' : '每行 $next 张'),
        ),
      );
  }

  int _autoCols(BuildContext context) =>
      (MediaQuery.of(context).size.width / 118).round().clamp(2, 5);

  /// 按某一天筛选（日期选择器选的）
  DateTime? _dayOnly;

  /// 捏合开始时的列数基准
  int _pinchBase = 0;

  bool _selectMode = false;
  final Map<String, MediaItem> _selected = {};
  final Map<int, GlobalKey> _yearKeys = {};

  @override
  void initState() {
    super.initState();
    final ext = widget.state;
    if (ext != null) {
      ext.addListener(_syncFromState);
      _syncFromState();
      if (!ext.booted) ext.boot();
    } else {
      _boot();
    }
  }

  int _motionRevision = -1;
  void _syncFromState() {
    final s = widget.state!;
    if (!mounted) return;
    if (_motionRevision == s.motionRevision && identical(_all, s.items) &&
        _perm == s.perm && _booted == s.booted && _loading == s.loading && _error == s.error) return;
    _motionRevision = s.motionRevision;
    setState(() {
      _perm = s.perm;
      _booted = s.booted;
      _loading = s.loading;
      _error = s.error;
      _all = s.items;
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    if (widget.state != null) widget.state!.removeListener(_syncFromState);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    final ext = widget.state;
    if (ext != null) {
      await ext.load();
      return;
    }
    setState(() => _loading = true);
    try {
      final p = await _api.permissions();
      if (!mounted) return;
      if (!p.usable) {
        setState(() {
          _perm = p;
          _loading = false;
          _booted = true;
        });
        return;
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
        _booted = true;
      });
    }
  }

  Future<void> _load() async {
    final ext = widget.state;
    if (ext != null) {
      await ext.load();
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await _api.query();
      final p = await _api.permissions();
      if (!mounted) return;
      setState(() {
        _all = items;
        _perm = p;
        _loading = false;
        _booted = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
        _booted = true;
      });
    }
  }

  Future<void> _askPermission({bool force = false}) async {
    final ext = widget.state;
    if (ext != null) {
      await ext.ask(force: force);
      return;
    }
    final p = await _api.request(force: force);
    if (!mounted) return;
    setState(() => _perm = p);
    if (p.usable) await _load();
  }

  List<MediaItem> get _visible {
    final key = (_all, _dayOnly, _filter, _bucket, _query, _motionRevision);
    if (_filterKey == key) return _filtered;
    Iterable<MediaItem> list = _all;
    if (_dayOnly != null) {
      final d0 = _dayOnly!;
      list = list.where((e) {
        final d = e.date;
        return d.year == d0.year && d.month == d0.month && d.day == d0.day;
      });
    }
    switch (_filter) {
      case MediaFilter.all:
        break;
      case MediaFilter.photo:
        list = list.where((e) => !e.isVideo);
      case MediaFilter.video:
        list = list.where((e) => e.isVideo);
      case MediaFilter.motion:
        list = list.where((e) =>
            e.isMotion ||
            (widget.state?.motionProbed.contains(e.key) ?? false));
    }
    if (_bucket != null) {
      list = list.where((e) => e.bucket == _bucket);
    }
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      list = list.where((e) => e.name.toLowerCase().contains(q));
    }
    _filtered = list.toList();
    _days = _groupByDay(_filtered);
    _years = _days.keys.map((day) => day.year).toSet().toList()
      ..sort((first, second) => second.compareTo(first));
    _filterKey = key;
    return _filtered;
  }

  void _toggleSelect(MediaItem item) {
    setState(() {
      if (_selected.containsKey(item.key)) {
        _selected.remove(item.key);
      } else {
        _selected[item.key] = item;
      }
      if (_selected.isEmpty) _selectMode = false;
    });
  }

  void _exitSelect() {
    setState(() {
      _selectMode = false;
      _selected.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_booted) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
      );
    }
    if (!_perm.usable) {
      return _PermissionScreen(onAsk: () => _askPermission());
    }
    final visible = _visible;
    final years = _years;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _TopBar(
              total: _all.length,
              filter: _filter,
              motionCount: widget.state?.motions.length ?? _all
                  .where(
                    (e) =>
                        e.isMotion ||
                        (widget.state?.motionProbed.contains(e.key) ?? false),
                  )
                  .length,
              bucket: _bucket,
              searching: _searching,
              controller: _searchCtrl,
              loading: _loading,
              onFilter: (f) => setState(() => _filter = f),
              onToggleSearch: () {
                setState(() {
                  _searching = !_searching;
                  if (!_searching) {
                    _searchDebounce?.cancel();
                    _query = '';
                    _searchCtrl.clear();
                  }
                });
              },
              onSearch: _updateSearch,
              onPickBucket: _pickBucket,
              dayOnly: _dayOnly,
              onPickDate: _pickDate,
              onClearDay: () => setState(() => _dayOnly = null),
              onCycleCols: _cycleCols,
            ),
            if (_error != null || _perm.partial)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: _error != null
                    ? _NoticeCard(
                        icon: Icons.error_outline,
                        title: '读取相册失败',
                        body: _error!,
                        action: '重试',
                        onAction: _load,
                      )
                    : _NoticeCard(
                        icon: Icons.photo_library_outlined,
                        title: '只授权了部分照片',
                        body: '系统只给了你勾选的那几张。',
                        action: '重新选择',
                        onAction: () => _askPermission(force: true),
                      ),
              ),
            Expanded(
              child: Stack(
                children: [
                  RefreshIndicator(
                    color: _accent,
                    backgroundColor: _surface,
                    onRefresh: _load,
                    child: LayoutBuilder(
                      builder: (context, c) {
                        final sidePad = c.maxWidth > 1280
                            ? (c.maxWidth - 1280) / 2
                            : 0.0;
                        final auto = (c.maxWidth / 106).floor().clamp(2, 10);
                        final cols = (_cols ?? auto).clamp(2, 8);
                        return GestureDetector(
                          onScaleStart: (_) {
                            _pinchBase = cols;
                          },
                          onScaleUpdate: (d) {
                            if (d.pointerCount < 2) return;
                            // 双指张开 = 看大图（列少），捏合 = 看更多（列多）
                            final next = (_pinchBase / d.scale).round().clamp(
                              2,
                              8,
                            );
                            if (next != _cols && mounted)
                              setState(() => _cols = next);
                          },
                          child: CustomScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: _buildSlivers(visible, cols, sidePad),
                          ),
                        );
                      },
                    ),
                  ),
                  if (years.length > 1)
                    Positioned(
                      right: 1,
                      top: 40,
                      bottom: 40,
                      child: _YearRail(
                        years: years,
                        onTap: (y) {
                          final ctx = _yearKeys[y]?.currentContext;
                          if (ctx != null) {
                            Scrollable.ensureVisible(
                              ctx,
                              duration: const Duration(milliseconds: 260),
                              curve: Curves.easeOutCubic,
                              alignment: 0,
                            );
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
            if (_selectMode)
              _SelectionBar(
                count: _selected.length,
                onCancel: _exitSelect,
                onAll: () => setState(() {
                  for (final it in visible) {
                    _selected[it.key] = it;
                  }
                }),
                onShare: () async {
                  final ok = await _api.share(_selected.values.toList());
                  if (!ok && mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(const SnackBar(content: Text('没有能接收分享的应用')));
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final first = _all.isEmpty
        ? DateTime(now.year - 5)
        : DateTime(
            _all.map((e) => e.date.year).reduce((a, b) => a < b ? a : b),
          );
    final picked = await showDatePicker(
      context: context,
      initialDate: _dayOnly ?? now,
      firstDate: first,
      lastDate: now,
      helpText: '跳到哪一天',
      cancelText: '取消',
      confirmText: '看这天',
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: ColorScheme.fromSeed(
            seedColor: _accent,
            brightness: isLight ? Brightness.light : Brightness.dark,
          ),
        ),
        child: child ?? const SizedBox.shrink(),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _dayOnly = DateTime(picked.year, picked.month, picked.day));
  }

  Future<void> _pickBucket() async {
    final counts = <String, int>{};
    for (final it in _all) {
      if (it.bucket.isEmpty) continue;
      counts[it.bucket] = (counts[it.bucket] ?? 0) + 1;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final picked = await showModalBottomSheet<String?>(
      context: context,
      backgroundColor: _surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '按相册看',
                  style: TextStyle(
                    color: _textPri,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  ListTile(
                    dense: true,
                    leading: Icon(
                      Icons.apps_rounded,
                      size: 18,
                      color: _textSec,
                    ),
                    title: Text(
                      '全部相册',
                      style: TextStyle(color: _textPri, fontSize: 14),
                    ),
                    trailing: Text(
                      '${_all.length}',
                      style: TextStyle(color: _textSec, fontSize: 12),
                    ),
                    onTap: () => Navigator.pop(context, '__all__'),
                  ),
                  for (final e in entries)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        Icons.photo_album_outlined,
                        size: 18,
                        color: _textSec,
                      ),
                      title: Text(
                        e.key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: _textPri, fontSize: 14),
                      ),
                      trailing: Text(
                        '${e.value}',
                        style: TextStyle(color: _textSec, fontSize: 12),
                      ),
                      onTap: () => Navigator.pop(context, e.key),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    setState(() => _bucket = picked == '__all__' ? null : picked);
  }

  List<Widget> _buildSlivers(
    List<MediaItem> visible,
    int cols,
    double sidePad,
  ) {
    if (visible.isEmpty) {
      if (_loading || _error != null) {
        return [const SliverToBoxAdapter(child: SizedBox(height: 40))];
      }
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.photo_outlined,
                size: 40,
                color: _textSec.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 10),
              Text(
                _hasFilters
                    ? '这里没有符合条件的内容'
                    : '这里还没有照片',
                style: TextStyle(color: _textSec, fontSize: 14),
              ),
              if (_hasFilters)
                TextButton.icon(onPressed: _clearFilters,
                    icon: const Icon(Icons.filter_alt_off_outlined),
                    label: const Text('清除筛选')),
            ],
          ),
        ),
      ];
    }

    final days = _days;
    final slivers = <Widget>[];
    int? lastYear;
    for (final entry in days.entries) {
      final y = entry.key.year;
      if (y != lastYear) {
        final gk = _yearKeys.putIfAbsent(y, () => GlobalKey());
        lastYear = y;
        slivers.add(
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16 + sidePad, 22, 16 + sidePad, 0),
              child: Text(
                '$y 年',
                key: gk,
                style: TextStyle(
                  color: _textPri,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
        );
      }
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16 + sidePad, 16, 16 + sidePad, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  _dayTitle(entry.key),
                  style: TextStyle(
                    color: _textPri,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _countText(entry.value),
                  style: TextStyle(color: _textSec, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ),
      );
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.only(left: sidePad, right: sidePad),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
            ),
            itemCount: entry.value.length,
            itemBuilder: (context, i) {
              final item = entry.value[i];
              return _Tile(
                key: ValueKey(item.key),
                item: item,
                api: _api,
                selected: _selected.containsKey(item.key),
                selectMode: _selectMode,
                motionProbed:
                    widget.state?.motionProbed.contains(item.key) ?? false,
                onTap: () {
                  if (_selectMode) {
                    _toggleSelect(item);
                  } else {
                    _openViewer(visible, visible.indexOf(item));
                  }
                },
                onLongPress: () {
                  if (!_selectMode) {
                    setState(() => _selectMode = true);
                  }
                  _toggleSelect(item);
                },
              );
            },
          ),
        ),
      );
    }
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 30)));
    return slivers;
  }

  void _openViewer(List<MediaItem> list, int index) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: true,
        transitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 160),
        pageBuilder: (_, a, __) => PhotoViewerPage(
          items: list,
          index: index,
          api: _api,
          state: widget.state,
        ),
        transitionsBuilder: (_, a, __, child) =>
            FadeTransition(opacity: a, child: child),
      ),
    );
  }

  static LinkedHashMap<DateTime, List<MediaItem>> _groupByDay(
    List<MediaItem> items,
  ) {
    final map = LinkedHashMap<DateTime, List<MediaItem>>();
    for (final it in items) {
      final d = it.date;
      map
          .putIfAbsent(DateTime(d.year, d.month, d.day), () => <MediaItem>[])
          .add(it);
    }
    return map;
  }

  static const _weekCn = ['一', '二', '三', '四', '五', '六', '日'];

  /// 今天 / 昨天 / 前天 / 本周X / 今年带周几 / 跨年带年份
  static String _dayTitle(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(d).inDays;
    if (diff == 0) return '今天';
    if (diff == 1) return '昨天';
    if (diff == 2) return '前天';
    final week = '周${_weekCn[d.weekday - 1]}';
    // 同一个自然周内（周一算起）只说周几
    final monday = today.subtract(Duration(days: today.weekday - 1));
    if (!d.isBefore(monday)) return week;
    if (d.year == now.year) return '${d.month}月${d.day}日 $week';
    return '${d.year}年${d.month}月${d.day}日 $week';
  }

  static String _countText(List<MediaItem> items) {
    final videos = items.where((e) => e.isVideo).length;
    if (videos == items.length) return '${items.length} 个视频';
    if (videos == 0) return '${items.length} 张';
    return '${items.length} 项';
  }
}

class _TopBar extends StatelessWidget {
  final int total;
  final MediaFilter filter;
  final int motionCount;
  final String? bucket;
  final bool searching;
  final TextEditingController controller;
  final bool loading;
  final ValueChanged<MediaFilter> onFilter;
  final VoidCallback onToggleSearch;
  final ValueChanged<String> onSearch;
  final VoidCallback onPickBucket;

  const _TopBar({
    required this.total,
    required this.filter,
    required this.motionCount,
    required this.bucket,
    required this.searching,
    required this.controller,
    required this.loading,
    required this.onFilter,
    required this.onToggleSearch,
    required this.onSearch,
    required this.onPickBucket,
    required this.dayOnly,
    required this.onPickDate,
    required this.onClearDay,
    required this.onCycleCols,
  });

  final VoidCallback onCycleCols;

  final DateTime? dayOnly;
  final VoidCallback onPickDate;
  final VoidCallback onClearDay;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 0),
      child: Column(
        children: [
          SizedBox(
            height: 42,
            child: searching
                ? Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: controller,
                          autofocus: true,
                          onChanged: onSearch,
                          style: TextStyle(color: _textPri, fontSize: 15),
                          decoration: InputDecoration(
                            hintText: '搜文件名',
                            hintStyle: TextStyle(color: _textSec, fontSize: 15),
                            isDense: true,
                            filled: true,
                            fillColor: _surface,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(11),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: onToggleSearch,
                        icon: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: _textSec,
                        ),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                        tooltip: isLight ? '切换到深海' : '切换到白天',
                        onPressed: () => setMobileTheme(isLight ? 2 : 1),
                        icon: const FishMark(32),
                      ),
                      const SizedBox(width: 4),
                      Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        FittedBox(fit: BoxFit.scaleDown, child: Text(appName, style: TextStyle(color: _textPri, fontSize: 17, fontWeight: FontWeight.w700))),
                        Text('$total 项', style: TextStyle(color: _textSec, fontSize: 11)),
                      ])),
                      if (loading)
                        SizedBox(
                          width: 11,
                          height: 11,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: _textSec,
                          ),
                        ),
                      _TopIcon(
                        icon: Icons.search_rounded,
                        tip: '搜索',
                        onTap: onToggleSearch,
                      ),
                      _TopIcon(
                        icon: Icons.grid_view_rounded,
                        tip: '每行几张（也能双指缩放）',
                        onTap: onCycleCols,
                      ),
                      _TopIcon(
                        icon: Icons.calendar_month_outlined,
                        tip: '跳到某一天',
                        color: dayOnly == null ? _textSec : _accent,
                        onTap: onPickDate,
                      ),
                      _TopIcon(
                        icon: Icons.photo_album_outlined,
                        tip: '按相册看',
                        color: bucket == null ? _textSec : _accent,
                        onTap: onPickBucket,
                      ),
                    ],
                  ),
          ),
          SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Wrap(
                spacing: 7,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (dayOnly != null) ...[
                    _Chip(
                      label: '${dayOnly!.month}月${dayOnly!.day}日 ✕',
                      count: null,
                      active: true,
                      onTap: onClearDay,
                    ),
                  ],
                  _Chip(
                    label: bucket ?? '全部',
                    count: total,
                    active: true,
                    onTap: onPickBucket,
                  ),
                  _Chip(
                    label: '照片',
                    active: filter == MediaFilter.photo,
                    onTap: () => onFilter(MediaFilter.photo),
                  ),
                  _Chip(
                    label: '视频',
                    active: filter == MediaFilter.video,
                    onTap: () => onFilter(MediaFilter.video),
                  ),
                  if (motionCount > 0)
                    _Chip(
                      label: '实况',
                      count: motionCount,
                      active: filter == MediaFilter.motion,
                      onTap: () => onFilter(MediaFilter.motion),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 顶栏右上角的一个图标：统一 34×34 的点击区，四个挨在一起才像一组
class _TopIcon extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color? color;
  final String? tip;

  const _TopIcon({
    required this.icon,
    required this.onTap,
    this.color,
    this.tip,
  });

  @override
  Widget build(BuildContext context) {
    final w = InkWell(
      borderRadius: BorderRadius.circular(17),
      onTap: onTap,
      child: SizedBox(
        width: 34,
        height: 34,
        child: Icon(icon, size: 20, color: color ?? _textSec),
      ),
    );
    return tip == null ? w : Tooltip(message: tip!, child: w);
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final int? count;
  final bool active;
  final VoidCallback onTap;

  const _Chip({
    required this.label,
    this.count,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? _accent.withValues(alpha: 0.16) : _surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          // 只给上限、不给 alignment：chip 才会贴着文字宽，不会被撑成一条
          constraints: const BoxConstraints(maxWidth: 168),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: active
                  ? _accent.withValues(alpha: 0.5)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: active ? _accent : _textSec,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 5),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 11,
                    color: active
                        ? _accent.withValues(alpha: 0.85)
                        : _textSec.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Tile extends StatefulWidget {
  final MediaItem item;
  final MediaApi api;
  final bool selected;
  final bool selectMode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _Tile({
    super.key,
    required this.item,
    required this.api,
    required this.selected,
    required this.selectMode,
    required this.onTap,
    required this.onLongPress,
    this.motionProbed = false,
  });

  final bool motionProbed;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  Uint8List? _bytes;
  int _px = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dpr = MediaQuery.of(context).devicePixelRatio;
    final w = MediaQuery.of(context).size.width;
    final cols = (w / 106).floor().clamp(3, 10);
    final px = ((w / cols) * dpr).clamp(220, 600).toInt();
    if (px != _px) {
      _px = px;
      _load();
    }
  }

  Future<void> _load() async {
    final cached = widget.api.cached(widget.item, _px);
    if (cached != null) {
      setState(() => _bytes = cached);
      return;
    }
    final b = await widget.api.thumb(widget.item, _px);
    if (!mounted) return;
    setState(() => _bytes = b);
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    return GestureDetector(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: _surfaceHi),
          if (_bytes != null)
            Image.memory(
              _bytes!,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
            ),
          if (it.isVideo) const _VideoBadge(),
          if (it.isMotion || widget.motionProbed)
            const Positioned(left: 4, top: 4, child: _MotionBadge()),
          if (it.isVideo && it.durationMs > 0)
            Positioned(
              right: 5,
              bottom: 5,
              child: _Pill(text: durationText(it.durationMs)),
            ),
          if (widget.selectMode)
            Positioned(
              right: 5,
              top: 5,
              child: Container(
                width: 19,
                height: 19,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.selected
                      ? _accent
                      : Colors.black.withValues(alpha: 0.4),
                  border: Border.all(
                    color: widget.selected
                        ? _accent
                        : Colors.white.withValues(alpha: 0.8),
                    width: 1.4,
                  ),
                ),
                child: widget.selected
                    ? Icon(
                        Icons.check_rounded,
                        size: 13,
                        color: cOnAccent,
                      )
                    : null,
              ),
            ),
          if (widget.selected)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: _accent, width: 2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _VideoBadge extends StatelessWidget {
  const _VideoBadge();

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 5,
      top: 5,
      child: Container(
        width: 20,
        height: 20,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.42),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.play_arrow_rounded,
          size: 15,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _MotionBadge extends StatelessWidget {
  const _MotionBadge();

  @override
  Widget build(BuildContext context) => const _Pill(text: '实况');
}

class _Pill extends StatelessWidget {
  final String text;

  const _Pill({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.46),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w500,
          height: 1.1,
        ),
      ),
    );
  }
}

class _SelectionBar extends StatelessWidget {
  final int count;
  final VoidCallback onCancel;
  final VoidCallback onAll;
  final Future<void> Function() onShare;

  const _SelectionBar({
    required this.count,
    required this.onCancel,
    required this.onAll,
    required this.onShare,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _surface,
      padding: EdgeInsets.only(
        left: 6,
        right: 6,
        top: 4,
        bottom: MediaQuery.of(context).padding.bottom + 4,
      ),
      child: Row(
        children: [
          TextButton(
            onPressed: onCancel,
            child: Text('取消', style: TextStyle(color: _textSec, fontSize: 13)),
          ),
          Text(
            '已选 $count',
            style: TextStyle(
              color: _textPri,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          TextButton(
            onPressed: onAll,
            child: Text('全选', style: TextStyle(color: _accent, fontSize: 13)),
          ),
          TextButton.icon(
            onPressed: onShare,
            icon: Icon(Icons.ios_share_rounded, size: 17, color: _accent),
            label: Text('分享', style: TextStyle(color: _accent, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

class _PermissionScreen extends StatelessWidget {
  final Future<void> Function() onAsk;

  const _PermissionScreen({required this.onAsk});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Center(child: FishCurrent(width: 224)),
                  const SizedBox(height: 22),
                  Text(
                    '允许访问你的相册',
                    style: TextStyle(
                      color: _textPri,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '$appName只读取本机的照片和视频，用来看图、找视频、做整理。'
                    '不上传、不改动、不删除任何原文件。',
                    style: TextStyle(
                      color: _textSec,
                      fontSize: 14,
                      height: 1.55,
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: _accent,
                        foregroundColor: cOnAccent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => onAsk(),
                      child: const Text(
                        '允许访问',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Android 13 及以上会问一次「照片和视频」权限；'
                    'Android 14 还可以只选几张，那时可以再点一次改成允许全部。',
                    style: TextStyle(
                      color: _textSec,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NoticeCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  const _NoticeCard({
    required this.icon,
    required this.title,
    required this.body,
    this.action,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 11, 10, 11),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _textPri.withValues(alpha: 0.07)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: _accent),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: _textPri,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: TextStyle(
                    color: _textSec,
                    fontSize: 11.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onAction,
              child: Text(
                action!,
                style: TextStyle(color: _accent, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

class PhotoViewerPage extends StatefulWidget {
  final List<MediaItem> items;
  final int index;
  final MediaApi api;

  /// 传了就能用整本相册做「找相似」；不传只在当前列表里找
  final MobileState? state;

  const PhotoViewerPage({
    super.key,
    required this.items,
    required this.index,
    required this.api,
    this.state,
  });

  @override
  State<PhotoViewerPage> createState() => _PhotoViewerPageState();
}

class _PhotoViewerPageState extends State<PhotoViewerPage> {
  late final PageController _pc = PageController(initialPage: widget.index);
  late int _index = widget.index;
  bool _chrome = true;

  /// 这张图的 JPEG 尾部有没有挂视频（真·实况）。
  /// MediaStore 的 is_motion_photo 很多机型不写，所以打开大图时自己探一次：
  /// 读尾部 6MB，找 ftyp 头。
  bool? _motionTail;
  String? _motionProbing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _probeMotion());
  }

  Future<void> _probeMotion() async {
    final it = _current;
    if (it.isVideo || it.isMotion) {
      if (mounted) setState(() => _motionTail = it.isMotion);
      return;
    }
    if (_motionProbing == it.key) return;
    // 小文件基本不可能是实况（实况的图 + 视频一般 > 1MB），别为 20KB 的图白读一遍
    if (it.size < 700 * 1024) {
      setState(() => _motionTail = false);
      return;
    }
    _motionProbing = it.key;
    try {
      // ftyp 在视频开头、离文件尾巴可能十几 MB，读尾部是不够的，直接读整份扫
      final all = await widget.api.readBytes(it);
      final hit = all != null && findVideoStart(all) != null;
      if (mounted && _current.key == it.key) {
        setState(() => _motionTail = hit);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  MediaItem get _current => widget.items[_index];

  @override
  Widget build(BuildContext context) {
    final it = _current;
    return Scaffold(
      backgroundColor: const Color(0xFF070708),
      body: Stack(
        children: [
          PageView.builder(
            controller: _pc,
            itemCount: widget.items.length,
            onPageChanged: (i) {
              setState(() {
                _index = i;
                _motionTail = null;
              });
              _probeMotion();
            },
            itemBuilder: (context, i) => GestureDetector(
              onTap: () => setState(() => _chrome = !_chrome),
              child: _BigImage(
                key: ValueKey(widget.items[i].key),
                item: widget.items[i],
                api: widget.api,
              ),
            ),
          ),
          if (_chrome) ...[_topBar(it), _bottomBar(it)],
        ],
      ),
    );
  }

  Widget _topBar(MediaItem it) {
    final d = it.date;
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: Container(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + 2,
          left: 2,
          right: 10,
          bottom: 14,
        ),
        // 只在最后一段才淡出：照片是亮色（红色封面、白底截图）时文字也压得住。
        // 注意 BoxDecoration 同时给 color 和 gradient 时 color 会被忽略，所以全靠 gradient。
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: 0.74),
              Colors.black.withValues(alpha: 0.58),
              Colors.transparent,
            ],
            stops: const [0.0, 0.72, 1.0],
          ),
        ),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 19,
                color: Colors.white,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    it.name.isEmpty ? '未命名' : it.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${d.year}年${d.month}月${d.day}日 '
                    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}'
                    ' · ${_index + 1}/${widget.items.length}',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar(MediaItem it) {
    final chips = <String>[
      if (it.width > 0 && it.height > 0) '${it.width}×${it.height}',
      if (it.isVideo) durationText(it.durationMs),
      if (it.isMotion) '动态照片',
      sizeText(it.size),
    ];
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        padding: EdgeInsets.only(
          left: 14,
          right: 14,
          top: 16,
          bottom: MediaQuery.of(context).padding.bottom + 12,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              Colors.black.withValues(alpha: 0.8),
              Colors.black.withValues(alpha: 0.62),
              Colors.transparent,
            ],
            stops: const [0.0, 0.7, 1.0],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final c in chips)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      c,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.82),
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 11),
            Row(
              children: [
                _Action(
                  icon: it.isVideo
                      ? Icons.play_circle_outline
                      : ((it.isMotion || _motionTail == true)
                            ? Icons.motion_photos_on_outlined
                            : Icons.open_in_new_rounded),
                  label: it.isVideo
                      ? '播放'
                      : ((it.isMotion || _motionTail == true) ? '看实况' : '打开'),
                  onTap: () async {
                    if (it.isMotion || _motionTail == true) {
                      await _playMotion(it);
                      return;
                    }
                    final ok = await widget.api.open(it);
                    if (!ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('没有找到能打开这个文件的应用')),
                      );
                    }
                  },
                ),
                const SizedBox(width: 8),
                _Action(
                  icon: Icons.ios_share_rounded,
                  label: '分享',
                  onTap: () => widget.api.share([it]),
                ),
                const SizedBox(width: 8),
                _Action(
                  icon: Icons.filter_center_focus,
                  label: '找相似',
                  onTap: () => _findSimilar(it),
                ),
                const SizedBox(width: 8),
                _Action(
                  icon: Icons.info_outline_rounded,
                  label: '信息',
                  onTap: () => _showInfo(it),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 实况：把 JPEG 尾部那段 MP4 抠出来，存到导出目录，再用系统播放器打开
  Future<void> _playMotion(MediaItem it) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(
        duration: Duration(seconds: 12),
        content: Text('正在从实况里拆出视频…'),
      ),
    );
    try {
      // iOS 原生实况：视频是单独的 pairedVideo 资源，直接问系统要
      final paired = await widget.api.motionVideo(it);
      if (paired != null && paired.isNotEmpty) {
        final ok = await widget.api.openPath(paired, mime: 'video/mp4');
        if (!ok) {
          messenger.showSnackBar(
            SnackBar(content: Text('已存到「${outPlace('实况')}」，但没找到播放器：$paired')),
          );
        }
        return;
      }
      final bytes = await widget.api.readBytes(it);
      if (bytes == null) {
        messenger.showSnackBar(const SnackBar(content: Text('这张读不出来')));
        return;
      }
      final start = findVideoStart(bytes);
      if (start == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('这段实况里没找到视频轨（可能只是普通 JPG）')),
        );
        return;
      }
      final mp4 = bytes.sublist(start);
      final saved = await widget.api.saveBytes(
        'live_${it.id}.mp4',
        'video/mp4',
        mp4,
        folder: '相册小帮手/实况',
      );
      if (saved == null) {
        messenger.showSnackBar(const SnackBar(content: Text('视频保存失败')));
        return;
      }
      final ok = await widget.api.openPath(saved, mime: 'video/mp4');
      if (!ok) {
        messenger.showSnackBar(
          SnackBar(content: Text('已存到「${outPlace('实况')}」，但没找到播放器：$saved')),
        );
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('打不开这段实况：$e')));
    }
  }

  /// 用整本相册的画面指纹找相似：命中阈值 12/64 位，按距离再按时间排
  final Map<String, int> _viewerHashes = {};

  Future<void> _findSimilar(MediaItem it) async {
    final pool =
        widget.state?.images ?? widget.items.where((e) => !e.isVideo).toList();
    final total = pool.length;
    final progress = ValueNotifier<int>(0);
    final hashes = widget.state?.hashes ?? _viewerHashes;
    var cancelled = false;
    Completer<void>? resume;
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (context, redraw) => AlertDialog(
        backgroundColor: _surface,
        content: ValueListenableBuilder<int>(
          valueListenable: progress,
          builder: (_, v, __) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${resume == null ? "正在算画面指纹" : "已暂停"} $v / $total',
                style: TextStyle(color: _textPri, fontSize: 13),
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: total == 0 ? 0 : v / total,
                minHeight: 3,
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: () => redraw(() {
                  if (resume == null) {
                    resume = Completer<void>();
                  } else {
                    resume!.complete();
                    resume = null;
                  }
                }),
                icon: Icon(resume == null ? Icons.pause_rounded : Icons.play_arrow_rounded),
                label: Text(resume == null ? '暂停' : '继续'),
              ),
              TextButton(
                onPressed: () {
                  cancelled = true;
                  Navigator.of(ctx).pop();
                },
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      )),
    );
    final dialog = navigator.push(route).whenComplete(() {
      cancelled = true;
      resume?.complete();
    });

    try {
    for (var i = 0; i < pool.length; i++) {
      if (resume != null) await resume!.future;
      if (cancelled || !mounted) return;
      final p = pool[i];
      if (!hashes.containsKey(p.key)) {
        final h = await dHash(widget.api, p);
        if (h != null) hashes[p.key] = h;
      }
      if (i % 3 == 0) progress.value = i + 1;
    }
    if (resume != null) await resume!.future;
    if (cancelled || !mounted) return;
    progress.value = total;
    if (route.isCurrent) {
      navigator.pop();
    } else if (route.isActive) {
      navigator.removeRoute(route);
    }
    } finally {
      unawaited(dialog.then((_) => route.completed).then((_) => progress.dispose()));
    }
    if (!mounted) return;

    final base = hashes[it.key];
    if (base == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('这张读不出画面指纹')));
      return;
    }
    final hits = <MediaItem>[];
    final dist = <String, int>{};
    for (final p in pool) {
      if (p.key == it.key) continue;
      final h = hashes[p.key];
      if (h == null) continue;
      final d = hamming(base, h);
      if (d <= 12) {
        hits.add(p);
        dist[p.key] = d;
      }
    }
    hits.sort(
      (a, b) => (dist[a.key]! - dist[b.key]!) != 0
          ? dist[a.key]!.compareTo(dist[b.key]!)
          : b.dateMs.compareTo(a.dateMs),
    );
    if (!mounted) return;
    if (hits.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没有找到相似的照片')));
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _SimResultPage(
          source: it,
          items: hits,
          dist: dist,
          api: widget.api,
        ),
      ),
    );
  }

  Future<void> _showInfo(MediaItem it) async {
    Map<String, dynamic>? ex;
    if (!it.isVideo) {
      try {
        ex = await widget.api.exif(it);
      } catch (_) {}
    }
    if (!mounted) return;
    final d = it.date;
    final rows = <List<String>>[
      ['文件名', it.name.isEmpty ? '未命名' : it.name],
      [
        '拍摄时间',
        '${d.year}年${d.month}月${d.day}日 '
            '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}',
      ],
      if (it.bucket.isNotEmpty) ['所在相册', it.bucket],
      ['类型', it.isVideo ? '视频' : (it.isMotion ? '动态照片' : '照片')],
      if (it.width > 0) ['尺寸', '${it.width} × ${it.height}'],
      if (it.isVideo) ['时长', durationText(it.durationMs)],
      ['大小', sizeText(it.size)],
      ['格式', it.mime],
      if ((ex?['model'] as String?)?.trim().isNotEmpty == true)
        [
          '拍摄设备',
          '${(ex!['make'] as String?)?.trim() ?? ''} ${(ex['model'] as String?)?.trim() ?? ''}'
              .trim(),
        ],
      if ((ex?['lens'] as String?)?.trim().isNotEmpty == true)
        ['镜头', (ex!['lens'] as String).trim()],
      if ((ex?['fnum'] as String?)?.trim().isNotEmpty == true ||
          (ex?['exposure'] as String?)?.trim().isNotEmpty == true ||
          (ex?['iso'] as String?)?.trim().isNotEmpty == true)
        [
          '拍摄参数',
          [
            if ((ex!['fnum'] as String?)?.trim().isNotEmpty == true)
              'f/${(ex['fnum'] as String).trim()}',
            if ((ex['exposure'] as String?)?.trim().isNotEmpty == true)
              '${(ex['exposure'] as String).trim()}s',
            if ((ex['iso'] as String?)?.trim().isNotEmpty == true)
              'ISO ${(ex['iso'] as String).trim()}',
            if ((ex['focal'] as String?)?.trim().isNotEmpty == true)
              '${(ex['focal'] as String).trim()}mm',
          ].join(' · '),
        ],
      [
        '拍摄地',
        (ex?['place'] as String?)?.trim().isNotEmpty == true
            ? (ex!['place'] as String).trim()
            : ((ex?['lat'] != null && ex?['lon'] != null)
                  ? '有坐标，正在反查地名'
                  : '这张没带 GPS（截图、微信图通常没有）'),
      ],
      if (ex?['lat'] != null && ex?['lon'] != null)
        [
          '位置',
          '${(ex!['lat'] as num).toStringAsFixed(5)}, ${(ex['lon'] as num).toStringAsFixed(5)}',
        ],
    ];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '文件信息',
                style: TextStyle(
                  color: _textPri,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 76,
                        child: Text(
                          r[0],
                          style: TextStyle(color: _textSec, fontSize: 12.5),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          r[1],
                          style: TextStyle(color: _textPri, fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「与这张相似」的网格结果页
class _SimResultPage extends StatelessWidget {
  final MediaItem source;
  final List<MediaItem> items;
  final Map<String, int> dist;
  final MediaApi api;

  const _SimResultPage({
    required this.source,
    required this.items,
    required this.dist,
    required this.api,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        title: Text(
          '与这张相似 · ${items.length} 张',
          style: TextStyle(color: _textPri, fontSize: 16),
        ),
        iconTheme: IconThemeData(color: _textPri),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            child: Text(
              '最像的一张差 ${dist[items.first.key]} / 64 位，越小越像',
              style: TextStyle(color: _textSec, fontSize: 11.5),
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 3,
                crossAxisSpacing: 3,
              ),
              itemCount: items.length,
              itemBuilder: (context, i) {
                final it = items[i];
                return GestureDetector(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          PhotoViewerPage(items: items, index: i, api: api),
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _SimThumb(api: api, item: it),
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '${dist[it.key]}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SimThumb extends StatefulWidget {
  final MediaApi api;
  final MediaItem item;
  const _SimThumb({required this.api, required this.item});

  @override
  State<_SimThumb> createState() => _SimThumbState();
}

class _SimThumbState extends State<_SimThumb> {
  Uint8List? _b;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached =
        widget.api.cached(widget.item, 300) ??
        await widget.api.thumb(widget.item, 300);
    if (!mounted) return;
    setState(() => _b = cached);
  }

  @override
  Widget build(BuildContext context) {
    if (_b == null) return Container(color: _surfaceHi);
    return Image.memory(_b!, fit: BoxFit.cover, gaplessPlayback: true);
  }
}

class _Action extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _Action({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: Colors.white),
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BigImage extends StatefulWidget {
  final MediaItem item;
  final MediaApi api;

  const _BigImage({super.key, required this.item, required this.api});

  @override
  State<_BigImage> createState() => _BigImageState();
}

class _BigImageState extends State<_BigImage> {
  final _tc = TransformationController();
  Uint8List? _bytes;
  bool _failed = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _failed = false;
    });
    final cached = widget.api.cached(widget.item, 1440);
    if (cached != null) {
      setState(() => _bytes = cached);
      return;
    }
    final dpr = MediaQuery.of(context).devicePixelRatio;
    final size = MediaQuery.of(context).size;
    final longest = size.width > size.height ? size.width : size.height;
    final target = (longest * dpr).clamp(640, 1440).toInt();
    Uint8List? b;
    for (final px in [target, 1024, 640]) {
      b = await widget.api.thumb(widget.item, px);
      if (b != null) break;
    }
    if (!mounted) return;
    setState(() {
      _bytes = b;
      _failed = b == null;
    });
  }

  void _toggleZoom(TapDownDetails d) {
    final zoomed = _tc.value.getMaxScaleOnAxis() > 1.2;
    if (zoomed) {
      _tc.value = Matrix4.identity();
    } else {
      final p = d.localPosition;
      _tc.value = Matrix4.identity()
        ..translate(-p.dx * 1.6, -p.dy * 1.6)
        ..scale(2.6);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.broken_image_outlined,
              size: 34,
              color: Colors.white.withValues(alpha: 0.4),
            ),
            const SizedBox(height: 10),
            Text(
              '这张读不出来',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () {
                setState(() {
                  _failed = false;
                  _bytes = null;
                });
                _load();
              },
              child: Text('重试', style: TextStyle(color: _accent, fontSize: 13)),
            ),
          ],
        ),
      );
    }
    if (_bytes == null) {
      return const Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Colors.white24,
          ),
        ),
      );
    }
    return GestureDetector(
      onDoubleTapDown: _toggleZoom,
      onDoubleTap: () {},
      child: Center(
        child: InteractiveViewer(
          transformationController: _tc,
          minScale: 1,
          maxScale: 4,
          child: Image.memory(
            _bytes!,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (context, error, stack) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

/// 右侧年份滑轨：一年一个刻度，点哪年跳到哪年
class _YearRail extends StatelessWidget {
  final List<int> years;
  final void Function(int year) onTap;

  const _YearRail({required this.years, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.62),
          border: Border.all(color: _textPri.withValues(alpha: 0.10)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final y in years)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onTap(y),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 3,
                    horizontal: 2,
                  ),
                  child: Text(
                    '$y',
                    style: const TextStyle(
                      color: Color(0xFFD6D6E0),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
