/// 应用数据中心：照片列表、各个任务的运行逻辑、以及需要存盘的结果。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'desktop_export.dart';
import 'index_io.dart';
import 'jobs.dart';
import 'motion_batch.dart';
import 'scanner.dart';
import 'similarity.dart';

// 分析引擎的位置：优先用 App 包内自带的核心库，找不到再回退到本机开发目录。
class EnginePaths {
  /// PHOTO_HOME 只在自动化验收时用：让 App / 测试跑在一份临时目录里，不碰真实数据。
  /// 发布版忽略这个环境变量，永远用真实 HOME。
  static final home =
      (kReleaseMode ? null : Platform.environment['PHOTO_HOME']) ??
      Platform.environment['HOME'] ??
      '';
  static String get supportDir => '$home/Library/Application Support/相册小帮手';

  /// App 包内路径：<App>.app/Contents/Resources/core/photocore
  static String? get _bundledCore {
    final exe = Platform.resolvedExecutable;
    final marker = '.app/Contents/MacOS/';
    final at = exe.indexOf(marker);
    if (at < 0) return null;
    final root = exe.substring(0, at + '.app/Contents'.length);
    return '$root/Resources/core/photocore';
  }

  /// 开发机上的构建产物（只在 Debug 构建里兜底；发布版不带任何开发机路径）
  static String get _devCore {
    if (!kDebugMode) return '';
    final executable = Platform.resolvedExecutable;
    final build = executable.lastIndexOf('/build/macos/Build/Products/');
    if (build >= 0) {
      final local = '${executable.substring(0, build)}/engine/build/photocore';
      if (File(local).existsSync()) return local;
    }
    return '$home/Projects/PhotoCore/build/photocore';
  }

  static String get core {
    final override = kDebugMode
        ? Platform.environment['PHOTOCORE_EXECUTABLE']
        : null;
    if (override != null && override.isNotEmpty) return override;
    final b = _bundledCore;
    if (b != null && File(b).existsSync()) return b;
    return _devCore;
  }

  /// 指纹：换引擎后旧的哈希/人脸结果要作废
  static String get coreFingerprint {
    try {
      final f = File(core);
      return '${f.lengthSync()}-${f.lastModifiedSync().millisecondsSinceEpoch}';
    } catch (_) {
      return 'none';
    }
  }

  /// 人脸索引库（ArcFace 512 维一代）。换模型就换文件名，老库留着可回退，
  /// 也不会出现“旧 128 维特征混进新库”这种半新半旧的脏数据。
  static String get faceDb => '$home/Projects/face-arcface.db';

  static bool get coreAvailable => File(core).existsSync();

  /// 全局并行度（0=自动）。AppState 设置后会写这里，子进程启动时读取。
  static int _threads = 0;
  static set threads(int v) => _threads = v;

  /// 给引擎进程用的环境变量：带上本进程 PID，应用被杀时引擎会自己退出
  static Map<String, String> childEnv([Map<String, String> extra = const {}]) =>
      {
        ...extra,
        'PHOTOCORE_PARENT_PID': '$pid',
        if (_threads > 0) 'PHOTOCORE_THREADS': '$_threads',
      };
  static bool get faceAvailable => coreAvailable;
  static bool get ocrAvailable => coreAvailable;
}

enum Section { photos, people, similar, text, export, lab, tasks, settings }

enum LibraryFilter {
  large('至少 10 MiB'),
  located('有定位'),
  camera('有设备信息'),
  missingDate('无 EXIF 日期');

  const LibraryFilter(this.label);
  final String label;

  bool accepts(MediaFile file) => switch (this) {
    large => file.size >= 10 * 1024 * 1024,
    located => file.gpsLat != null && file.gpsLon != null &&
        file.gpsLat!.abs() <= 90 && file.gpsLon!.abs() <= 180,
    camera => (file.model?.trim().isNotEmpty ?? false) ||
        (file.make?.trim().isNotEmpty ?? false),
    missingDate => file.dateSource != 'exif',
  };
}

class FaceCluster {
  final int id;
  final int count;
  final List<String> files;

  /// 引擎裁好的人头封面（256×256 JPEG）的绝对路径。
  /// 没有封面（老索引 / 组内照片都被删）时回落到组内第一张照片。
  final String? cover;
  FaceCluster(this.id, this.count, this.files, {this.cover});

  static FaceCluster? fromIndex(Object? row, bool Function(String) exists) {
    if (row is! Map || row['id'] is! int || row['files'] is! List) return null;
    final paths = (row['files'] as List).whereType<String>().where(exists).toSet();
    if (paths.isEmpty) return null;
    final cover = row['cover'];
    return FaceCluster(row['id'] as int, paths.length, paths.toList(),
        cover: cover is String && paths.length == row['files'].length ? cover : null);
  }
}

class _StorageStats {
  final String root;
  int total = 0;
  final largest = <int>[];
  late final Map<String, int> kinds;
  late final Map<String, int> counts;
  late final Map<String, int> formats;
  late final List<MapEntry<String, int>> folders;
  late final List<MapEntry<String, int>> years;
  late final List<MapEntry<String, int>> devices;
  late final List<({String month, int bytes, int count})> months;
  late final ({int located, int grids}) coverage;

  _StorageStats(List<MediaFile> files, this.root) {
    final typeBytes = {'普通图片': 0, '实况照片': 0, '视频': 0};
    final typeCounts = Map.of(typeBytes);
    final byFormat = <String, int>{};
    final byFolder = <String, int>{};
    final byDevice = <String, int>{};
    final byYear = <int, int>{};
    final byMonth = <int, int>{};
    final monthCounts = <int, int>{};
    final grids = <(int, int)>{};
    var located = 0;
    final prefix = root.isEmpty || root.endsWith('/') ? root : '$root/';
    for (var index = 0; index < files.length; index++) {
      final file = files[index];
      final size = file.size;
      total += size;
      final video = file.isVideo;
      final type = video
          ? '视频'
          : file.isMotion
          ? '实况照片'
          : '普通图片';
      typeBytes[type] = typeBytes[type]! + size;
      typeCounts[type] = typeCounts[type]! + 1;
      byFormat[file.suffix] = (byFormat[file.suffix] ?? 0) + size;
      final start = file.fullPath.startsWith(prefix) ? prefix.length : 0;
      final end = file.fullPath.indexOf('/', start);
      final folder = end < 0 ? '（根目录）' : file.fullPath.substring(start, end);
      byFolder[folder] = (byFolder[folder] ?? 0) + size;
      final date = file.effectiveDate;
      final month = date.year * 100 + date.month;
      byYear[date.year] = (byYear[date.year] ?? 0) + size;
      byMonth[month] = (byMonth[month] ?? 0) + size;
      monthCounts[month] = (monthCounts[month] ?? 0) + 1;
      if (!video) {
        final model = file.model?.trim() ?? '';
        final make = file.make?.trim() ?? '';
        final device = model.isNotEmpty
            ? model
            : make.isNotEmpty
            ? make
            : '未知设备';
        byDevice[device] = (byDevice[device] ?? 0) + size;
      }
      if (file.gpsLat != null && file.gpsLon != null) {
        located++;
        grids.add(((file.gpsLat! * 2).round(), (file.gpsLon! * 2).round()));
      }
      if (largest.length < 5 || size > files[largest.last].size) {
        final position = largest.indexWhere(
          (other) => files[other].size < size,
        );
        largest.insert(position < 0 ? largest.length : position, index);
        if (largest.length > 5) largest.removeLast();
      }
    }
    List<MapEntry<String, int>> ranked(Map<String, int> values) =>
        values.entries.toList()
          ..sort((first, second) => second.value.compareTo(first.value));
    kinds = Map.unmodifiable(typeBytes);
    counts = Map.unmodifiable(typeCounts);
    formats = Map.unmodifiable(Map.fromEntries(ranked(byFormat).take(6)));
    folders = ranked(byFolder);
    devices = ranked(byDevice);
    years = [
      for (final year in byYear.keys.toList()..sort())
        MapEntry('$year', byYear[year]!),
    ].reversed.toList();
    months = [
      for (final month in byMonth.keys.toList()..sort())
        (
          month: '${month ~/ 100}-${(month % 100).toString().padLeft(2, '0')}',
          bytes: byMonth[month]!,
          count: monthCounts[month]!,
        ),
    ].reversed.toList();
    coverage = (located: located, grids: grids.length);
  }
}

/// 一项占用空间：缓存/索引（可以清理）或照片原件（不清理）。
class StorageItem {
  final String label;
  final int bytes;
  final bool isCache;
  final String hint;

  /// 可单独删除的项：index / hashes / ocr / thumbs / faces；空串表示不能在这里删。
  final String key;
  const StorageItem(
    this.label,
    this.bytes, {
    this.isCache = true,
    this.hint = '',
    this.key = '',
  });
  bool get deletable => key.isNotEmpty;
  bool get clearable => isCache && deletable;
}

String _fmtCount(int n) =>
    n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');

String fmtBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024)
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  if (bytes >= 1024 * 1024)
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '$bytes B';
}

class AppState extends ChangeNotifier {
  /// 让 widgets 能直接走 static 拿时长，不用层层传 state。
  static AppState? _instance;
  final JobManager jobs;

  /// 扫描缓存：完整路径 → 元数据
  Map<String, Map<String, dynamic>> _cache = {};
  bool _scanSaved = false;
  final _writers = <String, IndexWriter>{};
  late SimilarityEngine similarity;
  Map<String, String> ocr = {};
  List<FaceCluster> clusters = [];
  int _clusterRequest = 0;

  /// 重复/连拍分组（相似度算完后在后台生成）
  List<List<MediaFile>> _duplicateGroups = [];
  int _duplicateRequest = 0;
  bool duplicatesReady = false;

  String root = '';
  List<MediaFile> _files = [];
  Map<String, MediaFile>? _filesByPath;
  List<MediaFile> get files => _files;
  set files(List<MediaFile> value) {
    _files = value;
    _duplicateRequest++;
    _duplicateGroups = [];
    duplicatesReady = false;
    _similarTarget = null;
    _storageStats = null;
    _clusterRequest++;
    _filesByPath = null;
    _autoThumbKicked = false;
    _bumpData();
  }

  int scanErrors = 0;
  bool loadedFromCache = false;

