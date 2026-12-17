/// 各个内容视图。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'brand.dart';
import 'jobs.dart';
import 'motion_batch.dart';
import 'motion_lab.dart';
import 'scanner.dart';
import 'store.dart';

String fmt(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');

const weekdayNames = ['一', '二', '三', '四', '五', '六', '日'];

String dayTitle(DateTime d) =>
    '${d.year}年${d.month}月${d.day}日 · 星期${weekdayNames[d.weekday - 1]}';

// ---------------------------------------------------------------- 缩略图

/// 人物头像：优先显示引擎裁好的人头封面（正脸、居中、单人照加权），
/// 引擎没给封面（老索引 / 封面被删）时回落到组内照片。
class ClusterAvatar extends StatelessWidget {
  final FaceCluster cluster;
  final String fallbackPath;
  final double size;
  final double iconSize;
  final double? radius;
  const ClusterAvatar({
    super.key,
    required this.cluster,
    required this.fallbackPath,
    this.size = 96,
    this.iconSize = 40,
    this.radius,
  });

  @override
  Widget build(BuildContext context) {
    final Widget placeholder = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(Icons.person_outline, size: iconSize),
    );
    if (cluster.cover == null) {
      return Image.file(
        File(fallbackPath),
        fit: BoxFit.cover,
        cacheWidth: size.round() * 2,
        errorBuilder: (_, _, _) => placeholder,
      );
    }
    // 引擎封面是方图，直接等比铺满，不裁不糊
    return Image.file(
      File(cluster.cover!),
      fit: BoxFit.cover,
      cacheWidth: size.round() * 2,
      errorBuilder: (_, _, _) => Image.file(
        File(fallbackPath),
        fit: BoxFit.cover,
        cacheWidth: size.round() * 2,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }
}

/// 「16 张」还是「5 个视频」：单位跟着这一天的内容走，
/// 筛选到「视频」时还写「张」就露怯了。
String _countText(int n, List<MediaFile> list) {
  final unit = list.isNotEmpty && list.every((f) => f.isVideo) ? '个视频' : '张';
  return '${fmt(n)} $unit';
}

/// 视频时长文本：0:12 / 1:05 / 12:30 / 1:02:03
String _durationText(int ms) {
  final total = (ms / 1000).round();
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final sec = total % 60;
  return h > 0
      ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}'
      : '$m:${sec.toString().padLeft(2, '0')}';
}

class Thumb extends StatefulWidget {
  final MediaFile item;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;

  /// 平铺视图没有日期分组标题，就在缩略图左下角标一下日期；
  /// 按天视图有标题了，不用重复。
  final bool showDate;

  const Thumb({
    super.key,
    required this.item,
    this.selected = false,
    this.onTap,
    this.onDoubleTap,
    this.showDate = false,
  });

  @override
  State<Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<Thumb> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final selected = widget.selected;
    final onTap = widget.onTap;
    final onDoubleTap = widget.onDoubleTap;
    final showDate = widget.showDate;
    final scheme = Theme.of(context).colorScheme;
    final d = item.effectiveDate;
    final typeLabel = item.isVideo ? '视频' : (item.isMotion ? '实况照片' : '照片');
    final dur = item.isVideo ? AppState.durationOf(item.fullPath) : null;
    final durText = dur == null ? '' : ' · ${_durationText(dur)}';
    return Tooltip(
      waitDuration: const Duration(milliseconds: 500),
      message:
          '${d.year}年${d.month}月${d.day}日 '
          '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')} · $typeLabel$durText',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedScale(
          scale: _hovered && !selected ? 1.025 : 1,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: GestureDetector(
            onTap: onTap,
            onDoubleTap: onDoubleTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: selected ? scheme.primary : Colors.transparent,
                  width: 3,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _thumbLayer(context, item),
                    if (item.isMotion)
                      Positioned(
                        top: 6,
                        left: 6,
                        child: _badge(
                          context,
                          item.motionPlatform == 'iOS'
                              ? Icons.motion_photos_on
                              : Icons.motion_photos_on,
                        ),
                      ),
                    if (item.isVideo)
                      Positioned(
                        top: 6,
                        left: 6,
                        child: _badge(context, Icons.play_arrow_rounded),
                      ),
                    if (item.isVideo &&
                        AppState.durationOf(item.fullPath) != null)
                      Positioned(
                        right: 6,
                        bottom: 6,
                        child: _durationBadge(
                          AppState.durationOf(item.fullPath)!,
                        ),
                      ),
                    if (showDate)
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '${d.month}月${d.day}日',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              height: 1.3,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 缩略图层：优先吃缓存小图（视频的小图就是抽出来的预览帧）。
  /// 没有缓存时，照片还能直接读原图，视频读不了，只能退回播放图标。
  Widget _thumbLayer(BuildContext context, MediaFile item) {
    final cached = AppState.thumbOf(item.fullPath);
    final fallback = _placeholderIcon(
      context,
      item.isVideo ? Icons.play_arrow_rounded : Icons.broken_image_outlined,
    );
    if (cached == null && item.isVideo) return fallback;
    final path = cached ?? item.fullPath;
    return _RetryImage(
      key: ValueKey(path),
      path: path,
      fallback: fallback,
      original: cached != null && !item.isVideo ? item.fullPath : null,
    );
  }

  Widget _durationBadge(int ms) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      _durationText(ms),
      style: const TextStyle(color: Colors.white, fontSize: 11, height: 1.3),
    ),
  );

  Widget _placeholderIcon(BuildContext context, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest,
      child: Icon(icon, color: scheme.outline),
    );
  }

  Widget _badge(BuildContext context, IconData icon) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.45),
      shape: BoxShape.circle,
    ),
    child: Icon(icon, size: 12, color: Colors.white),
  );
}

// ---------------------------------------------------------------- 照片网格

class PhotoGrid extends StatelessWidget {
  final double thumbnailExtent;
  final List<MediaFile> files;
  final String? selectedPath;
  final void Function(MediaFile) onSelect;
  final void Function(MediaFile) onOpen;
  final bool showDate;

  const PhotoGrid({
    super.key,
    required this.files,
    this.selectedPath,
    required this.onSelect,
    required this.onOpen,
    this.showDate = false,
    this.thumbnailExtent = 180,
  });

  @override
  Widget build(BuildContext context) {
    if (files.isEmpty) return const _EmptyHint(text: '没有符合条件的照片');
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: thumbnailExtent,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
      ),
      itemCount: files.length,
      itemBuilder: (context, i) {
        final f = files[i];
        return Thumb(
          // 以路径做 key：后台任务刷新列表重排时，点击不会落到别的照片上
          key: ValueKey('grid-${f.fullPath}'),
          item: f,
          selected: f.fullPath == selectedPath,
          onTap: () => onSelect(f),
          onDoubleTap: () => onOpen(f),
          showDate: showDate,
        );
      },
    );
  }
}

class _EmptyHint extends StatelessWidget {
  final String text;
  const _EmptyHint({required this.text});

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      text,
      style: TextStyle(
        color: Theme.of(context).colorScheme.outline,
        fontSize: 15,
      ),
    ),
  );
}