  /// 启动时是否已经读完索引；读完之前显示启动页，不显示引导页
  bool loaded = false;

  /// 退出应用时把还在跑的子进程全部结束，避免留下后台进程。
  /// 先 SIGTERM 让引擎把手里那一批落盘（人脸 64 行一个事务、文字 500 张一次），
  /// 等一小会儿还没退就 SIGKILL，保证绝不残留。
  Future<void> shutdownWorkers() async {
    final pids = <int>[for (final job in jobs.all) ...job.pids];
    for (final pid in pids) {
      try {
        Process.killPid(pid, ProcessSignal.sigterm);
      } catch (_) {}
    }
    if (pids.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      for (final pid in pids) {
        if (_alive(pid)) {
          try {
            Process.killPid(pid, ProcessSignal.sigkill);
          } catch (_) {}
        }
      }
    }
    for (final job in jobs.all) {
      job.pids.clear();
      if (job.isRunning) job.finish(JobState.paused, note: '应用已退出，下次从这里继续');
    }
    await jobs.save();
    await Future.wait([
      similarity.flush(),
      for (final writer in _writers.values) writer.flush().catchError((_) {}),
    ]);
  }

  /// 进程是否还活着（用于退出时确认引擎真的走了）
  bool _alive(int pid) {
    try {
      final r = Process.runSync('kill', ['-0', '$pid']);
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// 实时占用采样：每 2 秒看一次任务进程的 CPU/内存，让用户知道机器在忙什么
  Timer? _usageTimer;

  void _startUsageSampler() {
    _usageTimer ??= Timer.periodic(
      const Duration(seconds: 2),
      (_) => _sampleUsage(),
    );
  }

  Future<void> _sampleUsage() async {
    final all = jobs.all;
    final watched = {for (final j in all) ...j.pids};
    if (watched.isEmpty) {
      for (final j in all) {
        j.setUsage(0, 0);
      }
      return;
    }
    try {
      final r = await Process.run('ps', ['-A', '-o', 'pid=,ppid=,%cpu=,rss=']);
      final children = <int, List<int>>{};
      final cpu = <int, double>{};
      final rss = <int, int>{};
      for (final line in const LineSplitter().convert(r.stdout as String)) {
        final f = line.trim().split(RegExp(r'\s+'));
        if (f.length < 4) continue;
        final pid = int.tryParse(f[0]);
        final ppid = int.tryParse(f[1]);
        if (pid == null || ppid == null) continue;
        children.putIfAbsent(ppid, () => []).add(pid);
        cpu[pid] = double.tryParse(f[2]) ?? 0;
        rss[pid] = int.tryParse(f[3]) ?? 0;
      }
      for (final job in all) {
        if (job.pids.isEmpty) {
          job.setUsage(0, 0);
          continue;
        }
        var c = 0.0;
        var m = 0;
        final stack = [...job.pids];
        final seen = <int>{};
        while (stack.isNotEmpty) {
          final pid = stack.removeLast();
          if (!seen.add(pid)) continue;
          c += cpu[pid] ?? 0;
          m += rss[pid] ?? 0;
          stack.addAll(children[pid] ?? const []);
        }
        job.setUsage(c, m);
      }
    } catch (_) {}
  }

  /// 索引建立时间（第一次扫描完成）与最近更新时间
  DateTime? indexCreatedAt;
  DateTime? indexUpdatedAt;
  String? lastScanMessage;

  Section section = Section.photos;

  void setSection(Section v) {
    if (section == v) return;
    section = v;
    _saveSettings();
    notifyListeners();
  }

  String _query = '';
  bool _searchInImageText = false;
  String? selectedPath;
  String? _similarTarget;

  String get query => _query;
  set query(String value) {
    if (_query == value) return;
    _query = value;
    _checkSelection();
    notifyListeners();
  }

  void _checkSelection() {
    if (selectedPath == null ||
        (section != Section.photos && section != Section.text))
      return;
    if (!visible.any((file) => file.fullPath == selectedPath))
      selectedPath = null;
  }

  bool get searchInImageText => _searchInImageText;
  set searchInImageText(bool value) {
    _searchInImageText = value;
    if (value) unawaited(ensureOcr());
    _checkSelection();
    notifyListeners();
  }

  String? get similarTarget => _similarTarget;
  set similarTarget(String? value) {
    _similarTarget = value;
    notifyListeners();
  }

  AppState(this.jobs) {
    similarity = SimilarityEngine(
      File('${EnginePaths.supportDir}/hashes.json'),
      helperPath: EnginePaths.core,
      helperArgs: const ['hash'],
    );
    jobs.register(JobKind.scan, _runScan);
    jobs.register(JobKind.face, _runFace);
    jobs.register(JobKind.similarity, _runSimilarity);
    jobs.register(JobKind.ocr, _runOcr);
    jobs.register(JobKind.thumbs, _runThumbs);
    jobs.register(JobKind.export, _runExport);
    jobs.addListener(_maybeAutoThumbs);
    motion.addListener(_onMotionChanged);
  }

  @override
  void dispose() {
    jobs.removeListener(_maybeAutoThumbs);
    motion.dispose();
    super.dispose();
  }

  String _p(String name) => '${EnginePaths.supportDir}/$name';

  /// 启动时恢复：设置、索引、相似度、文字识别、人脸结果。
  Future<void> load() async {
    final generation = jobs.pauseGeneration;
    _instance = this;
    final thumbnails = _loadThumbnailIndex(thumbDir);
    final videoMeta = _loadVideoMeta();
    _loadCloudQueue();
    await _killOrphanHelpers();
    try {
      await Directory(EnginePaths.supportDir).create(recursive: true);
      final settings = File(_p('settings.json'));
      if (settings.existsSync()) {
        final j =
            jsonDecode(await settings.readAsString()) as Map<String, dynamic>;
        // 上次停在哪个页面：恢复不了就回照片（枚举名改了也不会崩）
        final savedSection = j['section'] as String?;
        if (savedSection != null) {
          for (final v in Section.values) {
            if (v.name == savedSection) section = v;
          }
        }
        // 冷启动直接落在「图中文字」时，结果表是懒加载的，这里必须补一次，
        // 否则页面会一直显示「还在识别… 0 张」，得手动切走再切回来才有数据。
        if (section == Section.text) unawaited(ensureOcr());
        root = j['root'] as String? ?? '';
        autoAnalyze = j['autoAnalyze'] as bool? ?? false;
        accuratePhotos = j['accuratePhotos'] as bool? ?? false;
        themeMode = switch (j['themeMode']) {
          'system' => 'system',
          'light' => 'light',
          _ => 'dark',
        };
        photoKind = j['photoKind'] as String? ?? 'all';
        byDay = j['byDay'] as bool? ?? true;
        final extent = j['thumbnailExtent'];
        if (extent is num && const [120, 180, 260].contains(extent))
          thumbnailExtent = extent.toDouble();
        autoThumbs = j['autoThumbs'] as bool? ?? false;
        setupPrompt = j['setupPrompt'] as bool? ?? true;
        parallelism = j['parallelism'] as int? ?? 0;
        indexCreatedAt = DateTime.tryParse(
          j['indexCreatedAt'] as String? ?? '',
        );
        indexUpdatedAt = DateTime.tryParse(
          j['indexUpdatedAt'] as String? ?? '',
        );
        exportScope = j['exportScope'] as String? ?? 'all';
        exportYear = j['exportYear'] as int?;
        exportCluster = j['exportCluster'] as int?;
        exportPx = j['exportPx'] as int? ?? 2048;
        exportQuality = (j['exportQuality'] as num?)?.toDouble() ?? 0.85;
        exportKeepMeta = j['exportKeepMeta'] as bool? ?? true;
        _settingsOcrCount = j['ocrCount'] as int? ?? 0;
      }
      EnginePaths.threads = parallelism;
      final hashes = SimilarityEngine.load(
        File(_p('hashes.json')),
        helperPath: EnginePaths.core,
        helperArgs: const ['hash'],
      );
      final cacheFile = File(_p('scan-cache.json'));
      if (root.isNotEmpty && cacheFile.existsSync()) {
        final restored = await restoreLibrary(cacheFile.path, root);
        _cache = restored.$1;
        files = restored.$2;
        _scanSaved = true;
        loadedFromCache = files.isNotEmpty;
      }
      similarity = await hashes;
      // 文字识别结果 4.5MB，解析要 40ms 且只在“图中文字”和搜索图片内文字时
      // 才用得上：启动时只取上次记下的条数，正表进那两个地方再读。
      ocrCount = ocrLoaded ? ocr.length : _settingsOcrCount;
      await _loadClusters();
      await jobs.ready;
      if (!EnginePaths.faceAvailable) {
        jobs.markUnavailable(JobKind.face, '这台电脑上没有找到人脸分析引擎');
      }
      if (!EnginePaths.ocrAvailable) {
        jobs.markUnavailable(JobKind.ocr, '这台电脑上没有找到文字识别引擎');
      }
    } catch (e) {
      lastScanMessage = '读取上次的结果时出错了：$e';
    }
    _thumbnailNames = await thumbnails;
    await videoMeta;
    loaded = true;
    _startUsageSampler();
    unawaited(refreshCloudBackup());
    _restoreLastExport();
    if (ocrCount == 0) {
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 1500), _countOcrLazy),
      );
    }
    notifyListeners();
    _maybeAutoThumbs();
    // 打开即用：界面先用上次的索引。然后在后台快速比对文件大小和修改时间
    // （不重新解析、不重新加载），有新照片就自动补进索引并接着分析。
    if (root.isNotEmpty && loadedFromCache)
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 800), () {
          if (generation == jobs.pauseGeneration && jobs[JobKind.scan].state != JobState.paused) checkForNewPhotos();
        }),
      );
  }

  Future<void> setRoot(String path) async {
    _scanSaved = false;
    if (root != path) {
      section = Section.photos;
      photoKind = 'all';
      _photoDates = null;
      _filters = const {};
      selectedPath = null;
      _query = '';
      resetExportBatch();
    }
    root = path;
    files = [];
    _cache.clear();
    clusters = [];
    indexCreatedAt = null;
    indexUpdatedAt = null;
    for (final k in JobKind.values) {
      if (!jobs[k].isRunning) jobs.reset(k);
    }
    _saveSettings();
    notifyListeners();
  }

  static Future<(Map<String, Map<String, dynamic>>, List<MediaFile>)>
  restoreLibrary(String file, String root) => Isolate.run(() {
    final data =
        jsonDecode(File(file).readAsStringSync()) as Map<String, dynamic>;
    final cache = <String, Map<String, dynamic>>{};
    final restored = <MediaFile>[];
    final prefix = root.endsWith('/') ? root : '$root/';
    for (final entry in data.entries) {
      final path = entry.key;
      if (!path.startsWith(prefix)) continue;
      final relative = path.substring(prefix.length);
      if (relative.isEmpty || relative.split('/').contains('..')) continue;
      final row = entry.value;
      if (row is! Map<String, dynamic>) continue;
      cache[path] = row;
      final name = path.substring(path.lastIndexOf('/') + 1);
      final item = MediaFile.fromJson(path, relative, name, row);
      if (item != null) restored.add(item);
    }
    restored.sort(MediaFile.newestFirst);
    return (cache, restored);
  });

  void goTo(Section s) {
    section = s;
    _checkSelection();
    if (s == Section.text) unawaited(ensureOcr());
    _similarTarget = null;
    _saveSettings();
    notifyListeners();
  }

  void select(String? path) {
    selectedPath = path;
    notifyListeners();
  }

  /// 扫描完成后是否自动开始相似度和文字识别。默认关：不再偷偷在后台跑，
  /// 由首次启动的「准备工作」面板或用户在任务页自己决定。
  bool autoAnalyze = false;

  /// 照片（非截图）的文字识别是否用精确模式；默认快速模式，速度快 4 倍。
  bool accuratePhotos = false;

  /// 外观：system / light / dark。
  String themeMode = 'dark';

  /// 照片页的类型筛选：all / image / video / motion。
  /// 和「按天」一样只是这个页面的视图开关，不再单独占侧栏一项。
  String photoKind = 'all';
  Set<LibraryFilter> _filters = const {};
  Set<LibraryFilter> get filters => _filters;

  void toggleFilter(LibraryFilter filter) {
    final next = {..._filters};
    if (!next.remove(filter)) next.add(filter);
    _filters = Set.unmodifiable(next);
    _visCache = null;
    _checkSelection();
    notifyListeners();
  }

  void resetPhotoFilters() {
    _filters = const {};
    _photoDates = null;
    _query = '';
    photoKind = 'all';
    _visCache = null;
    _saveSettings();
    notifyListeners();
  }
  (DateTime, DateTime)? _photoDates;
  (DateTime, DateTime)? get photoDates => _photoDates;

  void setPhotoDates(DateTime? start, DateTime? end) {
    final next = start != null && end != null
        ? (
            DateTime(start.year, start.month, start.day),
            DateTime(end.year, end.month, end.day),
          )
        : null;
    if (next != null && next.$2.isBefore(next.$1)) return;
    if (_photoDates == next) return;
    _photoDates = next;
    _checkSelection();
    notifyListeners();
  }

  /// 照片页是否按天分组（false = 平铺）。默认按天，日期一眼能看到。
  bool byDay = true;
  double thumbnailExtent = 180;

  void setThumbnailExtent(double extent) {
    if (thumbnailExtent == extent) return;
    thumbnailExtent = extent;
    _saveSettings();
    notifyListeners();
  }

  void setPhotoKind(String v) {
    if (photoKind == v) return;
    photoKind = v;
    _visCache = null;
    _checkSelection();
    _saveSettings();
    notifyListeners();
  }

  void setByDay(bool v) {
    if (byDay == v) return;
    byDay = v;
    _saveSettings();
    notifyListeners();
  }

  /// 缩略图默认不自动生成（同上，默认关，等用户选）。
  bool autoThumbs = false;
  bool _autoThumbKicked = false;

  /// 首次启动的「准备工作」面板还要不要提醒。用户勾了「下次不再提醒」就置 false。
  bool setupPrompt = true;

  void setSetupPrompt(bool v) {
    setupPrompt = v;
    _saveSettings();
    notifyListeners();
  }

  /// 首页准备面板/任务页选择的任务：一个一个来，避免几个大任务同时抢 CPU。
  Future<void> runSetupQueue(List<JobKind> kinds) async {
    final generation = jobs.pauseGeneration;
    for (final k in kinds) {
      if (generation != jobs.pauseGeneration || jobs[k].isBusy) break;
      if (jobs[k].state == JobState.done ||
          jobs[k].state == JobState.unavailable)
        continue;
      await jobs.start(k);
      if (jobs[k].state == JobState.paused) break;
    }
  }

  /// 并行度：0 = 自动（按 CPU 核数），1～8 = 固定线程数。
  /// 换到性能一般的机器（尤其手机）时可以调小，避免发热和卡顿。
  int parallelism = 0;

  void setThemeMode(String v) {
    themeMode = v;
    _saveSettings();
    notifyListeners();
  }

  void setAutoThumbs(bool v) {
    autoThumbs = v;
    if (v) {
      _autoThumbKicked = false;
      _maybeAutoThumbs();
    }
    _saveSettings();
    notifyListeners();
  }

  /// 默认自动补缩略图：只在“扫描已完成、其它任务都没有在跑”的时候启动，
  /// 这样不会和相似度 / 文字识别 / 人脸抢 CPU，也不会自己打断自己。
  void _maybeAutoThumbs() {
    if (!loaded || !autoThumbs || _autoThumbKicked) return;
    if (files.isEmpty) return;
    // 只要扫描没在跑就行。重启后 scan 是 idle 而不是 done，以前这里直接返回，
    // 结果是"自动补缩略图"只有刚扫完那一瞬间有效，二次启动永远不会触发。
    if (jobs[JobKind.scan].isBusy) return;
    if (jobs.anyRunning) return;
    final t = jobs[JobKind.thumbs];
    if (t.isBusy || t.state == JobState.unavailable) return;
    // 状态是 done 也不代表真齐了：视频以前压根不生成缩略图，任务却照样记 done。
    // 这里实地看一眼还有没有缺的（有缺的会立刻命中，几乎不花时间）。
    _autoThumbKicked = true;
    final generation = jobs.pauseGeneration;
    final library = files;
    Future.delayed(const Duration(seconds: 2), () async {
      if (generation != jobs.pauseGeneration || !autoThumbs || !identical(library, files)) return;
      if (jobs.anyRunning) {
        _autoThumbKicked = false; // 有别的任务插进来了，等它跑完再来
        return;
      }
      for (var index = 0; index < library.length; index++) {
        if (index % 512 == 0) {
          await Future<void>.delayed(Duration.zero);
          if (generation != jobs.pauseGeneration || !autoThumbs || !identical(library, files)) return;
          if (jobs.anyRunning || t.isBusy) {
            _autoThumbKicked = false;
            return;
          }
        }
        if (!thumbExists(library[index].fullPath)) {
          await jobs.start(JobKind.thumbs);
          return;
        }
      }
    });
  }

  /// 实际生效的并行度：OCR 进程数、引擎线程数都用它。
  int get effectiveParallelism {
    if (parallelism > 0) return parallelism.clamp(1, 8);
    return (Platform.numberOfProcessors >= 8 ? 6 : 4);
  }

  void setParallelism(int value) {
    parallelism = value;
    EnginePaths.threads = value;
    _saveSettings();
    notifyListeners();
  }

  void setAutoAnalyze(bool value) {
    autoAnalyze = value;
    _saveSettings();
    notifyListeners();
  }

  void setAccuratePhotos(bool value) {
    accuratePhotos = value;
    _saveSettings();
    notifyListeners();
  }

  /// 界面改了导出选项后调这个：落盘 + 通知（省得界面层碰私有方法）。
  void saveExportPrefs() {
    resetExportBatch();
    _saveSettings();
    notifyListeners();
  }

  void _saveSettings() {
    try {
      // 先写临时文件再改名：写一半崩了也不会留下半截 JSON
      final tmp = File(_p('settings.json.tmp'));
      tmp.writeAsStringSync(
        jsonEncode({
          'root': root,
          'autoAnalyze': autoAnalyze,
          'accuratePhotos': accuratePhotos,
          'themeMode': themeMode,
          'photoKind': photoKind,
          'byDay': byDay,
          'thumbnailExtent': thumbnailExtent,
          'autoThumbs': autoThumbs,
          'setupPrompt': setupPrompt,
          'parallelism': parallelism,
          'indexCreatedAt': indexCreatedAt?.toIso8601String(),
          'indexUpdatedAt': indexUpdatedAt?.toIso8601String(),
          'exportScope': exportScope,
          'exportYear': exportYear,
          'exportCluster': exportCluster,
          'exportPx': exportPx,
          'exportQuality': exportQuality,
          'exportKeepMeta': exportKeepMeta,
          'ocrCount': ocrCount,
          // 记住上次停在哪个页面：重启后回到原处，而不是每次都跳回照片
          'section': section.name,
        }),
      );
      tmp.renameSync(_p('settings.json'));
    } catch (_) {}
  }

  MediaFile? byPath(String path) {
    final index = _filesByPath ??= {
      for (final file in files) file.fullPath: file,
    };
    return index[path];
  }

  /// 筛选结果缓存：一次构建会请求 `visible` 好几遍（侧栏计数、顶栏张数、
  /// 网格），1.8 万张每次都重新过滤一遍太浪费，按键时就会掉帧。
  List<MediaFile>? _visCache;
  (Section, String, bool, (DateTime, DateTime)?)? _visScope;
  String _visQuery = '';
  static final _termSeparator = RegExp(r'\s+');
  int _dataVersion = 0;

  /// 索引数据变了（扫描补进新照片、文字识别结果落盘）就作废缓存。
  void _bumpData() {
    _dataVersion++;
    _visCache = null;
  }

  /// 当前分区、筛选和搜索之后的照片。
  List<MediaFile> get visible {
    final dates = section == Section.photos ? photoDates : null;
    final scope = (section, photoKind, searchInImageText, dates);
    final normalized = query.trim().toLowerCase();
    final cached = _visScope == scope ? _visCache : null;
    if (cached != null && normalized == _visQuery) return cached;
    final phrase = normalized.contains('"');
    final narrow =
        cached != null &&
        !phrase &&
        !_visQuery.contains('"') &&
        normalized.startsWith(_visQuery);
    Iterable<MediaFile> base = narrow
        ? cached
        : switch (section) {
            Section.people || Section.similar => const <MediaFile>[],
            Section.text => files.where(
              (f) => (ocr[f.fullPath] ?? '').isNotEmpty,
            ),
            Section.photos => switch (photoKind) {
              'video' => files.where((f) => f.isVideo),
              'image' => files.where((f) => f.isImage),
              'motion' => files.where((f) => f.isMotion),
              _ => files,
            },
            _ => files,
          };
    if (!narrow && dates != null) {
      final (start, end) = dates;
      final after = DateTime(end.year, end.month, end.day + 1);
      base = base.where((file) {
        final date = file.effectiveDate;
        return !date.isBefore(start) && date.isBefore(after);
      });
    }
    if (!narrow && section == Section.photos && _filters.isNotEmpty) {
      base = base.where((file) => _filters.every((filter) => filter.accepts(file)));
    }
    final terms = phrase
        ? RegExp(r'"([^"\n]+)"|([^\s"]+)')
              .allMatches(normalized)
              .map((match) => match.group(1) ?? match.group(2)!)
              .toSet()
        : normalized.isEmpty
        ? const <String>{}
        : normalized.split(_termSeparator).toSet();
    final result = terms.isEmpty
        ? (base is List<MediaFile> ? base : base.toList())
        : base.where((f) {
            String? recognized;
            for (final term in terms) {
              if (section != Section.text && f.searchBlob.contains(term))
                continue;
              if (section != Section.text && !searchInImageText) return false;
              recognized ??= (ocr[f.fullPath] ?? '').toLowerCase();
              if (!recognized.contains(term)) return false;
            }
            return true;
          }).toList();
    _visScope = scope;
    _visQuery = normalized;
    _visCache = result;
    return result;
  }

  // ---------- 扫描 ----------

  /// 检查新增或变动的照片：只读文件大小和修改时间，没变的不重新解析，通常几秒内完成。
  void checkForNewPhotos() {
    if (root.isNotEmpty && !jobs[JobKind.scan].isRunning)
      jobs.start(JobKind.scan);
  }

  Future<void> _runScan(Job job) async {
    if (root.isEmpty || !Directory(root).existsSync()) {
      job.finish(JobState.idle, note: '请先选择照片文件夹');
      notifyListeners();
      return;
    }
    job.update(done: 0, total: 0, note: '正在列出文件…');
    final result = await scanDirectory(
      root,
      cache: _cache,
      previousFiles: _scanSaved ? files : null,
      onProgress: (done, total) => job.update(
        done: done,
        total: total,
        note: job.shouldStop ? '正在暂停…' : '正在读取照片索引…',
      ),
      onCurrent: (path) => job.setCurrent(path),
      shouldStop: () => job.shouldStop,
    );
    if (result.stopped) {
      job.setCurrent(null);
      _scanSaved = false;
      job.finish(JobState.paused, note: '扫描已暂停 · 本次会话内继续可复用已解析的文件');
      notifyListeners();
      return;
    }
    final unchanged = identical(files, result.files);
    if (!unchanged) {
      files = result.files;
      selectedPath = null;
      similarity.retainOnly(_cache.keys.toSet());
      unawaited(refreshDuplicates());
      await _loadClusters();
    }
    job.setCurrent(null);
    scanErrors = result.errors;
    if (!unchanged)
      _scanSaved = await _writeJson(_p('scan-cache.json'), _cache);
    final changed = result.refreshed;
    lastScanMessage = changed == 0 ? '没有发现新增或变动的照片' : '发现 $changed 张新增或变动的照片';
    if (changed > 0) {
      // 只有真的有新照片才更新“索引时间”，否则每次打开都会变成“刚刚更新”
      indexUpdatedAt = DateTime.now();
      _saveSettings();
    }
    if (indexCreatedAt == null) {
      indexCreatedAt = DateTime.now();
      _saveSettings();
    }
    loadedFromCache = true;
    job.finish(
      JobState.done,
      note: '${_fmtCount(files.length)} 张照片 · ${result.elapsed.inSeconds} 秒',
    );
    if (autoAnalyze && !job.shouldStop) {
      if (jobs[JobKind.similarity].state == JobState.idle ||
          (changed > 0 && jobs[JobKind.similarity].state == JobState.done)) {
        unawaited(jobs.start(JobKind.similarity));
      }
      if (jobs[JobKind.ocr].state == JobState.idle)
        unawaited(jobs.start(JobKind.ocr));
      // 人脸也自动接着做：已分析过的照片会跳过，只处理新的，可以在任务中心随时暂停
      // 每次启动都跑一遍：引擎会跳过已扫过的照片，没新照片时只做一次重聚类（约 2 秒），
      // 这样人物页的簇永远和当前算法一致；用户手动暂停过则不打扰。
      final faceState = jobs[JobKind.face].state;
      if ((faceState == JobState.idle || faceState == JobState.done) &&
          EnginePaths.faceAvailable) {
        unawaited(jobs.start(JobKind.face));
      }
    }
    notifyListeners();
  }

  // ---------- 相似度 ----------

  List<MediaFile> get images => files.where((f) => !f.isVideo).toList();

  // 类型计数：侧栏/工具条/顶栏都要用，1.8 万张每次重算会拖慢重建，
  // 按数据版本缓存一份。
  int _countsVersion = -1;
  int _imageCount = 0,
      _videoCount = 0,
      _motionCount = 0,
      _motionAndroid = 0,
      _motionIos = 0,
      _motionSplittable = 0;
  void _ensureCounts() {
    if (_countsVersion == _dataVersion) return;
    var img = 0, vid = 0, mot = 0, and_ = 0, ios = 0, splittable = 0;
    for (final f in files) {
      if (f.isVideo) {
        vid++;
      } else if (f.isImage) {
        img++;
      }
      if (f.isMotion) {
        mot++;
        if (canSplitMotion(f)) splittable++;
        if (f.motionPlatform == 'Android') {
          and_++;
        } else if (f.motionPlatform == 'iOS') {
          ios++;
        }
      }
    }
    _imageCount = img;
    _videoCount = vid;
    _motionCount = mot;
    _motionAndroid = and_;
    _motionIos = ios;
    _motionSplittable = splittable;
    _countsVersion = _dataVersion;
  }

  int get imageCount {
    _ensureCounts();
    return _imageCount;
  }

  int get videoCount {
    _ensureCounts();
    return _videoCount;
  }

  int get motionCount {
    _ensureCounts();
    return _motionCount;
  }

  int get motionAndroidCount {
    _ensureCounts();
    return _motionAndroid;
  }

  int get motionIosCount {
    _ensureCounts();
    return _motionIos;
  }

  int get motionSplittableCount {
    _ensureCounts();
    return _motionSplittable;
  }

  Future<void> _runSimilarity(Job job) async {
    final candidates = images;
    job.update(total: candidates.length, note: '正在计算每张照片的特征');
    final complete = await similarity.computeAll(
      candidates,
      shouldStop: () => job.shouldStop,
      onProgress: (done, total) => job.update(done: done, total: total),
      onItem: (path) => job.setCurrent(path),
      // 把助手 pid 交给任务：暂停时 jobs.pause 会直接结束子进程，
      // 不用等它把手里那批算完（相似度以前就是漏了这一步，点了暂停没反应）。
      onSpawn: (p) => job.pids.add(p),
      onExit: (p) => job.pids.remove(p),
    );
    job.setCurrent(null);
    job.finish(
      complete ? JobState.done : JobState.paused,
      note: complete ? '已计算 ${_fmtCount(similarity.hashes.length)} 张' : '已暂停',
    );
    notifyListeners();
    await refreshDuplicates();
  }

  List<(MediaFile, int)> similarTo(MediaFile target) =>
      similarity.findSimilar(target, images);

  List<List<MediaFile>> get duplicateGroups => _duplicateGroups;

  bool groupSharesFingerprint(List<MediaFile> group) {
    if (group.length < 2) return false;
    final h = similarity.hashes[group.first.fullPath];
    if (h == null) return false;
    return group.every((f) => similarity.hashes[f.fullPath] == h);
  }

  /// 根据已有特征重新生成重复/连拍分组（后台线程，几秒内完成）。
  Future<void> refreshDuplicates() async {
    final request = ++_duplicateRequest;
    if (similarity.hashes.length < 2) {
      _duplicateGroups = [];
      duplicatesReady = true;
      notifyListeners();
      return;
    }
    final groups = await similarity.duplicateGroupPaths(images);
    if (request != _duplicateRequest) return;
    _duplicateGroups = [
      for (final g in groups)
        _sortNewestFirst([
          for (final p in g)
            if (byPath(p) case final f?) f,
        ]),
    ]..removeWhere((group) => group.length < 2);
    duplicatesReady = true;
    notifyListeners();
  }

  List<MediaFile> _sortNewestFirst(List<MediaFile> list) =>
      list..sort(MediaFile.newestFirst);

  // ---------- 图中文字 ----------

  bool isShot(MediaFile f) =>
      f.name.toLowerCase().contains('screenshot') || f.suffix == '.png';

  /// 截图最可能有文字，先识别。
  List<MediaFile> get ocrCandidates {
    final list = images;
    return [...list.where(isShot), ...list.where((f) => !isShot(f))];
  }

  /// 同时开多个识别助手分头处理。截图用精确模式，照片默认快速模式。
  /// 结果每 500 条存一次盘，中途暂停或退出都不会丢。
  Future<void> _runOcr(Job job) async {
    if (!EnginePaths.ocrAvailable) {
      job.finish(JobState.unavailable, note: '没有找到文字识别引擎');
      notifyListeners();
      return;
    }
    await ensureOcr();
    final candidates = ocrCandidates
        .where((f) => !ocr.containsKey(f.fullPath))
        .toList();
    if (candidates.isEmpty) {
      job.update(done: ocr.length, total: ocr.length);
      job.finish(JobState.done, note: '已识别 ${_fmtCount(ocr.length)} 张图片');
      notifyListeners();
      return;
    }
    job.update(done: 0, total: candidates.length, note: '正在读取图片中的文字');
    final shots = candidates.where(isShot).toList();
    final photos = candidates.where((f) => !isShot(f)).toList();
    var processed = 0;
    var savedAt = 0;
    final workers = effectiveParallelism.clamp(1, 8);

    Future<void> runPhase(
      List<MediaFile> list, {
      required bool fast,
      required String note,
    }) async {
      if (list.isEmpty || job.shouldStop) return;
      job.update(note: note);
      final futures = <Future<void>>[];
      for (int w = 0; w < workers; w++) {
        final chunk = [for (int i = w; i < list.length; i += workers) list[i]];
        if (chunk.isEmpty) continue;
        futures.add(
          _ocrWorker(
            chunk,
            job: job,
            fast: fast,
            shouldStop: () => job.shouldStop,
            onLine: (path, text) {
              ocr[path] = text;
              if (_visScope?.$1 == Section.text ||
                  (_visScope?.$3 == true && _visQuery.isNotEmpty)) {
                _visCache = null;
              }
              processed++;
              if (processed % 5 == 0) job.setCurrent(path);
              if (processed % 12 == 0 && text.isNotEmpty)
                job.addRecent(
                  text.length > 40 ? '${text.substring(0, 40)}…' : text,
                );
              if (processed % 20 == 0) job.update(done: processed);
              if (processed % 200 == 0 &&
                  (section == Section.text ||
                      searchInImageText ||
                      selectedPath != null)) {
                notifyListeners();
              }
              if (processed - savedAt >= 500) {
                savedAt = processed;
                unawaited(_writeJson(_p('ocr.json'), ocr));
              }
            },
          ),
        );
      }
      await Future.wait(futures);
    }

    try {
      await runPhase(shots, fast: false, note: '正在识别截图中的文字（精确模式）');
      await runPhase(photos, fast: !accuratePhotos, note: '正在识别照片中的文字');
    } catch (_) {}
    final stopped = job.shouldStop;
    await _writeJson(_p('ocr.json'), ocr);
    ocrCount = ocr.values.where((t) => t.isNotEmpty).length;
    _saveSettings();
    _bumpData();
    job.setCurrent(null);
    job.update(done: processed);
    job.finish(
      stopped ? JobState.paused : JobState.done,
      note: stopped ? '已暂停' : '已识别 ${_fmtCount(ocr.length)} 张图片',
    );
    notifyListeners();
  }

  /// 一个识别助手：把分到的路径一次写入，逐行读回结果。
  /// 2 分钟没有任何输出就结束它，剩余的下次继续。
  Future<void> _ocrWorker(
    List<MediaFile> items, {
    required Job job,
    required bool fast,
    required bool Function() shouldStop,
    required void Function(String path, String text) onLine,
  }) async {
    Process process;
    try {
      // 进程内只开 1 条线程（实测 6 进程×1 线程和 6 进程×2 线程吞吐几乎一样，
      // 但总线程数减半，界面解码图片时不会抢不到核）；再用 nice 降一点优先级：
      // 系统先保证界面把照片显示出来，剩下的核才给文字识别。
      process = await Process.start(
        '/usr/bin/nice',
        ['-n', '10', EnginePaths.core, 'ocr'],
        environment: EnginePaths.childEnv({
          if (fast) 'OCR_FAST': '1',
          'PHOTOCORE_THREADS': '1',
        }),
      );
    } catch (_) {
      return;
    }
    job.pids.add(process.pid);
    var got = 0;
    // 暂停要“立刻”生效：进程一旦被喂满输入就只剩读输出，靠循环里的
    // shouldStop 检查根本走不到，所以单独用一个定时器盯暂停标记。
    var killed = false;
    final stopWatch = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (job.shouldStop && !killed) {
        killed = true;
        process.kill();
      }
    });
    Timer? watchdog;
    void feed() {
      watchdog?.cancel();
      watchdog = Timer(const Duration(minutes: 2), () => process.kill());
    }

    feed();
    final out = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .forEach((line) {
          final tab = line.indexOf('\t');
          if (tab <= 0) return;
          onLine(line.substring(0, tab), line.substring(tab + 1));
          got++;
          feed();
        });
    // 报错输出必须持续读走，否则管道满了助手会被卡住
    final err = process.stderr.drain<void>();
    try {
      for (final f in items) {
        if (shouldStop() || got >= items.length) break;
        process.stdin.writeln(f.fullPath);
      }
      // 暂停时直接结束助手，已经读回的结果都保留；等它把管道里的做完要好几分钟
      if (shouldStop()) process.kill();
      try {
        await process.stdin.close();
      } catch (_) {}
    } catch (_) {}
    await out;
    await err;
    watchdog?.cancel();
    stopWatch.cancel();
    if (shouldStop()) process.kill();
    await process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
    job.pids.remove(process.pid);
  }

  // ---------- 缩略图缓存 ----------

  /// 批量生成缩略图：一次把几百条路径喂给引擎，引擎内部 8 线程并发。
  /// 这批小图换来的是“网格滚动不再反复解码几千像素的原图”，也让人脸/文字
  /// 分析在已有缓存时少解码一次。
  Future<void> _runThumbs(Job job) async {
    if (!EnginePaths.coreAvailable) {
      job.finish(JobState.unavailable, note: '没有找到引擎');
      return;
    }
    try {
      await Directory(thumbDir).create(recursive: true);
    } catch (_) {}

    // 视频也一起缓存：抽的是靠前画面，网格里就有真实预览，而不是一个播放图标。
    final pending = <MediaFile>[];
    final library = files;
    for (var index = 0; index < library.length; index++) {
      if (index % 512 == 0) {
        await Future<void>.delayed(Duration.zero);
        if (job.shouldStop || !identical(library, files)) {
          job.finish(JobState.paused);
          return;
        }
      }
      final file = library[index];
      if (!thumbExists(file.fullPath)) pending.add(file);
    }
    job.update(done: files.length - pending.length, total: files.length);
    if (pending.isEmpty) {
      job.finish(JobState.done, note: '缩略图缓存已是最新');
      notifyListeners();
      return;
    }

    const chunk = 240;
    var done = files.length - pending.length;
    final workers = effectiveParallelism.clamp(1, 8);
    job.update(note: '正在生成缩略图（约 ${fmtBytes(pending.length * 35 * 1024)}）');

    Future<void> worker(List<MediaFile> list) async {
      for (var i = 0; i < list.length; i += chunk) {
        if (job.shouldStop) return;
        final batch = list.skip(i).take(chunk).toList();
        Process process;
        try {
          process = await Process.start(EnginePaths.core, [
            'thumb',
          ], environment: EnginePaths.childEnv({'PHOTOCORE_THUMBS': '1'}));
        } catch (_) {
          return;
        }
        job.pids.add(process.pid);
        var killed = false;
        var durDirty = false;
        final dstToSrc = <String, String>{
          for (final f in batch) thumbPathOf(f.fullPath): f.fullPath,
        };
        final stopWatch = Timer.periodic(const Duration(milliseconds: 300), (
          _,
        ) {
          if (job.shouldStop && !killed) {
            killed = true;
            process.kill();
          }
        });
        final lines = process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
              done++;
              // 视频那几行多一列时长（毫秒），顺手记下来给网格显示 0:12。
              final tab = line.indexOf('\t');
              if (tab >= 0 && line.startsWith('1', tab + 1)) {
                final output = line.substring(0, tab);
                _thumbnailNames.add(
                  output.substring(output.lastIndexOf('/') + 1),
                );
              }
              if (tab >= 0 && line.indexOf('\t', tab + 1) > tab) {
                final parts = line.split('\t');
                final ms = int.tryParse(parts.last.trim());
                final src = parts.length >= 3 ? dstToSrc[parts[0]] : null;
                if (ms != null && ms > 0 && src != null) {
                  videoDurations[src] = ms;
                  durDirty = true;
                }
              }
              if (done % 10 == 0) job.update(done: done);
              if (done % 200 == 0) {
                if (durDirty) {
                  durDirty = false;
                  _saveVideoMeta();
                }
                notifyListeners();
              }
            });
        process.stderr.drain<void>();
        try {
          for (final f in batch) {
            process.stdin.writeln('${f.fullPath}\t${thumbPathOf(f.fullPath)}');
          }
          await process.stdin.close();
        } catch (_) {}
        if (job.shouldStop) process.kill();
        await lines.asFuture<void>().catchError((_) {});
        stopWatch.cancel();
        await process.exitCode.timeout(
          const Duration(seconds: 120),
          onTimeout: () {
            process.kill();
            return -1;
          },
        );
        job.pids.remove(process.pid);
        if (durDirty) _saveVideoMeta();
      }
    }

    final groups = <List<MediaFile>>[];
    for (var w = 0; w < workers; w++) {
      groups.add([
        for (var i = w; i < pending.length; i += workers) pending[i],
      ]);
    }
    await Future.wait(groups.map(worker));

    job.update(done: done);
    job.finish(
      job.shouldStop ? JobState.paused : JobState.done,
      note: job.shouldStop ? '已暂停' : '缩略图缓存完成，浏览会更顺',
    );
    notifyListeners();
  }

  // ---------- 图中文字：按需加载 ----------

  /// 索引里有多少张照片识别出过文字。启动时只读这个数字，不读正表。
  int ocrCount = 0;
  bool ocrLoaded = false;
  Future<void>? _ocrLoading;

  int _settingsOcrCount = 0;

  /// 后台只数一遍“有多少张照片识别出过文字”，给侧栏徽标用。
  /// 设置里没记过（老版本升级上来）时才跑，数完就把结果写进设置，下次不再扫。
  Future<void> _countOcrLazy() async {
    if (ocrLoaded || _ocrLoading != null) return;
    try {
      final f = File(_p('ocr.json'));
      if (!f.existsSync()) return;
      final n = await Isolate.run(() {
        final index = jsonDecode(f.readAsStringSync()) as Map;
        return index.values
            .where((value) => value is String && value.isNotEmpty)
            .length;
      });
      if (n <= 0 || ocrLoaded || _ocrLoading != null) return;
      ocrCount = n;
      _settingsOcrCount = n;
      _saveSettings();
      notifyListeners();
    } catch (_) {}
  }

  /// 真正把文字识别结果读进内存。重复调用只会读一次。
  Future<void> ensureOcr() {
    if (ocrLoaded) return Future.value();
    return _ocrLoading ??= () async {
      try {
        final f = File(_p('ocr.json'));
        if (f.existsSync()) {
          final data = await readIndex(f.path);
          if (data is Map) {
            ocr.clear();
            data.forEach((k, v) {
              if (v is String && v.isNotEmpty) ocr[k as String] = v;
            });
            ocrCount = ocr.length;
            _saveSettings();
          }
        }
      } catch (_) {}
      ocrLoaded = true;
      _bumpData();
      notifyListeners();
    }();
  }

  // ---------- 导出压缩副本 ----------

  /// 导出范围：all 全部 / motion 实况 / year 某一年 / person 某个人
  String exportScope = 'all';
  int? exportYear;
  int? exportCluster;

  /// 长边上限，0 表示保持原尺寸。
  int exportPx = 2048;
  double exportQuality = 0.85;
  bool exportKeepMeta = true;

  /// 本次导出的累计体积（原图 / 副本），供界面实时显示省了多少。
  int exportInBytes = 0;
  int exportOutBytes = 0;
  int exportFailed = 0;
  String? exportDir;
  String? exportZipPath;

  /// 最近一次云端备份记录（cloud_backup.json），由助手把导出包传到网盘后回写。
  Map<String, dynamic>? cloudBackup;

  double get exportSavedRatio => exportInBytes <= 0
      ? 0
      : (1 - exportOutBytes / exportInBytes).clamp(0.0, 1.0);

  List<MediaFile> exportTargets() {
    Iterable<MediaFile> base = files.where((f) => f.isImage);
    switch (exportScope) {
      case 'motion':
        base = base.where((f) => f.isMotion);
      case 'year':
        final y = exportYear;
        base = y == null
            ? const []
            : base.where((f) => f.effectiveDate.year == y);
      case 'person':
        final id = exportCluster;
        final c = clusters.where((c) => c.id == id).firstOrNull;
        if (c == null) {
          base = const [];
        } else {
          final want = c.files.toSet();
          base = base.where((f) => want.contains(f.fullPath));
        }
      default:
        break;
    }
    return base.toList();
  }

  DesktopExport? _exportBatch;
  bool _exportArchiving = false;
  bool get exportArchiving => _exportArchiving;
  bool get canArchiveExport =>
      !_exportArchiving &&
      !jobs[JobKind.export].isRunning &&
      exportDir != null &&
      exportOutBytes > 0;

  void resetExportBatch() {
    if (_exportArchiving || jobs[JobKind.export].isRunning) return;
    _exportBatch = null;
    exportDir = null;
    exportZipPath = null;
    exportInBytes = 0;
    exportOutBytes = 0;
    exportFailed = 0;
    jobs.reset(JobKind.export);
  }

  Future<void> _runExport(Job job) async {
    if (_exportArchiving) {
      job.finish(JobState.error, note: '请等待当前压缩包完成后再导出。');
      return;
    }
    if (!EnginePaths.coreAvailable) {
      job.finish(JobState.error, note: '没有找到导出引擎，请检查安装包。');
      return;
    }
    final options = (
      pixels: exportPx,
      quality: exportQuality,
      keepMetadata: exportKeepMeta,
    );
    final existing = _exportBatch;
    final DesktopExport batch;
    if (existing != null &&
        existing.options == options &&
        job.done < existing.total) {
      batch = existing;
    } else {
      final targets = exportTargets();
      if (targets.isEmpty) {
        job.update(done: 0, total: 0);
        job.finish(JobState.done, note: '这个范围内没有可导出的照片。');
        return;
      }
      final parent = '${EnginePaths.home}/Pictures/相册导出';
      try {
        final dir = await _createOutput(parent, '菜鱼副本');
        batch = DesktopExport(Directory(dir), targets, options);
      } on FileSystemException {
        job.finish(JobState.error, note: '无法创建导出目录，请检查权限和磁盘空间。');
        return;
      }
      _exportBatch = batch;
      exportDir = batch.directory.path;
    }
    exportZipPath = null;
    void progress() {
      exportInBytes = batch.inputBytes;
      exportOutBytes = batch.outputBytes;
      exportFailed = batch.failures;
      job.update(
        done: batch.completed,
        total: batch.total,
        note: job.shouldStop ? '正在暂停…' : '已写出 ${fmtBytes(exportOutBytes)}',
      );
    }

    String? problem;
    try {
      await batch.run(
        launch: (config) => Process.start(
          EnginePaths.core,
          ['export'],
          environment: {
            ...EnginePaths.childEnv({
              'PHOTOCORE_EXPORT_PX': '${config.pixels}',
              'PHOTOCORE_EXPORT_Q': config.quality.toStringAsFixed(2),
              if (config.keepMetadata) 'PHOTOCORE_EXPORT_META': '1',
            }),
          },
          includeParentEnvironment: false,
        ),
        shouldStop: () => job.shouldStop,
        processChanged: (pid, running) {
          if (running) {
            job.pids.add(pid);
          } else {
            job.pids.remove(pid);
          }
        },
        progress: progress,
      );
    } on TimeoutException {
      problem = '导出引擎响应超时，可以重试；已完成的副本不会重写。';
    } on ProcessException {
      problem = '导出引擎意外中断，可以重试。';
    } on FileSystemException {
      problem = '无法写入副本，请检查目标磁盘的空间和权限。';
    }
    progress();
    if (batch.outputBytes > 0) {
      try {
        final file = File(_p('export-last.json'));
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(
          jsonEncode({
            'at': DateTime.now().toIso8601String(),
            'dir': exportDir,
            'inBytes': exportInBytes,
            'outBytes': exportOutBytes,
            'total': batch.total,
          }),
          flush: true,
        );
        await temp.rename(file.path);
      } on FileSystemException catch (error) {
        debugPrint('无法记录导出批次：${error.message}');
      }
    }
    if (job.shouldStop && batch.completed < batch.total) {
      job.finish(JobState.paused, note: '已暂停。继续时只处理未成功的照片；退出后可另开新批次。');
    } else if (problem != null || exportOutBytes == 0) {
      job.finish(JobState.error, note: problem ?? '没有写出可用副本，请检查源文件后再试。');
    } else {
      job.finish(
        JobState.done,
        note:
            '已写出 ${fmtBytes(exportOutBytes)}${exportFailed > 0 ? ' · $exportFailed 张失败' : ''}',
      );
    }
    notifyListeners();
  }

  Future<String?> makeExportZip() async {
    if (!canArchiveExport) return null;
    _exportArchiving = true;
    notifyListeners();
    try {
      final zip = await _archiveOnDesktop(exportDir!, '菜鱼压缩副本');
      if (zip != null) exportZipPath = zip;
      return zip;
    } finally {
      _exportArchiving = false;
      notifyListeners();
    }
  }

  /// 重开应用后把上次导出的体积/目录捡回来，卡片不会显示成“→ 0 B”。
  void _restoreLastExport() {
    try {
      final f = File(_p('export-last.json'));
      if (!f.existsSync()) return;
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map) return;
      final dir = j['dir'] as String?;
      if (dir != null && Directory(dir).existsSync()) exportDir = dir;
      exportInBytes = (j['inBytes'] as num?)?.toInt() ?? 0;
      exportOutBytes = (j['outBytes'] as num?)?.toInt() ?? 0;
    } catch (_) {}
  }

  /// 读最近一次云端备份记录（由助手把压缩包传到网盘后写入）。
  Future<void> refreshCloudBackup() async {
    try {
      final f = File(_p('cloud_backup.json'));
      if (!f.existsSync()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is Map<String, dynamic>) {
        cloudBackup = j;
        notifyListeners();
      }
    } catch (_) {}
  }

  // ---------- 人脸 ----------

  Future<void> _loadClusters() async {
    final request = ++_clusterRequest;
    final file = File(_p('faces.json'));
    if (!file.existsSync()) {
      clusters = [];
      return;
    }
    try {
      final data = await readIndex(file.path) as Map<String, dynamic>;
      if (request != _clusterRequest) return;
      clusters = [
        for (final row in data['clusters'] as List)
          if (FaceCluster.fromIndex(row, (path) => byPath(path) != null) case final cluster?) cluster,
      ];
    } catch (_) {
      if (request == _clusterRequest) clusters = [];
    }
  }

  Future<void> _runFace(Job job) async {
    if (!EnginePaths.faceAvailable) {
      job.finish(JobState.unavailable, note: '没有找到人脸分析引擎');
      notifyListeners();
      return;
    }
    if (root.isEmpty) {
      job.finish(JobState.idle, note: '请先扫描照片');
      notifyListeners();
      return;
    }
    job.update(note: '正在启动分析引擎…');
    Process process;
    try {
      process = await Process.start(EnginePaths.core, [
        'face',
        '--root',
        root,
        '--db',
        EnginePaths.faceDb,
        '--out',
        _p('faces.json'),
      ], environment: EnginePaths.childEnv());
    } catch (e) {
      job.finish(JobState.error, note: '人脸分析引擎启动失败：$e');
      notifyListeners();
      return;
    }
    job.pids.add(process.pid);
    var finished = false;
    var failure = '';
    var stopped = false;
    final stdoutDone = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          final parts = line.split(' ');
          if (parts.length >= 3 && parts.first == 'PROGRESS') {
            job.update(
              done: int.tryParse(parts[1]) ?? job.done,
              total: int.tryParse(parts[2]) ?? job.total,
            );
          } else if (line.startsWith('CURRENT ')) {
            job.setCurrent(line.substring(8));
          } else if (parts.length >= 3 && parts.first == 'PARTIAL') {
            job.addRecent('已找到 ${parts[1]} 位人物');
            unawaited(
              _loadClusters().then((_) {
                if (section == Section.people) notifyListeners();
              }),
            );
          } else if (line.startsWith('STOPPED')) {
            // 引擎收到暂停信号：这是中途停下，不是跑完
            stopped = true;
          } else if (line.startsWith('DONE ')) {
            finished = true;
          } else if (line.startsWith('ERROR ')) {
            failure = line.substring(6);
          }
        })
        .asFuture<void>();
    // 引擎会输出大量警告，必须持续读走，否则管道满了引擎会被卡住；最后几行留作出错时的线索
    final errTail = <String>[];
    final stderrDone = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((l) {
          if (l.trim().isNotEmpty) {
            errTail.add(l.trim());
            if (errTail.length > 3) errTail.removeAt(0);
          }
        })
        .asFuture<void>();
    if (job.shouldStop) process.kill();
    final int code;
    try {
      final result = await (process.exitCode, stdoutDone, stderrDone).wait;
      code = result.$1;
    } finally {
      job.pids.remove(process.pid);
      job.setCurrent(null);
    }
    if (stopped || job.shouldStop) {
      // 先判暂停：引擎被信号打断时也可能补一行 DONE，别把它当成跑完
      await _loadClusters();
      job.finish(JobState.paused, note: '已暂停，下次从这里继续');
    } else if (code == 0 && finished) {
      await _loadClusters();
      job.finish(
        JobState.done,
        note:
            '${clusters.length} 位人物 · ${_fmtCount(clusters.fold<int>(0, (a, c) => a + c.count))} 张照片',
      );
    } else {
      // 引擎自己挂了（比如依赖损坏）：明确告诉用户原因，不能显示成“已暂停”
      final reason = failure.isNotEmpty ? failure : errTail.join(' / ');
      job.finish(
        JobState.error,
        note: '人脸分析出错了：${reason.isEmpty ? '引擎意外退出（$code）' : reason}',
      );
    }
    notifyListeners();
  }

  // ---------- 实验室：实况互转 ----------

  late final motion = MotionBatch(
    createOutput: () =>
        _createOutput('${EnginePaths.home}/Pictures/相册导出/实况转换', '实况'),
    createArchive: (source) => _archiveOnDesktop(source, '菜鱼实况'),
  );
  bool _motionWasBusy = false;

  void _onMotionChanged() {
    if (_motionWasBusy == motion.busy) return;
    _motionWasBusy = motion.busy;
    notifyListeners();
  }

  static bool canSplitMotion(MediaFile file) =>
      file.isMotion &&
      file.motionPlatform != 'iOS' &&
      const {'.jpg', '.jpeg'}.contains(file.suffix.toLowerCase());

  Future<void> splitMotion({MediaFile? selected}) => motion.split(
    (selected == null ? files : [selected])
        .where(canSplitMotion)
        .map((file) => file.fullPath),
  );

  static Future<String> _createOutput(String parent, String label) async {
    await Directory(parent).create(recursive: true);
    final stamp = DateTime.now()
        .toIso8601String()
        .substring(0, 19)
        .replaceAll(':', '-');
    return (await Directory(parent).createTemp('$label-$stamp-')).path;
  }

  static Future<String?> _archiveOnDesktop(String source, String label) async {
    Directory? staging;
    try {
      final desktop = '${EnginePaths.home}/Desktop';
      await Directory(desktop).create(recursive: true);
      staging = await Directory(desktop).createTemp('.$label-');
      final temporary = '${staging.path}/backup.zip';
      final archive = await Process.run('/usr/bin/ditto', [
        '-c',
        '-k',
        '--norsrc',
        '--keepParent',
        source,
        temporary,
      ]);
      if (archive.exitCode != 0) return null;
      final checked = await Process.run('/usr/bin/unzip', ['-tqq', temporary]);
      if (checked.exitCode != 0) return null;
      final name = staging.path.split('/').last.replaceFirst('.', '');
      return (await File(temporary).rename('$desktop/$name.zip')).path;
    } on Exception {
      return null;
    } finally {
      try {
        await staging?.delete(recursive: true);
      } on FileSystemException catch (error) {
        debugPrint('无法清理临时打包目录：${error.message}');
      }
    }
  }

  // ---------- 网盘上传队列 ----------

  /// 待上传的包（应用负责打包 + 记账，真正传输由带网盘授权的助手动刀）。
  List<Map<String, dynamic>> cloudQueue = [];

  static String get cloudQueuePath =>
      '${EnginePaths.supportDir}/cloud_upload_queue.json';

  void _loadCloudQueue() {
    try {
      final f = File(cloudQueuePath);
      if (!f.existsSync()) return;
      final list = jsonDecode(f.readAsStringSync());
      if (list is List) {
        cloudQueue = [
          for (final e in list)
            if (e is Map) Map<String, dynamic>.from(e),
        ];
      }
    } catch (_) {}
  }

  void _saveCloudQueue() {
    try {
      final tmp = File('${cloudQueuePath}.tmp');
      tmp.writeAsStringSync(jsonEncode(cloudQueue));
      tmp.renameSync(cloudQueuePath);
    } catch (_) {}
  }

  /// 把一个包排进上传队列（同一路径不重复排）。
  void enqueueUpload(String path, {String? note}) {
    if (cloudQueue.any((e) => e['path'] == path)) return;
    final f = File(path);
    cloudQueue.add({
      'path': path,
      'name': path.split('/').last,
      'bytes': f.existsSync() ? f.lengthSync() : 0,
      'at': DateTime.now().toIso8601String(),
      'status': 'pending',
      if (note != null) 'note': note,
    });
    _saveCloudQueue();
    notifyListeners();
  }

  /// 助手传完后标记（应用这边也认这条记录，避免重复传）。
  void markUploaded(String path, {String? remote}) {
    for (var i = 0; i < cloudQueue.length; i++) {
      if (cloudQueue[i]['path'] == path) {
        cloudQueue[i] = {
          ...cloudQueue[i],
          'status': 'uploaded',
          'remote': remote ?? '',
          'doneAt': DateTime.now().toIso8601String(),
        };
      }
    }
    _saveCloudQueue();
    notifyListeners();
  }

  // ---------- 占用分析 ----------

  // ---------- 缩略图缓存 ----------

  static String get thumbDir => '${EnginePaths.supportDir}/thumbs';
  static Set<String> _thumbnailNames = {};

  static Future<Set<String>> _loadThumbnailIndex(String path) =>
      Isolate.run(() {
        final names = <String>{};
        try {
          for (final entry in Directory(path).listSync(followLinks: false)) {
            if (entry is File && entry.path.endsWith('.jpg')) {
              names.add(entry.path.substring(entry.path.lastIndexOf('/') + 1));
            }
          }
        } on FileSystemException {
          return names;
        }
        return names;
      });

  // ---------- 视频时长 ----------

  /// 抽帧时引擎会顺手回吐时长，存在一个小 JSON 里：网格右下角的 0:12 出自这里。
  static String get videoMetaPath =>
      '${EnginePaths.supportDir}/video_meta.json';

  /// key = 视频完整路径，value = 毫秒
  final Map<String, int> videoDurations = {};

  Future<void> _loadVideoMeta() async {
    try {
      final f = File(videoMetaPath);
      if (!f.existsSync()) return;
      final m = await readIndex(f.path) as Map<String, dynamic>;
      videoDurations
        ..clear()
        ..addAll(m.map((k, v) => MapEntry(k, (v as num).toInt())));
    } catch (_) {}
  }

  void _saveVideoMeta() {
    if (videoDurations.isEmpty) return;
    unawaited(_writeJson(videoMetaPath, videoDurations));
  }

  /// 视频时长（毫秒），未知返回 null。
  static int? durationOf(String fullPath) =>
      _instance?.videoDurations[fullPath];

  /// 缓存文件名：FNV-1a 32 位 + 路径长度。Dart 的 String.hashCode 不保证跨版本
  /// 稳定，用它做磁盘缓存名会导致升级后整库缓存全部失效。
  static String thumbName(String fullPath) {
    var h = 0x811c9dc5;
    for (final c in fullPath.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return '${h.toRadixString(16).padLeft(8, '0')}_${fullPath.length}';
  }

  static String thumbPathOf(String fullPath) =>
      '$thumbDir/${thumbName(fullPath)}.jpg';

  /// 某张照片的缓存缩略图路径（不存在就返回 null）
  static String? thumbOf(String fullPath) {
    final name = '${thumbName(fullPath)}.jpg';
    return _thumbnailNames.contains(name) ? '$thumbDir/$name' : null;
  }

  static bool thumbExists(String fullPath) =>
      _thumbnailNames.contains('${thumbName(fullPath)}.jpg');

  _StorageStats? _storageStats;
  bool get storageReady => _storageStats?.root == root;

  static Future<_StorageStats> _calculateStorage(
    List<MediaFile> library,
    String folder,
  ) => Isolate.run(() => _StorageStats(library, folder));

  Future<void> prepareStorage() async {
    if (storageReady) return;
    final library = files;
    final result = await _calculateStorage(library, root);
    if (identical(library, files) && result.root == root)
      _storageStats = result;
  }

  _StorageStats get _stats {
    final cached = _storageStats;
    if (cached != null && cached.root == root) return cached;
    return _storageStats = _StorageStats(files, root);
  }

  int get totalPhotoBytes => _stats.total;
  Map<String, int> get countsByKind => _stats.counts;

  /// 体积最大的 N 个文件
  List<MediaFile> biggestFiles([int n = 5]) {
    if (n <= 5)
      return [for (final index in _stats.largest.take(n)) files[index]];
    final list = [...files]..sort((a, b) => b.size.compareTo(a.size));
    return list.take(n).toList();
  }

  /// 正在运行的任务进程合计 CPU / 内存
  ({double cpu, int memKb, int procs}) get engineUsage {
    var c = 0.0;
    var m = 0;
    var n = 0;
    for (final job in jobs.all) {
      if (job.pids.isEmpty) continue;
      c += job.cpu;
      m += job.memKb;
      n += job.pids.length;
    }
    return (cpu: c, memKb: m, procs: n);
  }

  /// 照片按后缀的体积分布，用于“空间去哪了”的粗分类
  Map<String, int> get bytesByFormat => _stats.formats;

  /// 按“照片类型”分类的体积：普通图片 / 实况照片 / 视频。
  /// 实况照片本身是 HEIC+一段 MOV，用户感知上是一张图，单独算一类。
  Map<String, int> get bytesByKind => _stats.kinds;

  /// 按年：每年的体积和数量，用于“哪一年占得最多”。
  List<MapEntry<String, int>> bytesByYear({int n = 40}) {
    return _stats.years.take(n).toList();
  }

  /// 按年月：最近 n 个月，顺带给出每月张数。
  List<({String month, int bytes, int count})> bytesByMonth({int n = 12}) {
    return _stats.months.take(n).toList();
  }

  /// 按拍摄设备：型号（没有型号就用品牌），回答“哪个设备拍的最占空间”。
  List<MapEntry<String, int>> bytesByDevice({int n = 5}) {
    return _stats.devices.take(n).toList();
  }

  /// 有定位信息的照片数，以及大致覆盖的城市数（0.5° 网格 ≈ 50km 粗聚类）。
  ({int located, int grids}) get geoCoverage => _stats.coverage;

  /// 按一级子目录分组的体积（前 n 个）。用户问“占用到底花在哪”，
  /// 格式只能回答一半，另一半是“哪个文件夹占得最多”。
  List<MapEntry<String, int>> bytesByFolder([int n = 5]) {
    return _stats.folders.take(n).toList();
  }

  // ---------- 设置：空间占用与清空 ----------

  /// 各项占用空间。索引和识别结果可以清理；照片原件不属于这里，只做展示。
  Future<List<StorageItem>> storageItems() async {
    Future<int> size(String p) async {
      try {
        return await File(p).length();
      } catch (_) {
        return 0;
      }
    }

    Future<int> dirSize(String p) => Isolate.run(() {
      try {
        var total = 0;
        for (final e in Directory(
          p,
        ).listSync(recursive: true, followLinks: false)) {
          if (e is File) {
            try {
              total += e.lengthSync();
            } catch (_) {}
          }
        }
        return total;
      } catch (_) {
        return 0;
      }
    });
    final dir = EnginePaths.supportDir;
    final items = [
      StorageItem(
        '照片索引',
        await size('$dir/scan-cache.json'),
        hint: '文件名、时间、尺寸等',
        key: 'index',
      ),
      StorageItem('相似度特征', await size('$dir/hashes.json'), key: 'hashes'),
      StorageItem(
        '图中文字',
        await size('$dir/ocr.json') + await size('$dir/ocr.backup.json'),
        key: 'ocr',
      ),
      StorageItem(
        '缩略图缓存',
        await dirSize(thumbDir),
        hint: '让浏览滚动更快，删了会自动重建',
        key: 'thumbs',
      ),
      StorageItem(
        '人脸分析结果',
        await size('$dir/faces.json') + await size(EnginePaths.faceDb),
        isCache: false,
        hint: '只删人脸库，索引和缩略图保留',
        key: 'faces',
      ),
      StorageItem(
        '人脸封面',
        await dirSize('$dir/face_covers'),
        isCache: false,
        hint: '删了会回落到照片原图',
        key: 'covers',
      ),
      StorageItem(
        '其他',
        await size('$dir/jobs.json') +
            await size('$dir/people.json') +
            await size('$dir/settings.json'),
      ),
      // 导出的压缩副本可能好几个 GB，放在照片库旁边，用户容易忘了它还占着盘
      StorageItem(
        '导出副本',
        await dirSize('${EnginePaths.home}/Pictures/相册导出'),
        isCache: false,
        hint: '导出的压缩副本，删了不影响原图',
        key: 'export',
      ),
    ];
    return items;
  }

  bool get canClearCache =>
      !_exportArchiving && !motion.busy && !jobs.anyRunning;

  /// 只清某一项，保留其它数据和界面状态——不会退回首页。
  /// key: index / hashes / ocr / thumbs / faces
  Future<bool> clearStorage(String key) async {
    if (!canClearCache) return false;
    final dir = EnginePaths.supportDir;
    var complete = true;
    Future<void> delFile(String p) async {
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } on FileSystemException {
        complete = false;
      }
    }

    Future<void> delDir(String p) async {
      try {
        final d = Directory(p);
        if (await d.exists()) await d.delete(recursive: true);
      } on FileSystemException {
        complete = false;
      }
    }

    switch (key) {
      case 'index':
        await delFile('$dir/scan-cache.json');
        _scanSaved = false;
        indexCreatedAt = null;
        loadedFromCache = false;
        lastScanMessage = null;
        break;
      case 'hashes':
        await delFile('$dir/hashes.json');
        similarity.hashes.clear();
        _duplicateRequest++;
        _duplicateGroups = [];
        duplicatesReady = false;
        jobs.reset(JobKind.similarity);
        break;
      case 'ocr':
        await delFile('$dir/ocr.json');
        await delFile('$dir/ocr.backup.json');
        ocr.clear();
        _visCache = null;
        ocrCount = 0;
        jobs.reset(JobKind.ocr);
        break;
      case 'thumbs':
        await delDir(thumbDir);
        if (complete) {
          _thumbnailNames.clear();
        } else {
          _thumbnailNames = await _loadThumbnailIndex(thumbDir);
        }
        break;
      case 'covers':
        await delDir('$dir/face_covers');
        break;
      case 'export':
        await delDir('${EnginePaths.home}/Pictures/相册导出');
        if (complete) {
          resetExportBatch();
          motion.reset();
        }
        break;
      case 'faces':
        _clusterRequest++;
        await delFile('$dir/faces.json');
        await delFile('$dir/people.json');
        await delDir('$dir/face_covers');
        for (final suffix in ['', '-wal', '-shm']) {
          await delFile('${EnginePaths.faceDb}$suffix');
        }
        clusters = [];
        jobs.reset(JobKind.face);
        break;
      default:
        return false;
    }
    _saveSettings();
    notifyListeners();
    return complete;
  }

  /// 清空索引和识别结果（不动照片原图，也不动人脸分析库，除非 [includeFace]）。
  /// 返回是否成功；有任务在运行时不会执行。
  Future<bool> clearCache({bool includeFace = false}) async {
    if (!canClearCache) return false;
    for (final name in [
      'scan-cache.json',
      'hashes.json',
      'ocr.json',
      'faces.json',
      'people.json',
      'jobs.json',
    ]) {
      try {
        final f = File(_p(name));
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    for (final d in [thumbDir, '${EnginePaths.supportDir}/face_covers']) {
      try {
        final dir = Directory(d);
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
    if (includeFace) {
      for (final name in [
        EnginePaths.faceDb,
        '${EnginePaths.faceDb}-wal',
        '${EnginePaths.faceDb}-shm',
      ]) {
        try {
          final f = File(name);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    _thumbnailNames.clear();
    files = [];
    _cache.clear();
    similarity.hashes.clear();
    ocr.clear();
    clusters = [];
    _duplicateGroups = [];
    duplicatesReady = false;
    loadedFromCache = false;
    indexCreatedAt = null;
    indexUpdatedAt = null;
    lastScanMessage = null;
    for (final k in JobKind.values) {
      jobs.reset(k);
    }
    _saveSettings();
    notifyListeners();
    return true;
  }

  /// 出厂化：把应用生成的一切都删掉、设置回默认、回到第一次打开的样子。
  /// 比「清空缓存」多清：人物与人物名字、人脸库、导出副本、网盘备份记录、
  /// ocr 备份文件、jobs、以及 settings.json（主题、自动分析开关、照片文件夹）
  /// —— 清完会走引导页，并重新弹「准备工作」面板。
  Future<bool> factoryReset() async {
    if (!canClearCache) return false;
    final dir = EnginePaths.supportDir;
    Future<void> delFile(String p) async {
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }

    Future<void> delDir(String p) async {
      try {
        final d = Directory(p);
        if (await d.exists()) await d.delete(recursive: true);
      } catch (_) {}
    }

    for (final name in [
      'scan-cache.json',
      'hashes.json',
      'ocr.json',
      'ocr.backup.json',
      'faces.json',
      'people.json',
      'jobs.json',
      'cloud_backup.json',
      'export-last.json',
      'motion_lab.json',
      'settings.json',
    ]) {
      await delFile('$dir/$name');
    }
    for (final d in [
      thumbDir,
      '$dir/face_covers',
      '${EnginePaths.home}/Pictures/相册导出',
    ]) {
      await delDir(d);
    }
    for (final suffix in ['', '-wal', '-shm']) {
      await delFile('${EnginePaths.faceDb}$suffix');
    }

    // 内存状态全部清掉
    _thumbnailNames.clear();
    motion.reset();
    root = '';
    files = [];
    _cache.clear();
    similarity.hashes.clear();
    ocr.clear();
    clusters = [];
    _duplicateGroups = [];
    duplicatesReady = false;
    loadedFromCache = false;
    indexCreatedAt = null;
    indexUpdatedAt = null;
    lastScanMessage = null;
    resetExportBatch();
    cloudBackup = null;

    // 设置回默认（等于第一次装好）
    autoAnalyze = false;
    autoThumbs = false;
    accuratePhotos = false;
    themeMode = 'dark';
    photoKind = 'all';
    _photoDates = null;
    _filters = const {};
    byDay = true;
    thumbnailExtent = 180;
    parallelism = 0;
    exportScope = 'all';
    exportYear = null;
    exportCluster = null;
    exportPx = 2048;
    exportQuality = 0.85;
    exportKeepMeta = true;
    ocrCount = 0;
    setupPrompt = true;
    section = Section.photos;
    selectedPath = null;

    for (final k in JobKind.values) {
      jobs.reset(k);
    }
    _saveSettings();
    await jobs.save();
    notifyListeners();
    return true;
  }

  /// 上次退出时可能遗留的助手进程：启动时清掉，避免它们在后台白跑。
  /// 只动「父进程已经是 1（被 launchd 过继）」的孤儿，不碰用户自己在终端里跑的引擎。
  Future<void> _killOrphanHelpers() async {
    if (!Platform.isMacOS && !Platform.isLinux) return;
    for (final pattern in [
      'PhotoIndex/bin/ocr_helper',
      'PhotoIndex/bin/hash_helper',
      'PhotoIndex/export_faces.py',
    ]) {
      try {
        await Process.run('pkill', ['-f', pattern]);
      } catch (_) {}
    }
    try {
      final core = EnginePaths.core;
      final r = await Process.run('ps', ['-A', '-o', 'pid=,ppid=,command=']);
      for (final line in const LineSplitter().convert(r.stdout as String)) {
        final t = line.trim();
        if (!t.contains(core)) continue;
        final parts = t.split(RegExp(r'\s+'));
        if (parts.length < 4) continue;
        final pid = int.tryParse(parts[0]);
        final ppid = int.tryParse(parts[1]);
        if (pid == null || ppid != 1) continue;
        // 只清我们自己的子命令，别误伤 bench / 用户手动跑的其它命令
        final sub = parts[3];
        if (!const {'face', 'thumb', 'ocr', 'export', 'hash'}.contains(sub))
          continue;
        try {
          Process.killPid(pid, ProcessSignal.sigkill);
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<bool> _writeJson(String path, Object data) async {
    try {
      await _writers.putIfAbsent(path, () => IndexWriter(path)).save(data);
      return true;
    } on FileSystemException {
      return false;
    }
  }
}