/// 说明卡片：用于功能还没开始、或不可用的时候。
class InfoCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  const InfoCard({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const FishCurrent(),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 20, color: scheme.primary),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: scheme.outline,
                    fontSize: 14,
                    height: 1.5,
                  ),
                ),
                if (actionLabel != null) ...[
                  const SizedBox(height: 24),
                  FilledButton(onPressed: onAction, child: Text(actionLabel!)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 任务进度卡片。
class ProgressCard extends StatelessWidget {
  final Job job;
  final VoidCallback? onPause;
  final VoidCallback? onResume;

  const ProgressCard({
    super.key,
    required this.job,
    this.onPause,
    this.onResume,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: job,
      builder: (context, _) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 84,
                  height: 84,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CircularProgressIndicator(
                        value: job.progress,
                        strokeWidth: 6,
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                      Center(
                        child: Text(
                          '${(job.progress * 100).round()}%',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Text(job.title, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  job.note,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.outline, fontSize: 13),
                ),
                const SizedBox(height: 6),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${fmt(job.done)} / ${fmt(job.total)}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (job.remaining != null)
                        TextSpan(
                          text:
                              '  ·  剩余约 ${Job.formatDuration(job.remaining!)}',
                        ),
                    ],
                  ),
                  style: TextStyle(color: scheme.outline, fontSize: 13),
                ),
                const SizedBox(height: 22),
                if (job.isRunning)
                  OutlinedButton.icon(
                    onPressed: onPause,
                    icon: const Icon(Icons.pause_rounded),
                    label: const Text('暂停'),
                  )
                else
                  FilledButton.icon(
                    onPressed: onResume,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('继续'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 按天

/// 缩略图加载失败重试：窗口快速滚动时解码器会排队，偶发失败不该变成破图。
class _RetryImage extends StatefulWidget {
  final String path;
  final String? original;
  final Widget fallback;

  const _RetryImage({
    super.key,
    required this.path,
    required this.fallback,
    this.original,
  });

  @override
  State<_RetryImage> createState() => _RetryImageState();
}

class _RetryImageState extends State<_RetryImage> {
  int _tries = 0;
  bool _failed = false;
  Timer? _retryTimer;

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  void _retry() {
    if (!mounted || _retryTimer?.isActive == true || _failed) return;
    if (_tries >= 2) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    _tries++;
    _retryTimer = Timer(Duration(milliseconds: 200 * _tries), () {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_failed && widget.original == null) return widget.fallback;
    return Image.file(
      File(_failed ? widget.original! : widget.path),
      key: ValueKey(_tries),
      fit: BoxFit.cover,
      cacheWidth: 400,
      gaplessPlayback: true,
      // 加载中给个柔和底色，别透出页面底色（深色模式下看着像一块黑）
      frameBuilder: (context, child, frame, synchronous) {
        if (synchronous || frame != null) return child;
        return ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
        );
      },
      errorBuilder: (_, _, _) {
        // 不在 build 里 setState，排到下一帧
        if (!_failed)
          WidgetsBinding.instance.addPostFrameCallback((_) => _retry());
        return widget.fallback;
      },
    );
  }
}

class DaysView extends StatefulWidget {
  final double thumbnailExtent;
  final List<MediaFile> files;
  final String? selectedPath;
  final void Function(MediaFile) onSelect;
  final void Function(MediaFile) onOpen;

  /// 当前滚到哪一天，交给上层显示在「日期胶囊」上。
  final ValueNotifier<DateTime?>? currentDay;

  const DaysView({
    super.key,
    required this.files,
    this.selectedPath,
    required this.onSelect,
    required this.onOpen,
    this.currentDay,
    this.thumbnailExtent = 180,
  });

  @override
  State<DaysView> createState() => DaysViewState();
}

/// 按天视图：右侧一条可拖动的时间轴（年份刻度），滚到哪天就报给上层，
/// 上层点日期胶囊可以打开日历直接跳过去。
/// 按天视图左右内边距：右边留够时间轴的位置
const double _listPadL = 16;
const double _listPadR = 58;

class DaysViewState extends State<DaysView> {
  final Set<String> expanded = {};
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _dayKeys = {};
  final Map<String, List<MediaFile>> _groups = {};
  List<MediaFile>? _groupedFiles;
  double _extent = 0;

  List<String> _keys = [];
  List<DateTime> _days = [];
  List<int> _counts = [];
  List<bool> _allVideo = [];
  List<double> _offsets = []; // 每天顶部的估算位置（有误差，跳转后会再校正一次）
  double _total = 1;
  double _width = 0;
  int _current = 0;

  bool _dragging = false;
  double _dragY = 0;
  double _timelineH = 1;

  /// 给测试和上层读状态用
  List<DateTime> get days => _days;
  int get current => _current;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_offsets.isEmpty) return;
    // 拖到底就算最老那天：底部视口里露出的就是最后几张
    final atBottom = _scroll.position.maxScrollExtent - _scroll.offset < 2;
    // 优先用真实渲染位置判断「顶部是哪天」，估算位置只做兜底
    final measured = _topIndex();
    final i = atBottom
        ? _offsets.length - 1
        : (measured ?? _indexAt(_scroll.offset + 2));
    if (i != _current) {
      setState(() => _current = i);
    }
    widget.currentDay?.value = _days.isEmpty
        ? null
        : _days[_current.clamp(0, _days.length - 1)];
  }

  int _indexAt(double y) {
    var lo = 0, hi = _offsets.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (_offsets[mid] <= y) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// 估算每一天的高度（标题 + 网格行 + 「显示全部」按钮），拼成前缀和。
  /// 网格是固定宽度的方格，所以能算得比较准，跳转误差靠 ensureVisible 收尾。
  void _layout(double width) {
    if ((width - _width).abs() < 0.5 &&
        _extent == widget.thumbnailExtent &&
        _offsets.length == _keys.length)
      return;
    _extent = widget.thumbnailExtent;
    _width = width;
    const gap = 6.0;
    final inner = (width - (_listPadL + _listPadR)).clamp(120.0, 100000.0);
    // 跟 GridView 自己算列数的口径保持一致，否则估算会一路漂
    final cols = (inner / (_extent + gap)).ceil().clamp(1, 1000);
    final cell = (inner - gap * (cols - 1)) / cols;
    var y = 8.0; // ListView 顶部内边距
    _offsets = List<double>.filled(_keys.length, 0);
    for (var i = 0; i < _keys.length; i++) {
      _offsets[i] = y;
      final shown = expanded.contains(_keys[i])
          ? _counts[i]
          : math.min(_counts[i], 60);
      final rows = (shown / cols).ceil();
      y += 18 + 24 + 8; // 日期标题（上 18 / 文字 24 / 下 8）
      y += rows * cell + (rows - 1) * gap;
      if (_counts[i] > 60) y += 6 + 36; // 「显示全部」按钮
    }
    _total = y + 32; // 底部内边距
  }

  Future<void> jumpToIndex(int i, {bool animate = true}) async {
    if (_offsets.isEmpty || !_scroll.hasClients) return;
    i = i.clamp(0, _offsets.length - 1);
    final target = _offsets[i].clamp(0.0, _scroll.position.maxScrollExtent);
    if (animate) {
      await _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scroll.jumpTo(target);
    }
    // 每天张数不一样，估算的高度会有积累误差，拿真实布局再逼近几次
    for (var attempt = 0; attempt < 6; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final k = _topIndex();
      if (k == null || k == i) break;
      final step = (i - k) * _avgDayHeight;
      final next = (_scroll.offset + step).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if ((next - _scroll.offset).abs() < 1) break;
      _scroll.jumpTo(next);
    }
    _correct(i);
    setState(() => _current = i);
    widget.currentDay?.value = _days[i];
  }

  /// 整条列表平摊下来一天多高（比估算更接近真实）
  double get _avgDayHeight {
    final n = _keys.length;
    if (n <= 1 || !_scroll.hasClients) return 1;
    return math.max(1.0, _scroll.position.maxScrollExtent / (n - 1));
  }

  /// 当前贴着视口顶部的那一天（从已渲染的行里找）
  int? _topIndex() {
    int? best;
    var bestDy = double.negativeInfinity;
    final viewportTop = _viewportTop;
    _dayKeys.removeWhere((_, key) => key.currentContext == null);
    for (final e in _dayKeys.entries) {
      final ctx = e.value.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      final dy = box.localToGlobal(Offset.zero).dy - viewportTop;
      if (dy <= 0.5 && dy > bestDy) {
        bestDy = dy;
        best = e.key;
      }
    }
    return best;
  }

  /// 视口顶部的屏幕坐标（跟 _dayKeys 的行做比较用）
  double get _viewportTop {
    final box = context.findRenderObject();
    if (box is RenderBox) return box.localToGlobal(Offset.zero).dy;
    return 0;
  }

  /// 估算落点后，如果那一天正好已经渲染出来，就以它自己的位置对齐一次。
  void _correct(int i) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _dayKeys[i]?.currentContext;
      if (ctx == null || !mounted) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
    });
  }

  /// 打开日历，指定跳到哪一天（那天没照片就落到最近的更早一天）。
  Future<void> pickDate() async {
    if (_days.isEmpty) return;
    final picked = await showDialog<DateTime>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.32),
      builder: (_) => _DayJumpDialog(
        initial: _days[_current.clamp(0, _days.length - 1)],
        first: DateTime(_days.last.year, _days.last.month, _days.last.day),
        last: DateTime(_days.first.year, _days.first.month, _days.first.day),
        hasPhoto: (d) => _keys.contains(_keyOf(d)),
      ),
    );
    if (picked == null) return;
    // 按天是倒序的，第一个「不晚于所选日期」的就是最近的更早一天
    var i = _days.indexWhere(
      (d) => !DateTime(d.year, d.month, d.day).isAfter(picked),
    );
    if (i < 0) i = _days.length - 1;
    await jumpToIndex(i);
  }

  static String _keyOf(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    if (widget.files.isEmpty) return const _EmptyHint(text: '没有符合条件的照片');
    if (!identical(_groupedFiles, widget.files)) {
      _groupedFiles = widget.files;
      _groups.clear();
      for (final file in widget.files) {
        _groups.putIfAbsent(file.dayKey, () => []).add(file);
      }
      _keys = _groups.keys.toList();
      _days = [for (final group in _groups.values) group.first.effectiveDate];
      _counts = [for (final group in _groups.values) group.length];
      _allVideo = [
        for (final group in _groups.values) group.every((file) => file.isVideo),
      ];
      _offsets = [];
      _current = _current.clamp(0, _keys.length - 1);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted)
          widget.currentDay?.value = _days.isEmpty ? null : _days[_current];
      });
    }
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, cons) {
        _layout(cons.maxWidth);
        return Stack(
          children: [
            ListView.builder(
              controller: _scroll,
              // 右边留出时间轴的位置，缩略图不会跑到时间条底下
              padding: const EdgeInsets.fromLTRB(_listPadL, 8, _listPadR, 32),
              itemCount: _keys.length,
              itemBuilder: (context, i) {
                final list = _groups[_keys[i]]!;
                final showAll = expanded.contains(_keys[i]);
                final shownCount = showAll
                    ? list.length
                    : math.min(60, list.length);
                _dayKeys.putIfAbsent(i, () => GlobalKey());
                return Column(
                  key: _dayKeys[i],
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Flexible(
                            child: Text(
                              dayTitle(list.first.effectiveDate),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            _countText(list.length, list),
                            style: TextStyle(
                              color: scheme.outline,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      padding: EdgeInsets.zero,
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: widget.thumbnailExtent,
                        mainAxisSpacing: 6,
                        crossAxisSpacing: 6,
                      ),
                      itemCount: shownCount,
                      itemBuilder: (context, j) {
                        final f = list[j];
                        return Thumb(
                          key: ValueKey('day-${f.fullPath}'),
                          item: f,
                          selected: f.fullPath == widget.selectedPath,
                          onTap: () => widget.onSelect(f),
                          onDoubleTap: () => widget.onOpen(f),
                        );
                      },
                    ),
                    if (list.length > 60)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, left: 4),
                        child: TextButton(
                          onPressed: () => setState(() {
                            showAll
                                ? expanded.remove(_keys[i])
                                : expanded.add(_keys[i]);
                            _offsets = []; // 高度变了，重新估算
                            _layout(_width);
                          }),
                          child: Text(
                            showAll
                                ? '收起'
                                : '显示这一天的全部 ${_countText(list.length, list)}',
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
            Positioned(
              right: 6,
              top: 4,
              bottom: 8,
              width: 52,
              child: KeyedSubtree(
                key: const ValueKey('day-timeline'),
                child: _timeline(context),
              ),
            ),
            if (_dragging) _dragBubble(context),
          ],
        );
      },
    );
  }

  /// 右侧时间轴：一条竖向轨道 + 年份刻度 + 圆点手柄。
  /// 按住拖动可以快速刷，滚到哪天就在旁边显示日期气泡。
  Widget _timeline(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final n = _days.length;
    final cur = _current.clamp(0, n == 0 ? 0 : n - 1);
    final currentYear = n == 0 ? null : _days[cur].year;
    final h = _timelineH;
    final thumbY = n == 0
        ? 0.0
        : (_offsets.isEmpty ? 0.0 : _offsets[cur] / _total) * h;

    // 年份刻度：位置按内容占比，标签之间至少留 15px，放不下的跳过
    final labels = <MapEntry<int, double>>[];
    if (n > 0 && _offsets.isNotEmpty) {
      final seen = <int>{};
      for (var i = 0; i < n; i++) {
        final y = _days[i].year;
        if (!seen.add(y)) continue;
        labels.add(MapEntry(y, (i == 0 ? 0.0 : _offsets[i] / _total) * h));
      }
    }
    final shown = <MapEntry<int, double>>[];
    var last = -100.0;
    for (final e in labels) {
      if (e.key == currentYear) continue;
      if (e.value - last < 15) continue;
      shown.add(e);
      last = e.value;
    }

    return LayoutBuilder(
      builder: (context, cons) {
        _timelineH = cons.maxHeight;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (d) {
            setState(() {
              _dragging = true;
              _dragY = d.localPosition.dy;
            });
            _scrub(d.localPosition.dy, cons.maxHeight);
          },
          onVerticalDragUpdate: (d) {
            setState(() => _dragY = d.localPosition.dy);
            _scrub(d.localPosition.dy, cons.maxHeight);
          },
          onVerticalDragEnd: (_) async {
            setState(() => _dragging = false);
            // jumpTo 之后要等一帧布局完成，才知道顶部落在哪天
            await WidgetsBinding.instance.endOfFrame;
            if (!mounted) return;
            _onScroll();
            await jumpToIndex(_current, animate: false);
          },
          onTapDown: (d) async {
            _scrub(d.localPosition.dy, cons.maxHeight);
            await WidgetsBinding.instance.endOfFrame;
            if (!mounted) return;
            _onScroll();
            await jumpToIndex(_current, animate: false);
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeUpDown,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // 轨道
                Positioned(
                  right: 22,
                  top: 2,
                  bottom: 2,
                  child: Container(
                    width: 5,
                    decoration: BoxDecoration(
                      color: scheme.outline.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                // 年份文字（贴着轨道左边）
                for (final e in shown)
                  Positioned(
                    right: 34,
                    top: (e.value - 7).clamp(0.0, cons.maxHeight - 14),
                    child: Text(
                      '${e.key}',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.2,
                        color: scheme.outline,
                      ),
                    ),
                  ),
                // 当前年份
                if (currentYear != null)
                  Positioned(
                    right: 34,
                    top: (thumbY - 7).clamp(0.0, cons.maxHeight - 14),
                    child: Text(
                      '$currentYear',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                // 手柄
                if (n > 0)
                  Positioned(
                    right: 16,
                    top: (thumbY - (_dragging ? 7 : 5)).clamp(
                      0.0,
                      cons.maxHeight - 14,
                    ),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: _dragging ? 15 : 11,
                      height: _dragging ? 15 : 11,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: scheme.shadow.withValues(alpha: 0.25),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _scrub(double localY, double height) {
    if (_offsets.isEmpty || !_scroll.hasClients) return;
    final frac = (localY / height).clamp(0.0, 1.0);
    final i = frac > 0.985 ? _offsets.length - 1 : _indexAt(frac * _total);
    _scroll.jumpTo(_offsets[i].clamp(0.0, _scroll.position.maxScrollExtent));
  }

  /// 拖动时跟手的日期气泡：年月日 + 当天张数。
  Widget _dragBubble(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final d = _days.isEmpty ? null : _days[_current.clamp(0, _days.length - 1)];
    final n = _counts.isEmpty
        ? 0
        : _counts[_current.clamp(0, _counts.length - 1)];
    final allVideo =
        !_allVideo.isEmpty &&
        _allVideo[_current.clamp(0, _allVideo.length - 1)];
    return Positioned(
      right: 62,
      top: 0,
      bottom: 0,
      child: Align(
        alignment: Alignment(
          0,
          (_dragY / (_timelineH / 2) - 1).clamp(-0.95, 0.95),
        ),
        child: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(10),
          color: scheme.inverseSurface,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              d == null
                  ? '—'
                  : '${d.year}年${d.month}月${d.day}日 · ${fmt(n)} ${allVideo ? '个视频' : '张'}',
              style: TextStyle(
                color: scheme.onInverseSurface,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 人物

class PeopleView extends StatefulWidget {
  final AppState state;
  final void Function(MediaFile) onOpen;
  const PeopleView({super.key, required this.state, required this.onOpen});

  @override
  State<PeopleView> createState() => _PeopleViewState();
}

class _PeopleViewState extends State<PeopleView> {
  // 只记稳定的人物编号，每次 build 从最新簇列表里实时取数据：
  // 后台分析刷新 PARTIAL 结果时，详情页跟着更新，而不是停在打开那一刻的旧快照。
  int? viewingId;
  FaceCluster? viewingSnapshot;
  String? viewingLabel;
  final Map<int, String> names = {};
  final Set<int> hidden = {};
  // 截图里的脸（游戏角色、聊天头像、表情包）不算“人物”，默认不显示
  bool hideShots = true;

  File get _file => File('${EnginePaths.supportDir}/people.json');

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    try {
      if (await _file.exists()) {
        final j = jsonDecode(await _file.readAsString());
        (j['names'] as Map<String, dynamic>? ?? {}).forEach(
          (k, v) => names[int.parse(k)] = v as String,
        );
        hidden.addAll(((j['hidden'] as List?) ?? []).map((e) => e as int));
        hideShots = j['hideShots'] as bool? ?? true;
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      await _file.writeAsString(
        jsonEncode({
          'names': names.map((k, v) => MapEntry(k.toString(), v)),
          'hidden': hidden.toList(),
          'hideShots': hideShots,
        }),
      );
    } catch (_) {}
  }

  Future<void> _rename(FaceCluster c) async {
    final controller = TextEditingController(text: names[c.id] ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('给这位人物起个名字'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '例如：妈妈'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result != null) {
      setState(() => names[c.id] = result.trim());
      _save();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // 同时监听整库状态：PARTIAL 刷新换掉 clusters 后立刻跟上最新的人物数据
    listenable: Listenable.merge([
      widget.state,
      widget.state.jobs[JobKind.face],
    ]),
    builder: (context, _) => _buildPeople(context),
  );

  Widget _buildPeople(BuildContext context) {
    final job = widget.state.jobs[JobKind.face];
    final scheme = Theme.of(context).colorScheme;
    bool isRealPhoto(String p) {
      final f = widget.state.byPath(p);
      return f != null && !widget.state.isShot(f);
    }

    final people = widget.state.clusters
        .where((c) => !hidden.contains(c.id))
        .where((c) => !hideShots || c.files.any(isRealPhoto))
        .toList();
    final photoCount = people.fold<int>(0, (s, c) => s + c.files.length);
    // 名字按出现顺序编号（人物 1、人物 2…），比“人物 1259”友好；用户起过的名字优先
    String labelOf(FaceCluster c, [int? index]) {
      final custom = names[c.id];
      if (custom != null && custom.isNotEmpty) return custom;
      final i = index ?? people.indexWhere((e) => e.id == c.id);
      return '人物 ${i + 1}';
    }

    // 封面优先用引擎裁好的人头（正脸、居中、单人照加权），
    // 没有封面时回落到组内的真实照片，再不行才用截图。
    String coverOf(FaceCluster c) =>
        c.files.firstWhere(isRealPhoto, orElse: () => c.files.first);

    if (job.state == JobState.unavailable) {
      return InfoCard(
        icon: Icons.face_outlined,
        title: '人脸分析不可用',
        body: job.note,
        actionLabel: '重新检查',
        onAction: () =>
            widget.state.jobs.start(JobKind.face, retryUnavailable: true),
      );
    }
    if (job.state == JobState.error && people.isEmpty) {
      return InfoCard(
        icon: Icons.error_outline,
        title: '人脸分析失败',
        body: job.note,
        actionLabel: '重试',
        onAction: () => widget.state.jobs.start(JobKind.face),
      );
    }
    if (job.state == JobState.idle) {
      return InfoCard(
        icon: Icons.face_outlined,
        title: '找出照片里的每一个人',
        body: '首次分析一万多张照片约需 20 分钟，最新的照片先分析，可以随时暂停，关掉应用也能接着做。之后只分析新增加的照片，通常一分钟内完成。',
        actionLabel: '开始分析',
        onAction: () => widget.state.jobs.start(JobKind.face),
      );
    }
    if (job.isBusy && people.isEmpty) {
      return ListenableBuilder(
        listenable: job,
        builder: (_, _) => ProgressCard(
          job: job,
          onPause: () => widget.state.jobs.pause(JobKind.face),
          onResume: () => widget.state.jobs.start(JobKind.face),
        ),
      );
    }
    if (people.isEmpty) {
      return const InfoCard(
        icon: Icons.face_outlined,
        title: '没有找到清晰的人脸',
        body: '照片里的人脸太小、太模糊或者被遮挡时，无法识别。',
      );
    }

    if (viewingId != null) {
      FaceCluster? live;
      for (final c in widget.state.clusters) {
        if (c.id == viewingId) {
          live = c;
          break;
        }
      }
      // 簇列表刷新时人物可能短暂缺席（比如阈值重算），先继续显示最后看到的快照，
      // 编号稳定所以同一个人回来时仍接着同一位，不会变成别人。
      final viewing = live ?? viewingSnapshot;
      if (viewing != null) {
        if (live != null) viewingSnapshot = live;
        final files =
            viewing.files
                .map(widget.state.byPath)
                .whereType<MediaFile>()
                .toList()
              ..sort((a, b) => b.effectiveDate.compareTo(a.effectiveDate));
        return _PersonDetail(
          // 让详情页内部状态（选中年份等）跟着人物 id 切换，不串到另一个人
          key: ValueKey('person-detail-${viewing.id}'),
          cluster: viewing,
          // 详情页打开期间用进入时的称呼：后台刷新让列表顺序变了，
          // 也不会把“人物 1”突然改叫“人物 2”；用户改过名字则实时跟新名字。
          label: live != null
              ? ((names[live.id]?.isNotEmpty ?? false)
                    ? names[live.id]!
                    : (viewingLabel ?? labelOf(live)))
              : (viewingLabel ?? labelOf(viewing)),
          files: files,
          onBack: () => setState(() {
            viewingId = null;
            viewingSnapshot = null;
            viewingLabel = null;
          }),
          onOpen: widget.onOpen,
          onSelect: (f) => widget.state.select(f.fullPath),
          onRename: () => _rename(viewing),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Row(
            children: [
              Text(
                '${people.length} 位人物',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(width: 10),
              Text(
                '共 ${fmt(photoCount)} 张照片',
                style: TextStyle(color: scheme.outline),
              ),
              const SizedBox(width: 6),
              Tooltip(
                message: '截图里的脸（游戏角色、聊天头像、表情包）默认不显示',
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () {
                    setState(() => hideShots = !hideShots);
                    _save();
                  },
                  icon: Icon(
                    hideShots
                        ? Icons.filter_alt_off_outlined
                        : Icons.filter_alt_outlined,
                    size: 16,
                  ),
                  label: Text(
                    hideShots ? '已隐藏截图中的人物' : '显示截图中的人物',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
              const Spacer(),
              if (job.isBusy) ...[
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  job.isRunning ? '还在补充分析' : '分析已暂停',
                  style: TextStyle(color: scheme.outline, fontSize: 13),
                ),
                TextButton(
                  onPressed: job.isRunning
                      ? () => widget.state.jobs.pause(JobKind.face)
                      : () => widget.state.jobs.start(JobKind.face),
                  child: Text(job.isRunning ? '暂停' : '继续'),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 160,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              childAspectRatio: 0.82,
            ),
            itemCount: people.length,
            itemBuilder: (context, i) {
              final c = people[i];
              final label = labelOf(c, i);
              return KeyedSubtree(
                key: ValueKey('person-${c.id}'),
                child: Column(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => setState(() {
                          viewingId = c.id;
                          viewingSnapshot = c;
                          viewingLabel = label;
                        }),
                        onSecondaryTap: () => _rename(c),
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(80),
                            child: ClusterAvatar(
                              cluster: c,
                              fallbackPath: coverOf(c),
                              size: 300,
                              iconSize: 48,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      '${fmt(c.files.length)} 张',
                      style: TextStyle(color: scheme.outline, fontSize: 12),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: '起名字',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _rename(c),
                          icon: const Icon(Icons.edit_outlined, size: 16),
                        ),
                        IconButton(
                          tooltip: '不是重要人物，隐藏',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            setState(() => hidden.add(c.id));
                            _save();
                          },
                          icon: const Icon(
                            Icons.visibility_off_outlined,
                            size: 16,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 单个「人物」的详情页：按年份分组浏览 + 时间跨度 + 照片分布。
///
/// 之前进去只有一大片照片，没有任何时间线索；上千张的人物根本无从下眼。
/// 这里把时间做成第一层子分类：年份标签 + 分布条 + 明确的起止时间。
class _PersonDetail extends StatefulWidget {
  final FaceCluster cluster;
  final String label;
  final List<MediaFile> files;
  final VoidCallback onBack;
  final void Function(MediaFile) onOpen;
  final void Function(MediaFile) onSelect;
  final VoidCallback onRename;
  const _PersonDetail({
    super.key,
    required this.cluster,
    required this.label,
    required this.files,
    required this.onBack,
    required this.onOpen,
    required this.onSelect,
    required this.onRename,
  });

  @override
  State<_PersonDetail> createState() => _PersonDetailState();
}

class _PersonDetailState extends State<_PersonDetail> {
  int? _year; // null = 全部
  bool _byMonth = false; // 组内再按月分段
  /// 实况筛选：null = 全部，true = 只看实况，false = 只看普通图片
  bool? _motion;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = widget.files;

    // 按年份统计
    // 实况 / 普通先分一次：同一人物里实况照片和普通照片混在一起时，
    // 用户常常想单看“会动的那些”
    final motionCount = all.where((f) => f.isMotion).length;
    final plainCount = all.length - motionCount;
    final base = _motion == null
        ? all
        : (_motion!
              ? all.where((f) => f.isMotion).toList()
              : all.where((f) => !f.isMotion).toList());

    final byYear = <int, List<MediaFile>>{};
    for (final f in base) {
      byYear.putIfAbsent(f.effectiveDate.year, () => []).add(f);
    }
    final years = byYear.keys.toList()..sort((a, b) => b.compareTo(a));
    final shown = _year == null ? base : (byYear[_year] ?? const <MediaFile>[]);
    final maxYear = years.isEmpty ? 1 : byYear[years.first]!.length;

    final spanText = all.isEmpty
        ? ''
        : all.length == 1
        ? _ym(all.first.effectiveDate)
        : '${_ym(all.last.effectiveDate)} — ${_ym(all.first.effectiveDate)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Row(
            children: [
              IconButton(
                tooltip: '返回',
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: ClusterAvatar(
                    cluster: widget.cluster,
                    fallbackPath: all.isEmpty ? '' : all.first.fullPath,
                    size: 36,
                    iconSize: 20,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                widget.label,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(width: 10),
              Text(
                '${fmt(all.length)} 张',
                style: TextStyle(color: scheme.outline),
              ),
              const SizedBox(width: 8),
              Text('·', style: TextStyle(color: scheme.outline)),
              const SizedBox(width: 8),
              Text(
                spanText,
                style: TextStyle(color: scheme.outline, fontSize: 13),
              ),
              const Spacer(),
              if (years.length > 1)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => setState(() => _byMonth = !_byMonth),
                  icon: Icon(
                    _byMonth
                        ? Icons.view_agenda_rounded
                        : Icons.calendar_view_month_rounded,
                    size: 16,
                  ),
                  label: Text(
                    _byMonth ? '按月分段' : '只看时间顺序',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              IconButton(
                tooltip: '改名',
                onPressed: widget.onRename,
                icon: const Icon(Icons.edit_outlined, size: 18),
              ),
            ],
          ),
        ),
        // 年份筛选 + 分布条
        if (years.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _yearChip(
                  '全部',
                  base.length,
                  _year == null,
                  () => setState(() => _year = null),
                ),
                for (final y in years)
                  _yearChip(
                    '$y',
                    byYear[y]!.length,
                    _year == y,
                    () => setState(() => _year = y),
                  ),
              ],
            ),
          ),
        if (motionCount > 0 && plainCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
            child: Row(
              children: [
                _motionChip(
                  '全部',
                  all.length,
                  _motion == null,
                  () => setState(() => _motion = null),
                ),
                const SizedBox(width: 8),
                _motionChip(
                  '实况',
                  motionCount,
                  _motion == true,
                  () => setState(() => _motion = true),
                ),
                const SizedBox(width: 8),
                _motionChip(
                  '普通图片',
                  plainCount,
                  _motion == false,
                  () => setState(() => _motion = false),
                ),
              ],
            ),
          ),
        if (years.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final y in years.reversed)
                  Expanded(
                    child: Tooltip(
                      message: '$y 年 · ${byYear[y]!.length} 张',
                      child: GestureDetector(
                        onTap: () =>
                            setState(() => _year = _year == y ? null : y),
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          height:
                              8 +
                              38 *
                                  math.sqrt(
                                    byYear[y]!.length / maxYear,
                                  ), // 开方压缩：几百张的年份也看得见
                          decoration: BoxDecoration(
                            color: _year == null || _year == y
                                ? scheme.primary.withValues(alpha: 0.75)
                                : scheme.primary.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: _byMonth
              ? _monthList(shown, scheme)
              : PhotoGrid(
                  files: shown,
                  selectedPath: null,
                  onSelect: widget.onSelect,
                  onOpen: widget.onOpen,
                ),
        ),
      ],
    );
  }

  Widget _motionChip(
    String label,
    int count,
    bool selected,
    VoidCallback onTap,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text('$label  $count', style: const TextStyle(fontSize: 12)),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
      selectedColor: scheme.secondaryContainer,
      showCheckmark: false,
    );
  }

  Widget _yearChip(String label, int count, bool selected, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text('$label  $count', style: const TextStyle(fontSize: 12)),
      selected: selected,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
      selectedColor: scheme.primaryContainer,
      showCheckmark: false,
    );
  }

  /// 按月分段：一个月的照片先排成一行缩略图。上千张的人物最缺这种颗粒度。
  Widget _monthList(List<MediaFile> files, ColorScheme scheme) {
    final groups = <String, List<MediaFile>>{};
    for (final f in files) {
      final d = f.effectiveDate;
      final key = '${d.year} 年 ${d.month} 月';
      groups.putIfAbsent(key, () => []).add(f);
    }
    final keys = groups.keys.toList()..sort((a, b) => b.compareTo(a));
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      itemCount: keys.length,
      itemBuilder: (context, i) {
        final k = keys[i];
        final list = groups[k]!;
        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    k,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${list.length} 张',
                    style: TextStyle(color: scheme.outline, fontSize: 12),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 108,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (context, j) {
                    final f = list[j];
                    return GestureDetector(
                      key: ValueKey('month-${f.fullPath}'),
                      onTap: () => widget.onOpen(f),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 108,
                          child: f.isVideo
                              ? const ColoredBox(
                                  color: Colors.black26,
                                  child: Icon(Icons.play_arrow_rounded),
                                )
                              : Image.file(
                                  File(
                                    AppState.thumbOf(f.fullPath) ?? f.fullPath,
                                  ),
                                  fit: BoxFit.cover,
                                  cacheWidth: 216,
                                  errorBuilder: (_, _, _) => const ColoredBox(
                                    color: Colors.black12,
                                    child: Icon(
                                      Icons.broken_image_outlined,
                                      size: 20,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _ym(DateTime d) => '${d.year} 年 ${d.month} 月';
}

// ---------------------------------------------------------------- 相似

class SimilarView extends StatefulWidget {
  final AppState state;
  final void Function(MediaFile) onOpen;
  const SimilarView({super.key, required this.state, required this.onOpen});

  @override
  State<SimilarView> createState() => _SimilarViewState();
}

class _SimilarViewState extends State<SimilarView> {
  // 记录所看那一组的代表路径，列表刷新后按路径重新定位最新的一组照片
  String? viewingKey;
  List<MediaFile>? viewingSnapshot;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final job = state.jobs[JobKind.similarity];
    final scheme = Theme.of(context).colorScheme;

    if (job.state == JobState.idle) {
      return InfoCard(
        icon: Icons.photo_library_outlined,
        title: '找出重复和相似的照片',
        body: '为每张照片计算一个特征值，之后就能找出重复照片、连拍，以及和某张照片相似的图片。',
        actionLabel: '开始计算',
        onAction: () => state.jobs.start(JobKind.similarity),
      );
    }
    if (job.isBusy && job.progress < 0.02) {
      return ListenableBuilder(
        listenable: job,
        builder: (_, _) => ProgressCard(
          job: job,
          onPause: () => state.jobs.pause(JobKind.similarity),
          onResume: () => state.jobs.start(JobKind.similarity),
        ),
      );
    }

    final target = state.similarTarget == null
        ? null
        : state.byPath(state.similarTarget!);
    if (target != null) {
      final results = state.similarTo(target);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
            child: Row(
              children: [
                Text(
                  '与这张照片相似的照片',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(width: 10),
                Text(
                  '${results.length} 张',
                  style: TextStyle(color: scheme.outline),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => state.similarTarget = null,
                  child: const Text('清除'),
                ),
              ],
            ),
          ),
          Expanded(
            child: PhotoGrid(
              files: [target, ...results.map((r) => r.$1)],
              selectedPath: null,
              onSelect: (f) => state.select(f.fullPath),
              onOpen: widget.onOpen,
            ),
          ),
        ],
      );
    }

    if (viewingKey != null) {
      List<MediaFile>? live;
      for (final g in state.duplicateGroups) {
        if (g.isNotEmpty &&
            g
                    .firstWhere(
                      (f) => f.fullPath == viewingKey,
                      orElse: () => g.first,
                    )
                    .fullPath ==
                viewingKey) {
          live = g;
          break;
        }
      }
      final viewing = live ?? viewingSnapshot;
      if (viewing != null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '返回',
                    onPressed: () => setState(() {
                      viewingKey = null;
                      viewingSnapshot = null;
                    }),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  Text(
                    '这一组有 ${viewing.length} 张',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ],
              ),
            ),
            Expanded(
              child: PhotoGrid(
                files: viewing,
                selectedPath: null,
                onSelect: (f) => state.select(f.fullPath),
                onOpen: widget.onOpen,
              ),
            ),
          ],
        );
      }
    }

    if (!state.duplicatesReady) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            SizedBox(height: 14),
            Text('正在整理重复和连拍…', style: TextStyle(fontSize: 14)),
          ],
        ),
      );
    }
    final groups = state.duplicateGroups;
    if (groups.isEmpty && !job.isBusy) {
      return InfoCard(
        icon: Icons.photo_library_outlined,
        title: '没有发现重复或相似的照片',
        body: '已经比较了所有照片。可以在任务里点「重新运行」再算一次，或在某张照片的信息面板里点「找相似」。',
      );
    }
    final partial = job.state == JobState.paused && job.total > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Row(
            children: [
              Text('重复和连拍', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(width: 10),
              Text(
                groups.isEmpty ? '没有发现相似的照片' : '${groups.length} 组',
                style: TextStyle(color: scheme.outline),
              ),
              if (partial) ...[
                const SizedBox(width: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Text(
                    '只比完 ${fmt(job.done)} / ${fmt(job.total)} 张，继续算完更准',
                    style: TextStyle(color: scheme.outline, fontSize: 12),
                  ),
                ),
              ],
              const Spacer(),
              if (job.isBusy) ...[
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: job.isRunning
                      ? () => state.jobs.pause(JobKind.similarity)
                      : () => state.jobs.start(JobKind.similarity),
                  child: Text(job.isRunning ? '暂停计算' : '继续计算'),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            itemCount: groups.length,
            separatorBuilder: (_, _) => const SizedBox(height: 14),
            itemBuilder: (context, i) {
              final g = groups[i];
              final shown = g.take(8).toList();
              return InkWell(
                key: ValueKey('dup-${g.isNotEmpty ? g.first.fullPath : i}'),
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() {
                  viewingKey = g.isNotEmpty ? g.first.fullPath : null;
                  viewingSnapshot = g;
                }),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Row(
                          children: [
                            Text(
                              '${g.length} 张 · ${dayTitle(g.first.effectiveDate)}',
                              style: TextStyle(
                                color: scheme.outline,
                                fontSize: 13,
                              ),
                            ),
                            if (state.groupSharesFingerprint(g)) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '指纹相同',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          for (final f in shown)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: SizedBox(
                                width: 84,
                                height: 84,
                                child: Thumb(item: f),
                              ),
                            ),
                          if (g.length > shown.length)
                            Text(
                              '+${g.length - shown.length}',
                              style: TextStyle(
                                color: scheme.outline,
                                fontSize: 13,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- 图中文字

class TextView extends StatelessWidget {
  final AppState state;
  final void Function(MediaFile) onOpen;
  final VoidCallback onClear;
  const TextView({
    super.key,
    required this.state,
    required this.onOpen,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final job = state.jobs[JobKind.ocr];
    final scheme = Theme.of(context).colorScheme;
    if (job.state == JobState.unavailable &&
        state.ocr.isEmpty &&
        state.ocrLoaded) {
      return InfoCard(
        icon: Icons.text_fields_rounded,
        title: '文字识别暂不可用',
        body: job.note,
      );
    }
    if (!state.ocrLoaded && state.ocr.isEmpty && !job.isBusy) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!job.isBusy && state.ocr.isEmpty) {
      return InfoCard(
        icon: Icons.text_fields_rounded,
        title: switch (job.state) {
          JobState.error => '文字识别失败',
          JobState.done => '暂未识别到文字',
          _ => '读出图片里的文字',
        },
        body: '识别截图和照片中的中英文，之后可以直接搜索文字找到图片。会先识别截图，全程可以暂停。',
        actionLabel: job.state == JobState.idle ? '开始识别' : '重新识别',
        onAction: () => state.jobs.start(JobKind.ocr),
      );
    }
    if (job.isBusy && state.ocr.isEmpty) {
      return ListenableBuilder(
        listenable: job,
        builder: (_, _) => ProgressCard(
          job: job,
          onPause: () => state.jobs.pause(JobKind.ocr),
          onResume: () => state.jobs.start(JobKind.ocr),
        ),
      );
    }
    // 用 visible 而不是 state.files：后者没经过搜索/筛选，
    // 会出现「顶栏说命中 629 张、下面却把 13,182 张全列出来」的错位。
    final files = state.visible;
    final q = state.query.trim().toLowerCase();
    if (files.isEmpty && q.isNotEmpty && !job.isBusy) {
      return InfoCard(
        icon: Icons.search_off_rounded,
        title: '没有找到匹配的文字',
        body: '试试更短的词，或用空格分隔多个关键词。',
        actionLabel: '清除搜索',
        onAction: onClear,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  q.isEmpty ? '含文字的图片' : '搜「${state.query.trim()}」',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                state.ocr.isEmpty ? '还在识别…' : '${fmt(files.length)} 张',
                style: TextStyle(color: scheme.outline),
              ),
              const SizedBox(width: 12),
              if (job.isBusy)
                TextButton(
                  onPressed: job.isRunning
                      ? () => state.jobs.pause(JobKind.ocr)
                      : () => state.jobs.start(JobKind.ocr),
                  child: Text(job.isRunning ? '暂停识别' : '继续识别'),
                )
              else if (q.isEmpty)
                Flexible(
                  child: Text(
                    '用空格分隔多个关键词',
                    style: TextStyle(color: scheme.outline, fontSize: 13),
                  ),
                ),
            ],
          ),
        ),
        // 有搜索词时改成「缩略图 + 命中片段」的列表：网格只能看到图，
        // 看不出是哪段文字命中的，用户会以为没搜对。
        Expanded(
          child: q.isEmpty
              ? PhotoGrid(
                  files: files,
                  selectedPath: null,
                  onSelect: (f) => state.select(f.fullPath),
                  onOpen: onOpen,
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  itemCount: files.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 1),
                  itemBuilder: (context, i) {
                    final f = files[i];
                    final text = state.ocr[f.fullPath] ?? '';
                    return InkWell(
                      key: ValueKey('ocr-${f.fullPath}'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => onOpen(f),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 8,
                          horizontal: 4,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 76,
                              height: 76,
                              child: Thumb(
                                key: ValueKey('ocr-thumb-${f.fullPath}'),
                                item: f,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  OcrSnippet(text: text, q: q),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${f.name} · ${dayTitle(f.effectiveDate)}',
                                    style: TextStyle(
                                      color: scheme.outline,
                                      fontSize: 12,
                                    ),
                                  ),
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
    );
  }
}

/// 「图中文字」的结果片段：裁到命中处前后，命中词高亮。
class OcrSnippet extends StatelessWidget {
  final String text;
  final String q;
  const OcrSnippet({super.key, required this.text, required this.q});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final plain = TextStyle(
      color: scheme.onSurface,
      fontSize: 13,
      height: 1.45,
    );
    final hit = TextStyle(
      color: scheme.primary,
      fontSize: 13,
      height: 1.45,
      fontWeight: FontWeight.w600,
    );
    final terms = q
        .trim()
        .split(RegExp(r'\s+'))
        .where((term) => term.isNotEmpty);
    final pattern = RegExp(
      terms.map(RegExp.escape).join('|'),
      caseSensitive: false,
    );
    final first = pattern.firstMatch(text);
    if (terms.isEmpty || first == null) {
      return Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: plain,
      );
    }
    final start = math.max(0, first.start - 16);
    var end = start + 60;
    if (end > text.length) end = text.length;
    final body = text.substring(start, end).replaceAll(RegExp(r'\s+'), ' ');
    final head = start > 0 ? '…' : '';
    final tail = end < text.length ? '…' : '';
    final spans = <TextSpan>[];
    if (head.isNotEmpty) spans.add(TextSpan(text: head, style: plain));
    var cursor = 0;
    for (final match in pattern.allMatches(body)) {
      if (match.start > cursor)
        spans.add(
          TextSpan(text: body.substring(cursor, match.start), style: plain),
        );
      spans.add(TextSpan(text: match.group(0), style: hit));
      cursor = match.end;
    }
    if (cursor < body.length)
      spans.add(TextSpan(text: body.substring(cursor), style: plain));
    if (tail.isNotEmpty) spans.add(TextSpan(text: tail, style: plain));
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}

// ---------------------------------------------------------------- 大图

class BigPicture extends StatefulWidget {
  final MediaFile item;
  final List<MediaFile> files;
  const BigPicture({super.key, required this.item, this.files = const []});

  @override
  State<BigPicture> createState() => _BigPictureState();
}

class _BigPictureState extends State<BigPicture> {
  bool showCaption = true;
  late final List<MediaFile> _files;
  late int _index;
  Timer? _prefetch;

  @override
  void initState() {
    super.initState();
    final position = widget.files.indexWhere(
      (file) => file.fullPath == widget.item.fullPath,
    );
    _files = position < 0 ? [widget.item] : widget.files;
    _index = position < 0 ? 0 : position;
    _schedulePreview(1);
  }

  /// 预先把前后两张的缩略图解码好，切图时先顶上来，不会先黑一下。
  void _schedulePreview(int direction) {
    _prefetch?.cancel();
    final targets = <File>[];
    for (final d in [direction, -direction]) {
      final i = _index + d;
      if (i < 0 || i >= _files.length || _files[i].isVideo) continue;
      final path = AppState.thumbOf(_files[i].fullPath);
      if (path != null) targets.add(File(path));
    }
    if (targets.isEmpty) return;
    _prefetch = Timer(const Duration(milliseconds: 120), () {
      for (final file in targets) {
        unawaited(precacheImage(FileImage(file), context, onError: (_, _) {}));
      }
    });
  }

  @override
  void dispose() {
    _prefetch?.cancel();
    super.dispose();
  }

  void _move(int offset) {
    final next = _index + offset;
    if (next < 0 || next >= _files.length) return;
    setState(() {
      _index = next;
      showCaption = true;
    });
    _schedulePreview(offset);
  }

  Future<void> _openOriginal(MediaFile item) async {
    try {
      final result = await Process.run('open', [item.fullPath]);
      if (result.exitCode == 0) return;
    } on ProcessException {
      if (!mounted) return;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法打开原文件，请检查文件是否已移动或磁盘是否已连接')),
      );
    }
  }

  Widget _fallback(MediaFile item) => Center(
    child: FilledButton.icon(
      onPressed: () => _openOriginal(item),
      icon: Icon(
        item.isVideo ? Icons.play_arrow_rounded : Icons.open_in_new_rounded,
      ),
      label: Text(item.isVideo ? '用系统播放器播放' : '无法预览，用系统应用打开'),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final item = _files[_index];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: GestureDetector(
          onTap: () => setState(() => showCaption = !showCaption),
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              fit: StackFit.expand,
              children: [
                if (item.isVideo)
                  _fallback(item)
                else
                  LayoutBuilder(
                    builder: (context, constraints) {
                      // 别再全尺寸解码原图：一张 4000×3000 的照片解出来要几百毫秒到
                      // 一秒多，期间整屏是纯黑的。按屏幕宽度（Retina 物理像素）解码，
                      // 底下先铺一张已经缓存好的缩略图，切图时立刻就看得见。
                      final dpr = MediaQuery.devicePixelRatioOf(context);
                      final target = (constraints.maxWidth * dpr).round().clamp(
                        640,
                        2560,
                      );
                      final thumb = AppState.thumbOf(item.fullPath);
                      return InteractiveViewer(
                        key: ValueKey(item.fullPath),
                        maxScale: 6,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (thumb != null)
                              Image.file(
                                File(thumb),
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) =>
                                    const SizedBox.shrink(),
                              ),
                            Image.file(
                              File(item.fullPath),
                              fit: BoxFit.contain,
                              cacheWidth: target,
                              frameBuilder: (_, child, frame, synchronous) {
                                if (synchronous) return child;
                                if (frame == null)
                                  return const SizedBox.shrink();
                                // 缩略图已经顶在下面，原图解好后淡入，避免突然闪一下
                                return TweenAnimationBuilder<double>(
                                  tween: Tween(begin: 0, end: 1),
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOut,
                                  builder: (_, v, c) =>
                                      Opacity(opacity: v, child: c),
                                  child: child,
                                );
                              },
                              errorBuilder: (_, _, _) => _fallback(item),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                if (showCaption && _index > 0)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: IconButton.filledTonal(
                      tooltip: '上一张（←）',
                      onPressed: () => _move(-1),
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                  ),
                if (showCaption && _index + 1 < _files.length)
                  Align(
                    alignment: Alignment.centerRight,
                    child: IconButton.filledTonal(
                      tooltip: '下一张（→）',
                      onPressed: () => _move(1),
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ),
                if (showCaption)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                      color: Colors.black.withValues(alpha: 0.55),
                      child: Row(
                        children: [
                          if (_files.length > 1)
                            Text(
                              '${_index + 1} / ${_files.length}    ',
                              style: const TextStyle(color: Colors.white70),
                            ),
                          Expanded(
                            child: Text(
                              item.name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            '${dayTitle(item.effectiveDate)}   ${item.sizeText}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Positioned(
                  top: 14,
                  left: 14,
                  child: IconButton(
                    tooltip: '关闭',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black.withValues(alpha: 0.45),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 设置

class SettingsView extends StatefulWidget {
  final AppState state;
  final void Function(String) onToast;
  const SettingsView({super.key, required this.state, required this.onToast});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  List<StorageItem>? items;
  late List<MediaFile> _library;
  late bool _busy;
  String _dimension = '类型';
  int _request = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _library = widget.state.files;
    _busy = widget.state.jobs.anyRunning;
    _loadSizes();
  }

  @override
  void didUpdateWidget(SettingsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final finished = _busy && !widget.state.jobs.anyRunning;
    _busy = widget.state.jobs.anyRunning;
    if (finished || !identical(_library, widget.state.files)) {
      _library = widget.state.files;
      _loadSizes();
    }
  }

  Future<void> _loadSizes() async {
    final request = ++_request;
    setState(() => _loading = true);
    await Future.wait([
      widget.state.prepareStorage().then((_) {
        if (mounted && request == _request) setState(() {});
      }),
      widget.state.storageItems().then((result) {
        if (mounted && request == _request) setState(() => items = result);
      }),
    ]);
    if (mounted && request == _request) setState(() => _loading = false);
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return r ?? false;
  }

  static const _clearInfo = <String, List<String>>{
    'index': ['删除照片索引？', '只删索引文件。照片清单还在，下次打开会重新扫描一遍（约 20 秒）。照片原图不受影响。'],
    'hashes': ['删除相似度特征？', '删掉后「相似」页会空着，需要重新计算（约 3 分钟）。照片原图不受影响。'],
    'ocr': ['删除图中文字？', '删掉后「图中文字」页会空着，需要重新识别（约 15 分钟）。照片原图不受影响。'],
    'thumbs': ['删除缩略图缓存？', '删掉后浏览会先空白一下再逐张重建，滚动会暂时变慢。照片原图不受影响。'],
    'faces': [
      '删除人脸分析结果？',
      '只删人脸库、人物分组和人脸封面。照片索引、缩略图、图中文字都保留，当前页面不会退出。'
          '之后重新分析约 20 分钟，人物名字需要重新起。照片原图不受影响。',
    ],
    'covers': ['删除人脸封面？', '只删裁好的人头小图，人物页会回落到用组内照片当封面。重新分析后会再生成。'],
    'export': ['删除导出副本？', '只删之前导出的压缩副本文件夹（图片／相册导出），原图和其它数据都不动。需要时重新导出即可。'],
  };

  /// 单项删除：删什么就是什么，不清空其它数据，界面不跳转。
  Future<void> _clearOne(String key) async {
    final state = widget.state;
    if (!state.canClearCache) {
      widget.onToast('还有任务在运行，请先在「任务」里暂停');
      return;
    }
    final info = _clearInfo[key];
    if (info == null) return;
    final ok = await _confirm(info[0], info[1], '删除');
    if (!ok) return;
    final complete = await state.clearStorage(key);
    if (!mounted) return;
    widget.onToast(complete ? '已删除' : '未能完成删除，请检查任务状态和文件权限');
    _loadSizes();
  }

  /// 清空缓存：索引、相似度、图中文字、缩略图；人脸分析结果保留，停在当前页。
  Future<void> _clearCache() async {
    final state = widget.state;
    if (!state.canClearCache) {
      widget.onToast('还有任务在运行，请先在「任务」里暂停');
      return;
    }
    final bytes =
        items
            ?.where((item) => item.clearable)
            .fold<int>(0, (sum, item) => sum + item.bytes) ??
        0;
    final ok = await _confirm(
      '清空缓存？',
      '会删除照片索引、相似度特征、图中文字和缩略图缓存，共 ${fmtBytes(bytes)}。'
          '人脸分析结果会保留。之后需要重新扫描（约 20 秒），相似度和图中文字可以按需重算。照片原图不受影响。',
      '清空缓存',
    );
    if (!ok) return;
    var complete = true;
    for (final key in ['index', 'hashes', 'ocr', 'thumbs']) {
      if (!await state.clearStorage(key)) {
        complete = false;
        break;
      }
    }
    if (!mounted) return;
    widget.onToast(complete ? '缓存已清空' : '清理未完成，请检查任务状态和文件权限');
    _loadSizes();
  }

  /// 清除全部数据：出厂化——数据、设置、备份记录全清，回到第一次打开的样子。
  Future<void> _clearAll() async {
    final state = widget.state;
    if (!state.canClearCache) {
      widget.onToast('还有任务在运行，请先在「任务」里暂停');
      return;
    }
    final ok = await _confirm(
      '恢复出厂状态？',
      '会删除索引、相似度、图中文字（含备份）、缩略图、人脸分析结果、人物名字与人脸封面、'
          '导出副本和网盘备份记录，并把设置恢复默认（照片文件夹、主题、自动分析开关都要重选）。'
          '清完会回到第一次打开时的引导页，并重新问你「先做哪些准备工作」。照片原图不受影响。',
      '全部清除',
    );
    if (!ok) return;
    await state.factoryReset();
    if (!mounted) return;
    widget.onToast('已恢复出厂状态，请重新选择照片文件夹');
    _loadSizes();
  }

  Future<void> _rebuild() async {
    final state = widget.state;
    if (!state.canClearCache) {
      widget.onToast('还有任务在运行，请先在「任务」里暂停');
      return;
    }
    final ok = await _confirm(
      '重新建立索引？',
      '会清空现有索引并重新扫描照片文件夹（约 20 秒），相似度和图中文字也会重新计算。人脸分析结果会保留。',
      '重新建立',
    );
    if (!ok) return;
    await state.clearCache();
    state.checkForNewPhotos();
  }

  Widget _section(BuildContext context, String title, List<Widget> children) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: scheme.outline,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
            ),
            // 同一块底色里塞了 ListTile/SwitchListTile，得给它们一个透明 Material，
            // 否则水波纹被这层底色盖住（debug 下断言报 ListTile ink 不可见）。
            child: Material(
              type: MaterialType.transparency,
              child: Column(children: children),
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    String value, {
    Widget? trailing,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Text(label, style: const TextStyle(fontSize: 14)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              style: TextStyle(color: scheme.outline, fontSize: 14),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _metric(BuildContext context, String title, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _breakdown(BuildContext context) {
    final state = widget.state;
    final total = state.totalPhotoBytes;
    final scheme = Theme.of(context).colorScheme;
    final entries = switch (_dimension) {
      '类型' => state.bytesByKind.entries,
      '格式' => state.bytesByFormat.entries,
      '文件夹' => state.bytesByFolder(),
      '年份' => state.bytesByYear(n: 8),
      '设备' => state.bytesByDevice(),
      _ => const <MapEntry<String, int>>[],
    };
    double fraction(int bytes) => total == 0 ? 0 : bytes / total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final name in const [
              '类型',
              '格式',
              '文件夹',
              '年份',
              '月份',
              '设备',
              '大文件',
            ])
              ChoiceChip(
                label: Text(name),
                showCheckmark: false,
                selected: name == _dimension,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _dimension = name),
              ),
          ],
        ),
        const SizedBox(height: 8),
        for (final entry in entries)
          _barRow(
            context,
            _dimension == '格式'
                ? entry.key.replaceFirst('.', '').toUpperCase()
                : entry.key,
            entry.value,
            fraction(entry.value),
            _dimension == '类型'
                ? '${fmt(state.countsByKind[entry.key]!)} 项'
                : '${(fraction(entry.value) * 100).toStringAsFixed(1)}%',
          ),
        if (_dimension == '月份')
          for (final month in state.bytesByMonth(n: 8))
            _barRow(
              context,
              month.month,
              month.bytes,
              fraction(month.bytes),
              '${fmt(month.count)} 项',
            ),
        if (_dimension == '设备' && entries.isEmpty) const Text('没有可统计的照片设备'),
        if (_dimension == '大文件')
          for (final file in state.biggestFiles())
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                file.isVideo ? Icons.videocam_outlined : Icons.image_outlined,
              ),
              title: Text(
                file.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                file.relPath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Text(fmtBytes(file.size)),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      BigPicture(item: file, files: state.biggestFiles()),
                ),
              ),
            ),
        const SizedBox(height: 6),
        Text(switch (_dimension) {
          '类型' =>
            '${fmt(state.files.length)} 项 · ${fmt(state.geoCoverage.located)} 项带定位 · 约 ${state.geoCoverage.grids} 个地点片区',
          '年份' ||
          '月份' => '显示最近 8 个有记录的${_dimension == '年份' ? '年份' : '月份'}，占比按全部原件计算',
          '大文件' => '按大小列出前 5 项，点击预览原件',
          '格式' => '列出占用最大的 6 种格式，占比按全部原件计算',
          _ => '列出占用最大的 5 项，占比按全部原件计算',
        }, style: TextStyle(color: scheme.outline, fontSize: 12)),
        if (state.jobs.anyRunning)
          ListenableBuilder(
            listenable: state.jobs,
            builder: (context, _) {
              final usage = state.engineUsage;
              if (usage.procs == 0) return const SizedBox.shrink();
              return _row(
                context,
                '运行中引擎',
                '${usage.procs} 个进程 · CPU ${usage.cpu.toStringAsFixed(0)}% · 内存 ${fmtBytes(usage.memKb * 1024)}',
              );
            },
          ),
        const Divider(height: 20),
      ],
    );
  }

  /// 一行带占比条的数据：比纯文字更容易一眼看出“谁占得最多”。
  Widget _barRow(
    BuildContext context,
    String label,
    int bytes,
    double frac,
    String sub,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final f = frac.clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Tooltip(
              message: label,
              child: Text(
                label,
                style: const TextStyle(fontSize: 13),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: f,
                minHeight: 8,
                backgroundColor: scheme.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation(
                  scheme.primary.withValues(alpha: 0.55),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 74,
            child: Text(
              fmtBytes(bytes),
              textAlign: TextAlign.right,
              style: TextStyle(color: scheme.outline, fontSize: 12),
            ),
          ),
          SizedBox(
            width: 84,
            child: Text(
              sub,
              textAlign: TextAlign.right,
              style: TextStyle(color: scheme.outline, fontSize: 12),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  String _time(DateTime? t) => t == null
      ? '—'
      : '${t.year}/${t.month}/${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final scheme = Theme.of(context).colorScheme;
    final scan = state.jobs[JobKind.scan];
    final cacheBytes = (items ?? [])
        .where((item) => item.clearable)
        .fold<int>(0, (sum, item) => sum + item.bytes);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 24, 28),
      children: [
        _section(context, '外观', [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                const Text('主题', style: TextStyle(fontSize: 14)),
                const Spacer(),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'system',
                      icon: Icon(Icons.brightness_auto_outlined, size: 16),
                      label: Text('跟随系统'),
                    ),
                    ButtonSegment(
                      value: 'dark',
                      icon: Icon(Icons.dark_mode_outlined, size: 16),
                      label: Text('深海'),
                    ),
                    ButtonSegment(
                      value: 'light',
                      icon: Icon(Icons.light_mode_outlined, size: 16),
                      label: Text('白天'),
                    ),
                  ],
                  selected: {state.themeMode},
                  showSelectedIcon: false,
                  style: ButtonStyle(visualDensity: VisualDensity.compact),
                  onSelectionChanged: (v) => state.setThemeMode(v.first),
                ),
              ],
            ),
          ),
        ]),
        _section(context, '索引', [
          _row(
            context,
            '照片文件夹',
            state.root.isEmpty ? '未选择' : state.root,
            trailing: scan.isRunning
                ? null
                : TextButton(
                    onPressed: () => _changeFolder(context),
                    child: const Text('更换'),
                  ),
          ),
          _row(
            context,
            '照片数量',
            state.files.isEmpty ? '—' : '${fmt(state.files.length)} 个文件',
          ),
          _row(context, '索引建立于', _time(state.indexCreatedAt)),
          _row(
            context,
            '最近更新',
            state.indexUpdatedAt == null
                ? '—'
                : '${_time(state.indexUpdatedAt)}${state.lastScanMessage == null ? '' : ' · ${state.lastScanMessage}'}',
          ),
          Row(
            children: [
              FilledButton.tonalIcon(
                onPressed: scan.isRunning ? null : state.checkForNewPhotos,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('检查新增照片'),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: state.canClearCache ? _rebuild : null,
                icon: const Icon(Icons.build_rounded, size: 18),
                label: const Text('重新建立索引'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '打开应用时直接使用已有索引，不用等待。随后会在后台快速检查新增或变动的照片，只处理有变化的部分。',
            style: TextStyle(color: scheme.outline, fontSize: 12),
          ),
        ]),
        _section(context, '空间占用', [
          Row(
            children: [
              Expanded(
                child: _metric(
                  context,
                  '照片与视频原件',
                  state.storageReady ? fmtBytes(state.totalPhotoBytes) : '统计中…',
                ),
              ),
              Expanded(
                child: _metric(
                  context,
                  '可清理缓存',
                  items == null ? '统计中…' : fmtBytes(cacheBytes),
                ),
              ),
              IconButton(
                tooltip: '刷新空间占用',
                onPressed: _loading ? null : _loadSizes,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (state.storageReady) _breakdown(context),
          if (items == null)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('正在统计本机缓存和导出副本…'),
            )
          else ...[
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('管理缓存与导出副本', style: TextStyle(fontSize: 14)),
              children: [
                for (final item in items!)
                  if (item.bytes > 0)
                    _row(
                      context,
                      item.label,
                      fmtBytes(item.bytes),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (item.hint.isNotEmpty)
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 250),
                              child: Text(
                                item.hint,
                                style: TextStyle(
                                  color: scheme.outline,
                                  fontSize: 12,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          if (item.deletable)
                            TextButton(
                              onPressed: state.canClearCache
                                  ? () => _clearOne(item.key)
                                  : null,
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                foregroundColor: scheme.outline,
                              ),
                              child: const Text(
                                '删除',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                    ),
              ],
            ),
            _row(
              context,
              '缓存清理',
              '保留原件、人脸分析和导出副本',
              trailing: TextButton.icon(
                onPressed: state.canClearCache && !_loading && cacheBytes > 0
                    ? _clearCache
                    : null,
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: const Text('清空缓存'),
              ),
            ),
            _row(
              context,
              '恢复出厂状态',
              '数据 + 设置全清，回到第一次打开',
              trailing: TextButton(
                onPressed: state.canClearCache ? _clearAll : null,
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                child: const Text('清除全部数据'),
              ),
            ),
            if (!state.canClearCache)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '有任务正在运行，暂停后才能清理。',
                  style: TextStyle(color: scheme.outline, fontSize: 12),
                ),
              ),
          ],
        ]),
        _section(context, '识别', [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('照片文字识别用精确模式', style: TextStyle(fontSize: 14)),
            subtitle: Text(
              '截图始终用精确模式（缩到 1024 像素）。照片默认用快速模式（缩到 640 像素），速度约快一半；开启后照片也用精确模式，全量识别会多花约 4 分钟。',
              style: TextStyle(color: scheme.outline, fontSize: 12),
            ),
            value: state.accuratePhotos,
            onChanged: state.setAccuratePhotos,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('并行强度', style: TextStyle(fontSize: 14)),
            subtitle: Text(
              '决定同时开多少进程/线程。换到性能一般的电脑或手机时调低，发热和卡顿会明显减少；当前 ${state.parallelism == 0 ? '自动（${state.effectiveParallelism}）' : state.parallelism.toString()}',
              style: TextStyle(color: scheme.outline, fontSize: 12),
            ),
            trailing: DropdownButton<int>(
              value: state.parallelism,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 0, child: Text('自动')),
                DropdownMenuItem(value: 2, child: Text('2')),
                DropdownMenuItem(value: 4, child: Text('4')),
                DropdownMenuItem(value: 6, child: Text('6')),
                DropdownMenuItem(value: 8, child: Text('8')),
              ],
              onChanged: (v) {
                if (v != null) state.setParallelism(v);
              },
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('自动生成缩略图', style: TextStyle(fontSize: 14)),
            subtitle: Text(
              '默认关闭。打开后扫描完成会在后台补小图（最长边 480，约 43 KB/张，全量约 700~800 MB），'
              '浏览滚动不再反复解码原图，明显更顺；会和其它任务排队，不抢 CPU。',
              style: TextStyle(color: scheme.outline, fontSize: 12),
            ),
            value: state.autoThumbs,
            onChanged: state.setAutoThumbs,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('缩略图进度', style: TextStyle(fontSize: 14)),
            subtitle: ListenableBuilder(
              listenable: state.jobs[JobKind.thumbs],
              builder: (context, _) {
                final job = state.jobs[JobKind.thumbs];
                return Text(
                  job.isBusy
                      ? '${fmt(job.done)} / ${fmt(job.total)} 张'
                      : '${fmt(job.done)} 张已生成',
                  style: TextStyle(color: scheme.outline, fontSize: 12),
                );
              },
            ),
            trailing: TextButton(
              onPressed: state.jobs[JobKind.thumbs].state == JobState.running
                  ? () => state.jobs.pause(JobKind.thumbs)
                  : () => state.jobs.start(JobKind.thumbs),
              child: Text(
                state.jobs[JobKind.thumbs].state == JobState.running
                    ? '暂停'
                    : '立即生成',
              ),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('扫描后自动开始分析', style: TextStyle(fontSize: 14)),
            subtitle: Text(
              '默认关闭。打开后扫描或检查新增照片会接着算相似度、识别文字、分析人脸；关着也不会在后台偷偷跑，随时能在「任务」页手动开始。',
              style: TextStyle(color: scheme.outline, fontSize: 12),
            ),
            value: state.autoAnalyze,
            onChanged: state.setAutoAnalyze,
          ),
        ]),
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(
            '菜鱼照片小助手只读取照片，不会修改或删除原图。',
            style: TextStyle(color: scheme.outline, fontSize: 12),
          ),
        ),
      ],
    );
  }

  Future<void> _changeFolder(BuildContext context) async {
    final state = widget.state;
    final controller = TextEditingController(text: state.root);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('照片所在的文件夹'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '/Users/你/Pictures/相册'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('扫描'),
          ),
        ],
      ),
    );
    final path = result?.trim() ?? '';
    if (path.isEmpty || !context.mounted) return;
    if (!Directory(path).existsSync()) {
      widget.onToast('找不到文件夹：$path');
      return;
    }
    await state.setRoot(path);
    state.checkForNewPhotos();
  }
}

// ---------------------------------------------------------------- 导出与备份

/// 导出压缩副本 + 云端备份。原图一张都不动，所有产物写到
/// ~/Pictures/相册导出/<时间>/，之后可以一键打包成 zip 交给网盘。
class ExportView extends StatefulWidget {
  final AppState state;
  final void Function(String) onToast;
  const ExportView({super.key, required this.state, required this.onToast});

  @override
  State<ExportView> createState() => _ExportViewState();
}

class _ExportViewState extends State<ExportView> {
  late List<int> _years;
  Map<int, String> _names = {};
  AppState get s => widget.state;

  @override
  void initState() {
    super.initState();
    final set = <int>{
      for (final f in s.files)
        if (f.isImage) f.effectiveDate.year,
    };
    _years = set.toList()..sort((a, b) => b.compareTo(a));
    _loadNames();
    s.refreshCloudBackup();
  }

  Future<void> _loadNames() async {
    try {
      final f = File('${EnginePaths.supportDir}/people.json');
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      final raw = (j['names'] as Map<String, dynamic>? ?? {});
      if (!mounted) return;
      setState(
        () => _names = {
          for (final e in raw.entries) int.parse(e.key): e.value as String,
        },
      );
    } catch (_) {}
  }

  String _personLabel(FaceCluster c, int index) {
    final n = _names[c.id];
    if (n != null && n.isNotEmpty) return n;
    return '人物 ${index + 1}';
  }

  /// 估算导出体积。比例来自实机实测：2048px/q0.85 约压到 17%，
  /// 1080px 约 6%，原尺寸只重编码约 72%。质量越高压得越少。
  ({int count, int inBytes, int outBytes}) _estimate() {
    final targets = s.exportTargets();
    final inBytes = targets.fold<int>(0, (a, f) => a + f.size);
    double ratio;
    if (s.exportPx == 0) {
      ratio = 0.72;
    } else if (s.exportPx <= 1080) {
      ratio = 0.06;
    } else if (s.exportPx <= 1600) {
      ratio = 0.12;
    } else {
      ratio = 0.17;
    }
    ratio *= (s.exportQuality / 0.85).clamp(0.55, 1.6);
    return (
      count: targets.length,
      inBytes: inBytes,
      outBytes: (inBytes * ratio).round(),
    );
  }

  Future<void> _openPath(String path) async {
    try {
      await Process.run('open', [path]);
    } catch (_) {}
  }

  Future<void> _zip() async {
    final zip = await s.makeExportZip();
    if (!mounted) return;
    widget.onToast(
      zip == null ? '打包失败，请检查目录、写入权限和可用空间' : 'ZIP 已校验：${zip.split('/').last}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final job = s.jobs[JobKind.export];
    return ListenableBuilder(
      listenable: Listenable.merge([s, job]),
      builder: (context, _) {
        final est = _estimate();
        final locked = job.isRunning || s.exportArchiving;
        final people = [...s.clusters]
          ..sort((a, b) => b.count.compareTo(a.count));
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _card(context, '导出压缩副本', [
                    Text(
                      '把选中的照片压小写出一份副本，方便发给别人或存到网盘。原图一张都不动。',
                      style: TextStyle(color: scheme.outline, fontSize: 13),
                    ),
                    const SizedBox(height: 14),
                    _label(context, '范围'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _chip(
                          '全部照片',
                          s.exportScope == 'all',
                          locked
                              ? null
                              : () => setState(() {
                                  s.exportScope = 'all';
                                  s.saveExportPrefs();
                                }),
                          count: s.imageCount,
                        ),
                        _chip(
                          '实况静态图',
                          s.exportScope == 'motion',
                          locked
                              ? null
                              : () => setState(() {
                                  s.exportScope = 'motion';
                                  s.saveExportPrefs();
                                }),
                          count: s.motionCount,
                        ),
                        _chip(
                          '按年份',
                          s.exportScope == 'year',
                          locked
                              ? null
                              : () => setState(() {
                                  s.exportScope = 'year';
                                  s.exportYear ??= _years.isEmpty
                                      ? null
                                      : _years.first;
                                  s.saveExportPrefs();
                                }),
                        ),
                        _chip(
                          '按人物',
                          s.exportScope == 'person',
                          locked
                              ? null
                              : () => setState(() {
                                  s.exportScope = 'person';
                                  s.exportCluster ??= people.isEmpty
                                      ? null
                                      : people.first.id;
                                  s.saveExportPrefs();
                                }),
                        ),
                      ],
                    ),
                    if (s.exportScope == 'year' && _years.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final y in _years.take(12))
                            _chip(
                              '$y 年',
                              s.exportYear == y,
                              locked
                                  ? null
                                  : () => setState(() {
                                      s.exportYear = y;
                                      s.saveExportPrefs();
                                    }),
                              count: s.files
                                  .where((f) => f.effectiveDate.year == y)
                                  .length,
                            ),
                        ],
                      ),
                    ],
                    if (s.exportScope == 'person') ...[
                      const SizedBox(height: 10),
                      if (people.isEmpty)
                        Text(
                          '还没有人物分组，先在「人物」里跑一次人脸分析',
                          style: TextStyle(color: scheme.outline, fontSize: 13),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (var i = 0; i < people.take(10).length; i++)
                              _chip(
                                _personLabel(people[i], i),
                                s.exportCluster == people[i].id,
                                locked
                                    ? null
                                    : () => setState(() {
                                        s.exportCluster = people[i].id;
                                        s.saveExportPrefs();
                                      }),
                                count: people[i].count,
                              ),
                          ],
                        ),
                    ],
                    const SizedBox(height: 16),
                    _label(context, '长边'),
                    SegmentedButton<int>(
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        textStyle: const TextStyle(fontSize: 13),
                      ),
                      segments: const [
                        ButtonSegment(value: 1080, label: Text('1080 px')),
                        ButtonSegment(value: 2048, label: Text('2048 px')),
                        ButtonSegment(value: 0, label: Text('原尺寸')),
                      ],
                      selected: {s.exportPx},
                      onSelectionChanged: locked
                          ? null
                          : (v) => setState(() {
                              s.exportPx = v.first;
                              s.saveExportPrefs();
                            }),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        SizedBox(
                          width: 56,
                          child: Text(
                            '质量',
                            style: TextStyle(
                              color: scheme.outline,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Slider(
                            value: s.exportQuality,
                            min: 0.6,
                            max: 0.95,
                            divisions: 7,
                            label: '${(s.exportQuality * 100).round()}%',
                            onChanged: locked
                                ? null
                                : (v) => setState(() => s.exportQuality = v),
                            onChangeEnd: locked
                                ? null
                                : (_) => s.saveExportPrefs(),
                          ),
                        ),
                        SizedBox(
                          width: 44,
                          child: Text(
                            '${(s.exportQuality * 100).round()}%',
                            textAlign: TextAlign.right,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '保留拍摄时间、地点和参数',
                            style: TextStyle(
                              fontSize: 13,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        Switch(
                          value: s.exportKeepMeta,
                          onChanged: locked
                              ? null
                              : (v) => setState(() {
                                  s.exportKeepMeta = v;
                                  s.saveExportPrefs();
                                }),
                        ),
                      ],
                    ),
                    const Divider(height: 18),
                    Row(
                      children: [
                        Icon(
                          Icons.insights_rounded,
                          size: 16,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: '${fmt(est.count)} 张  ·  ',
                                  style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                    fontSize: 13,
                                  ),
                                ),
                                TextSpan(
                                  text: fmtBytes(est.inBytes),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                const TextSpan(text: '  →  '),
                                TextSpan(
                                  text: '约 ${fmtBytes(est.outBytes)}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                    color: scheme.primary,
                                  ),
                                ),
                                TextSpan(
                                  text: '（按实测压缩率估算，截图多的年份会偏大）',
                                  style: TextStyle(
                                    color: scheme.outline,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _progress(context, job, est.count > 0),
                  ]),
                  _card(context, '本地 ZIP 与上传记录', [
                    Text(
                      '压缩副本打包到桌面，并校验 ZIP 后才会显示为完成。菜鱼不会自动上传。',
                      style: TextStyle(
                        color: scheme.outline,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: s.canArchiveExport ? _zip : null,
                          icon: s.exportArchiving
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.folder_zip_outlined, size: 18),
                          label: Text(s.exportArchiving ? '正在打包并校验…' : '打包到桌面'),
                        ),
                        const SizedBox(width: 10),
                        if (s.exportDir != null)
                          TextButton.icon(
                            onPressed: () => _openPath(s.exportDir!),
                            icon: const Icon(
                              Icons.folder_open_rounded,
                              size: 18,
                            ),
                            label: const Text('打开导出目录'),
                          ),
                      ],
                    ),
                    if (s.exportZipPath case final path?)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: SelectionArea(
                          child: Text(
                            '已校验：$path',
                            style: TextStyle(
                              color: scheme.outline,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 6),
                    _cloudRow(context),
                    if (s.cloudQueue.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        '上传队列（${s.cloudQueue.length}）',
                        style: TextStyle(
                          color: scheme.outline,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final e in s.cloudQueue.reversed.take(6))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Icon(
                                e['status'] == 'uploaded'
                                    ? Icons.cloud_done_rounded
                                    : Icons.cloud_queue_rounded,
                                size: 15,
                                color: e['status'] == 'uploaded'
                                    ? scheme.primary
                                    : scheme.outline,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  e['name'] as String? ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ),
                              Text(
                                fmtBytes((e['bytes'] as num?)?.toInt() ?? 0),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: scheme.outline,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                e['status'] == 'uploaded' ? '已上传' : '待上传',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: e['status'] == 'uploaded'
                                      ? scheme.primary
                                      : scheme.error,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ]),
                  _card(context, '几点说明', [
                    _note(
                      context,
                      Icons.info_outline_rounded,
                      '只写副本。原始文件不改名、不覆盖、不删除，导错了删掉导出目录就行。',
                    ),
                    _note(
                      context,
                      Icons.motion_photos_on_outlined,
                      '实况照片只导出静态图那部分，视频段不会进副本。',
                    ),
                    _note(
                      context,
                      Icons.hdr_off_rounded,
                      'HEIC 会转成 JPEG：兼容性最好，但动态范围和色深会掉一点。',
                    ),
                    _note(
                      context,
                      Icons.repeat_rounded,
                      '应用保持打开时可暂停和继续。新建批次会使用新目录，旧副本不会覆盖。',
                    ),
                  ]),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _progress(BuildContext context, Job job, bool hasTargets) {
    final scheme = Theme.of(context).colorScheme;
    final idle =
        job.state == JobState.idle ||
        job.state == JobState.done ||
        job.state == JobState.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (idle)
              FilledButton.icon(
                onPressed: hasTargets && !s.exportArchiving
                    ? () => s.jobs.start(JobKind.export)
                    : null,
                icon: const Icon(Icons.compress_rounded, size: 18),
                label: Text(
                  job.state == JobState.done
                      ? '新建导出批次'
                      : job.state == JobState.error
                      ? '重试导出'
                      : '开始导出',
                ),
              )
            else
              job.isRunning
                  ? OutlinedButton.icon(
                      onPressed: job.stopRequested
                          ? null
                          : () => s.jobs.pause(JobKind.export),
                      icon: const Icon(Icons.pause_rounded, size: 18),
                      label: const Text('暂停'),
                    )
                  : FilledButton.icon(
                      onPressed: s.exportArchiving || !hasTargets
                          ? null
                          : () => s.jobs.start(JobKind.export),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('继续'),
                    ),
            const SizedBox(width: 10),
            if (job.note.isNotEmpty)
              Expanded(
                child: Text(
                  job.note,
                  style: TextStyle(
                    color: job.state == JobState.error
                        ? scheme.error
                        : scheme.outline,
                    fontSize: 12,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (!job.isRunning && job.state != JobState.idle)
              TextButton.icon(
                onPressed: s.exportArchiving ? null : s.resetExportBatch,
                icon: const Icon(Icons.restart_alt_rounded, size: 16),
                label: const Text('重置', style: TextStyle(fontSize: 12)),
              ),
          ],
        ),
        if (job.isBusy || job.state == JobState.done) ...[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: job.progress,
              minHeight: 8,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                '${fmt(job.done)} / ${fmt(job.total)} 张',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              if (job.rate != null) ...[
                const SizedBox(width: 10),
                Text(
                  '${job.rate!.toStringAsFixed(0)} 张/秒',
                  style: TextStyle(fontSize: 12, color: scheme.outline),
                ),
              ],
              if (job.remaining != null && job.remaining!.inSeconds > 0) ...[
                const SizedBox(width: 10),
                Text(
                  '剩余约 ${Job.formatDuration(job.remaining!)}',
                  style: TextStyle(fontSize: 12, color: scheme.outline),
                ),
              ],
              const Spacer(),
              if (s.exportOutBytes > 0)
                Text(
                  '已写出 ${fmtBytes(s.exportOutBytes)} · 省下 ${(s.exportSavedRatio * 100).round()}%',
                  style: TextStyle(fontSize: 12, color: scheme.primary),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _cloudRow(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = s.cloudBackup;
    if (c == null) {
      return Text(
        '还没有云端备份记录。导出并打包后告诉我，我来传。',
        style: TextStyle(color: scheme.outline, fontSize: 12),
      );
    }
    final link = c['share_url'] as String?;
    final at = c['uploaded_at'] as String? ?? '';
    final name = c['file_name'] as String? ?? '备份包';
    final size = (c['size'] as num?)?.toInt() ?? 0;
    final count = (c['count'] as num?)?.toInt() ?? 0;
    final path = c['remote_path'] as String? ?? '';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_done_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                '最近一次云端备份',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              const Spacer(),
              Text(at, style: TextStyle(color: scheme.outline, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '$name  ·  ${fmtBytes(size)}${count > 0 ? '  ·  ${fmt(count)} 张' : ''}',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          if (path.isNotEmpty)
            Text(
              '网盘路径：$path',
              style: TextStyle(fontSize: 12, color: scheme.outline),
            ),
          if (link != null && link.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => _openPath(link),
                    icon: const Icon(Icons.link_rounded, size: 16),
                    label: const Text('打开分享链接', style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: '复制链接',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: link));
                      widget.onToast('分享链接已复制');
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, String title, List<Widget> children) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title,
              style: TextStyle(
                color: scheme.outline,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.outline,
      ),
    ),
  );

  Widget _note(BuildContext context, IconData icon, String text) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: scheme.outline),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: scheme.onSurfaceVariant,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback? onTap, {int? count}) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primaryContainer
              : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? scheme.primary.withValues(alpha: 0.55)
                : Colors.transparent,
          ),
        ),
        child: Text(
          count == null ? label : '$label  ${fmt(count)}',
          style: TextStyle(
            fontSize: 13,
            color: onTap == null
                ? scheme.outline
                : selected
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

/// 跳到哪天：月历弹窗。有照片的日子是实心的，没有照片的暗淡不可点。
class _DayJumpDialog extends StatefulWidget {
  final DateTime initial;
  final DateTime first; // 最早
  final DateTime last; // 最新
  final bool Function(DateTime) hasPhoto;

  const _DayJumpDialog({
    required this.initial,
    required this.first,
    required this.last,
    required this.hasPhoto,
  });

  @override
  State<_DayJumpDialog> createState() => _DayJumpDialogState();
}

class _DayJumpDialogState extends State<_DayJumpDialog> {
  late DateTime _month;
  late DateTime _selected;

  @override
  void initState() {
    super.initState();
    _selected = DateTime(
      widget.initial.year,
      widget.initial.month,
      widget.initial.day,
    );
    _month = DateTime(_selected.year, _selected.month);
  }

  bool _isSame(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  void _shift(int months) {
    setState(() => _month = DateTime(_month.year, _month.month + months));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final firstOfMonth = DateTime(_month.year, _month.month, 1);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final lead = firstOfMonth.weekday - 1; // 周一开头
    final rows = ((lead + daysInMonth) / 7).ceil();
    final canPrev = !DateTime(
      _month.year,
      _month.month,
      0,
    ).isBefore(DateTime(widget.first.year, widget.first.month, 1));
    final canNext =
        DateTime(
          _month.year,
          _month.month + 1,
          1,
        ).isBefore(DateTime(widget.last.year, widget.last.month, 1)) ||
        (_month.year == widget.last.year && _month.month == widget.last.month);
    final today = DateTime.now();

    return Dialog(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: 312,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '跳到哪天',
                    style: TextStyle(fontSize: 13, color: scheme.outline),
                  ),
                  const Spacer(),
                  _iconBtn(
                    scheme,
                    Icons.keyboard_double_arrow_left,
                    canPrev ? () => _shift(-12) : null,
                    '上一年',
                  ),
                  _iconBtn(
                    scheme,
                    Icons.chevron_left,
                    canPrev ? () => _shift(-1) : null,
                    '上个月',
                  ),
                  SizedBox(
                    width: 92,
                    child: Text(
                      '${_month.year}年${_month.month}月',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  _iconBtn(
                    scheme,
                    Icons.chevron_right,
                    canNext ? () => _shift(1) : null,
                    '下个月',
                  ),
                  _iconBtn(
                    scheme,
                    Icons.keyboard_double_arrow_right,
                    canNext ? () => _shift(12) : null,
                    '下一年',
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // 年份快捷条：库跨好几年时不用一个月一个月点
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: [
                  for (var y = widget.first.year; y <= widget.last.year; y++)
                    _yearChip(scheme, y),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final w in ['一', '二', '三', '四', '五', '六', '日'])
                    Expanded(
                      child: Text(
                        w,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11, color: scheme.outline),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              for (var r = 0; r < rows; r++)
                Row(
                  children: [
                    for (var c = 0; c < 7; c++)
                      Expanded(
                        child: _cell(
                          r * 7 + c - lead + 1,
                          daysInMonth,
                          scheme,
                          today,
                        ),
                      ),
                  ],
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _quick(scheme, '最早', widget.first),
                  const SizedBox(width: 4),
                  _quick(scheme, '最新', widget.last),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(
                      '取消',
                      style: TextStyle(color: scheme.outline, fontSize: 13),
                    ),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(_selected),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                    ),
                    child: const Text('跳过去', style: TextStyle(fontSize: 13)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _iconBtn(
    ColorScheme scheme,
    IconData icon,
    VoidCallback? onTap,
    String tip,
  ) {
    return Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 400),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            icon,
            size: 17,
            color: onTap == null
                ? scheme.outline.withValues(alpha: 0.35)
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _yearChip(ColorScheme scheme, int year) {
    final on = _month.year == year;
    return InkWell(
      onTap: () => setState(() => _month = DateTime(year, _month.month)),
      borderRadius: BorderRadius.circular(13),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
        decoration: BoxDecoration(
          color: on ? scheme.primary : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Text(
          '$year',
          style: TextStyle(
            fontSize: 12,
            fontWeight: on ? FontWeight.w700 : FontWeight.w500,
            color: on ? scheme.onPrimary : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  Widget _quick(ColorScheme scheme, String label, DateTime day) {
    return TextButton(
      onPressed: () => setState(() {
        _selected = DateTime(day.year, day.month, day.day);
        _month = DateTime(day.year, day.month);
      }),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        minimumSize: const Size(0, 30),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      child: Text(label, style: TextStyle(fontSize: 12, color: scheme.primary)),
    );
  }

  Widget _cell(int day, int daysInMonth, ColorScheme scheme, DateTime today) {
    if (day < 1 || day > daysInMonth) return const SizedBox(height: 34);
    final date = DateTime(_month.year, _month.month, day);
    final has = widget.hasPhoto(date);
    final selected = _isSame(date, _selected);
    final isToday = _isSame(date, today);
    return SizedBox(
      height: 34,
      child: Center(
        child: InkWell(
          onTap: has ? () => setState(() => _selected = date) : null,
          customBorder: const CircleBorder(),
          child: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? scheme.primary : Colors.transparent,
              border: isToday && !selected
                  ? Border.all(color: scheme.primary.withValues(alpha: 0.5))
                  : null,
            ),
            child: Text(
              '$day',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: has ? FontWeight.w600 : FontWeight.w400,
                color: selected
                    ? scheme.onPrimary
                    : has
                    ? scheme.onSurface
                    : scheme.outline.withValues(alpha: 0.45),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 实验室

class LabView extends StatefulWidget {
  final AppState state;
  final void Function(String) onToast;
  const LabView({super.key, required this.state, required this.onToast});

  @override
  State<LabView> createState() => _LabViewState();
}

class _LabViewState extends State<LabView> {
  bool _onlyFailures = false;
  bool _showAll = false;
  bool _choosing = false;

  AppState get state => widget.state;
  MotionBatch get batch => state.motion;

  Future<void> _chooseSource() async {
    setState(() => _choosing = true);
    try {
      final path = await const MethodChannel('photo_index/folders')
          .invokeMethod<String>('choose');
      if (mounted && path != null) batch.setSource(path);
    } on Exception {
      if (mounted) widget.onToast('无法打开文件夹选择器');
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  Future<void> _open(String path, {bool reveal = false}) async {
    try {
      if ((await Process.run('/usr/bin/open', [
            if (reveal) '-R',
            path,
          ])).exitCode ==
          0)
        return;
    } on Exception {
      if (!mounted) return;
    }
    if (mounted) widget.onToast('无法在访达中打开。请确认文件或目录仍在。');
  }

  void _newTask(Future<void> Function() run) {
    setState(() {
      _onlyFailures = false;
      _showAll = false;
    });
    unawaited(run());
  }

  String _fileName(String path) => path.split(Platform.pathSeparator).last;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: batch,
    builder: (context, _) {
      final scheme = Theme.of(context).colorScheme;
      final selectedPath = state.selectedPath;
      final selected = selectedPath == null ? null : state.byPath(selectedPath);
      final canSplitSelected =
          selected != null && AppState.canSplitMotion(selected);
      final source = batch.sourceDirectory;
      final canStart = batch.canStart && !_choosing;
      final phase = batch.phase;
      final output = batch.outputDirectory;
      final path = batch.archivePath;
      final issue = batch.issue ?? batch.archiveIssue;
      final all = _onlyFailures ? batch.recentFailures : batch.recent;
      final shown = _showAll ? all : all.take(8);

      Widget section(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                ...children,
              ],
            ),
          ),
        ),
      );

      Widget detail(String text) => Text(
        text,
        style: TextStyle(color: scheme.onSurfaceVariant, height: 1.45),
      );

      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (phase != MotionBatchPhase.idle)
              section('当前任务', [
                Semantics(
                  liveRegion: true,
                  child: Text(switch (phase) {
                    MotionBatchPhase.preparing => '正在准备文件…',
                    MotionBatchPhase.running =>
                      batch.direction == MotionDirection.androidToApple
                          ? '正在拆分'
                          : '正在合成',
                    MotionBatchPhase.pausing => '正在暂停，等当前文件处理完',
                    MotionBatchPhase.paused => '已暂停 · 还剩 ${batch.remaining} 项',
                    MotionBatchPhase.done => '处理完成',
                    MotionBatchPhase.stopped =>
                      '已结束 · 未处理 ${batch.remaining} 项',
                    MotionBatchPhase.error => '无法完成任务',
                    MotionBatchPhase.idle => '',
                  }),
                ),
                if (batch.total > 0) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: batch.processed / batch.total,
                    semanticsLabel: '批量转换进度',
                  ),
                  const SizedBox(height: 6),
                  detail(
                    '已处理 ${batch.processed} / ${batch.total} · 成功 ${batch.successes} · 失败 ${batch.failures}',
                  ),
                ],
                if (batch.current case final current?)
                  Text(
                    _fileName(current),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                if (issue != null)
                  Text(issue, style: TextStyle(color: scheme.error)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (phase == MotionBatchPhase.running ||
                        phase == MotionBatchPhase.pausing)
                      OutlinedButton.icon(
                        onPressed: phase == MotionBatchPhase.running
                            ? batch.pause
                            : null,
                        icon: const Icon(Icons.pause_rounded),
                        label: const Text('暂停'),
                      ),
                    if (phase == MotionBatchPhase.paused) ...[
                      FilledButton.icon(
                        onPressed: batch.resume,
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('继续'),
                      ),
                      OutlinedButton(
                        onPressed: batch.stop,
                        child: const Text('结束批次'),
                      ),
                    ],
                    if (batch.canRetry)
                      OutlinedButton.icon(
                        onPressed: () => _newTask(batch.retryFailed),
                        icon: const Icon(Icons.replay_rounded),
                        label: Text('重试失败项（${batch.failures}）'),
                      ),
                    if (output != null &&
                        (batch.successes > 0 || batch.canArchive))
                      TextButton.icon(
                        onPressed: () => _open(output),
                        icon: const Icon(Icons.folder_open_rounded),
                        label: const Text('打开输出目录'),
                      ),
                    if (batch.canArchive || batch.archiving)
                      TextButton.icon(
                        onPressed: batch.canArchive ? batch.archive : null,
                        icon: const Icon(Icons.folder_zip_outlined),
                        label: Text(batch.archiving ? '正在打包并校验…' : '打包到桌面'),
                      ),
                    if (path != null)
                      TextButton(
                        onPressed: () => _open(path, reveal: true),
                        child: const Text('在访达中查看 ZIP'),
                      ),
                  ],
                ),
                if (path != null) detail('ZIP 已通过完整性校验：${_fileName(path)}'),
              ]),
            section('拆分安卓动态照片', [
              detail('从图库里的安卓动态照片导出独立的静态图和视频，不改原文件。'),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton.icon(
                    onPressed: canStart && state.motionSplittableCount > 0
                        ? () => _newTask(state.splitMotion)
                        : null,
                    icon: const Icon(Icons.layers_rounded),
                    label: Text('拆开全部（${state.motionSplittableCount} 张）'),
                  ),
                  OutlinedButton(
                    onPressed: canStart && canSplitSelected
                        ? () => _newTask(
                            () => state.splitMotion(selected: selected),
                          )
                        : null,
                    child: const Text('拆开选中的一张'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              detail(
                canSplitSelected
                    ? '当前选中：${selected.name}'
                    : '想只拆一张？先在照片页选中一张安卓动态照片。',
              ),
            ]),
            section('合成安卓动态照片', [
              detail('选择含同名 JPEG 与 MOV 或 MP4 的文件夹。合成结果另存，不覆盖来源文件。'),
              if (source != null) ...[
                const SizedBox(height: 6),
                SelectionArea(
                  child: Text(
                    source,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    onPressed: canStart ? _chooseSource : null,
                    icon: const Icon(Icons.folder_open_rounded),
                    label: const Text('选择来源文件夹'),
                  ),
                  if (batch.lastSplitDirectory case final last?
                      when last != source)
                    TextButton(
                      onPressed: canStart ? () => batch.setSource(last) : null,
                      child: const Text('使用上次拆分结果'),
                    ),
                  FilledButton.tonalIcon(
                    onPressed: canStart && source != null
                        ? () => _newTask(() => batch.compose(source))
                        : null,
                    icon: const Icon(Icons.join_full_rounded),
                    label: const Text('开始合成'),
                  ),
                ],
              ),
            ]),
            if (batch.recent.isNotEmpty)
              section('处理结果', [
                if (batch.failures > 0)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilterChip(
                      label: Text('只看失败（${batch.failures}）'),
                      selected: _onlyFailures,
                      onSelected: (value) => setState(() {
                        _onlyFailures = value;
                        _showAll = false;
                      }),
                    ),
                  ),
                for (final result in shown)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(
                      result.ok
                          ? Icons.check_circle_outline_rounded
                          : Icons.error_outline_rounded,
                      color: result.ok ? scheme.primary : scheme.error,
                    ),
                    title: Text(
                      _fileName(result.input),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(result.message),
                    trailing: result.stillOut == null
                        ? null
                        : IconButton(
                            tooltip: '在访达中查看',
                            onPressed: () =>
                                _open(result.stillOut!, reveal: true),
                            icon: const Icon(Icons.find_in_page_outlined),
                          ),
                  ),
                if (all.length > 8)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => setState(() => _showAll = !_showAll),
                      child: Text(_showAll ? '收起' : '查看最近 ${all.length} 项'),
                    ),
                  ),
              ]),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: detail(
                '导入 iPhone 前先用一组样片确认效果。拆分会保留视频，但目前不会重写 MOV 的苹果配对标记，系统可能按两个文件导入。',
              ),
            ),
          ],
        ),
      );
    },
  );
}
