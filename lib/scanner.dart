/// 应用内照片扫描器 — 只读，快速，零原生插件。
///
/// 只读取文件头（前 512KB）解析 EXIF 和实况标记，不加载整张图片，
/// 保证数万张照片也能快速扫描。
library;

import 'dart:io';
import 'dart:typed_data';

/// 扫描缓存版本。读取或配对规则变化时加一，
/// 老缓存会在下次检查时自动重读文件头，用户不用手动重建索引。
const int kScanCacheVersion = 6;

class MediaFile {
  static int newestFirst(MediaFile first, MediaFile second) {
    final date = second.effectiveDate.compareTo(first.effectiveDate);
    return date != 0 ? date : first.fullPath.compareTo(second.fullPath);
  }
  final String name;
  final String fullPath;
  final String relPath;
  final int size;
  final String suffix;
  final DateTime modified;
  String? make;
  String? model;
  DateTime? dateTaken;
  String dateSource = ''; // exif / filename / modified
  int width = 0;
  int height = 0;

  // 实况照片
  bool isMotion = false;
  String motionPlatform = ''; // iOS / Android
  String motionVendor = ''; // Apple / Google / Samsung / Xiaomi / Unknown
  String motionType =
      ''; // google_container / embedded_ftyp / companion / apple_live
  int motionVideoLength = 0;
  int motionVideoOffset = 0;
  String? motionCompanion;

  // 拍摄信息（相机参数 / 地理位置）
  double? gpsLat;
  double? gpsLon;
  String? lens;
  double? fNumber; // 光圈
  double? exposureSec; // 快门（秒）
  int? iso;
  double? focalMm; // 焦距

  MediaFile({
    required this.name,
    required this.fullPath,
    required this.relPath,
    required this.size,
    required this.suffix,
    required this.modified,
  });

  bool get isVideo =>
      const ['.mp4', '.mov', '.avi', '.mkv', '.m4v', '.3gp'].contains(suffix);
  bool get isImage => const [
    '.jpg',
    '.jpeg',
    '.png',
    '.heic',
    '.heif',
    '.webp',
    '.bmp',
    '.gif',
    '.tiff',
    '.dng',
  ].contains(suffix);

  String get sizeText => size >= 1048576
      ? '${(size / 1048576).toStringAsFixed(1)} MB'
      : '${(size / 1024).toStringAsFixed(0)} KB';

  DateTime get effectiveDate => dateTaken ?? modified;
  String get dateText => effectiveDate.toString().substring(0, 19);
  String get dayKey =>
      '${effectiveDate.year}-${effectiveDate.month.toString().padLeft(2, '0')}-${effectiveDate.day.toString().padLeft(2, '0')}';

  String get motionLabel => isMotion ? '$motionPlatform·$motionVendor' : '';

  /// 搜索用的预拼小写串。用户每敲一个字母都要把 1.8 万张照片的
  /// 文件名/路径/设备/日期拼一遍，光拼串就要 100 多毫秒，输入自然卡。
  /// 这里第一次用到时拼好留着（每张约 90 字节，共 1.6MB，换掉每次按键的卡顿）。
  String? _searchBlob;
  String get searchBlob => _searchBlob ??=
      '$name $relPath ${make ?? ''} ${model ?? ''} $dateText $motionLabel'
          .toLowerCase();

  /// 序列化到扫描缓存。
  Map<String, dynamic> toJson() => {
    'v': kScanCacheVersion,
    'size': size,
    'mtime': modified.millisecondsSinceEpoch,
    'make': make,
    'model': model,
    'dateTaken': dateTaken?.toIso8601String(),
    'dateSource': dateSource,
    'width': width,
    'height': height,
    'isMotion': isMotion,
    'motionPlatform': motionPlatform,
    'motionVendor': motionVendor,
    'motionType': motionType,
    'motionVideoLength': motionVideoLength,
    'motionVideoOffset': motionVideoOffset,
    if (motionCompanion != null) 'motionCompanion': motionCompanion,
    if (gpsLat != null) 'gpsLat': gpsLat,
    if (gpsLon != null) 'gpsLon': gpsLon,
    if (lens != null) 'lens': lens,
    if (fNumber != null) 'fNumber': fNumber,
    if (exposureSec != null) 'exposureSec': exposureSec,
    if (iso != null) 'iso': iso,
    if (focalMm != null) 'focalMm': focalMm,
  };

  /// 从扫描缓存恢复（路径信息由调用方提供）。
  static MediaFile? fromJson(
    String fullPath,
    String relPath,
    String name,
    Map<String, dynamic> j,
  ) {
    try {
      final suffix = _ext(name);
      final item = MediaFile(
        name: name,
        fullPath: fullPath,
        relPath: relPath,
        size: j['size'] as int? ?? 0,
        suffix: suffix,
        modified: DateTime.fromMillisecondsSinceEpoch(j['mtime'] as int? ?? 0),
      );
      item.make = j['make'] as String?;
      item.model = j['model'] as String?;
      final d = j['dateTaken'] as String?;
      if (d != null) item.dateTaken = DateTime.tryParse(d);
      item.dateSource = j['dateSource'] as String? ?? '';
      item.width = j['width'] as int? ?? 0;
      item.height = j['height'] as int? ?? 0;
      item.isMotion = j['isMotion'] as bool? ?? false;
      item.motionPlatform = j['motionPlatform'] as String? ?? '';
      item.motionVendor = j['motionVendor'] as String? ?? '';
      item.motionType = j['motionType'] as String? ?? '';
      item.motionVideoLength = j['motionVideoLength'] as int? ?? 0;
      item.motionVideoOffset = j['motionVideoOffset'] as int? ?? 0;
      item.motionCompanion = j['motionCompanion'] as String?;
      item.gpsLat = (j['gpsLat'] as num?)?.toDouble();
      item.gpsLon = (j['gpsLon'] as num?)?.toDouble();
      item.lens = j['lens'] as String?;
      item.fNumber = (j['fNumber'] as num?)?.toDouble();
      item.exposureSec = (j['exposureSec'] as num?)?.toDouble();
      item.iso = j['iso'] as int?;
      item.focalMm = (j['focalMm'] as num?)?.toDouble();
      return item;
    } catch (_) {
      return null;
    }
  }
}

const _imageExts = {
  '.jpg',
  '.jpeg',
  '.png',
  '.heic',
  '.heif',
  '.webp',
  '.bmp',
  '.gif',
  '.tiff',
  '.tif',
  '.dng',
};
const _videoExts = {'.mp4', '.mov', '.avi', '.mkv', '.m4v', '.3gp'};

class ScanResult {
  final List<MediaFile> files;
  final Duration elapsed;
  final int errors;
  final String root;
  final int cacheHits; // 命中缓存、未重新读取的文件数
  final int refreshed; // 本次重新解析的文件数
  final bool stopped; // 是否被中断
  ScanResult({
    required this.files,
    required this.elapsed,
    required this.errors,
    required this.root,
    this.cacheHits = 0,
    this.refreshed = 0,
    this.stopped = false,
  });
}

typedef ScanProgress = void Function(int done, int total);

/// 递归扫描目录，只读。
///
/// [cache] 是上次的扫描缓存（完整路径 → 元数据）。大小和修改时间都没变的文件
/// 直接复用缓存，不再读文件头，所以第二次扫描很快。
Future<ScanResult> scanDirectory(
  String rootPath, {
  Map<String, Map<String, dynamic>>? cache,
  List<MediaFile>? previousFiles,
  ScanProgress? onProgress,
  void Function(String path)? onCurrent,
  bool Function()? shouldStop,
}) async {
  final root = Directory(rootPath);
  if (!await root.exists()) throw Exception('目录不存在: $rootPath');

  final sw = Stopwatch()..start();
  final files = <MediaFile>[];
  int errors = 0, cacheHits = 0, refreshed = 0;
  ScanResult interrupted() => ScanResult(
    files: previousFiles ?? files,
    elapsed: sw.elapsed,
    errors: errors,
    root: rootPath,
    cacheHits: cacheHits,
    refreshed: refreshed,
    stopped: true,
  );
  if (shouldStop?.call() ?? false) return interrupted();

  // 一次遍历收集所有媒体文件；文件名集合用于配对检测（iOS Live Photo）
  final companionPaths = <String, String?>{};
  final mediaPaths = <String>[];
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (shouldStop?.call() ?? false) return interrupted();
    if (entity is! File) continue;
    final suffix = _ext(entity.path);
    if (!_imageExts.contains(suffix) && !_videoExts.contains(suffix)) continue;
    mediaPaths.add(entity.path);
    if (suffix == '.mov') {
      final key = _companionKey(entity.path, suffix);
      companionPaths[key] = companionPaths.containsKey(key)
          ? null
          : entity.path;
    }
  }
  final total = mediaPaths.length;
  onProgress?.call(0, total);

  // 并发取所有文件的大小和修改时间
  final stats = <String, FileStat>{};
  const statBatch = 64;
  for (int i = 0; i < total; i += statBatch) {
    if (shouldStop?.call() ?? false) return interrupted();
    final batch = mediaPaths.sublist(i, (i + statBatch).clamp(0, total));
    await Future.wait(
      batch.map((p) async {
        try {
          final s = await File(p).stat();
          if (s.size > 0) stats[p] = s;
        } catch (_) {
          errors++;
        }
      }),
    );
    onProgress?.call((i + batch.length) ~/ 5, total);
  }

  String? companion(String path) {
    final suffix = _ext(path);
    if (!const {'.jpg', '.jpeg', '.heic'}.contains(suffix)) return null;
    final found = companionPaths[_companionKey(path, suffix)];
    return stats.containsKey(found) ? found : null;
  }

  bool matches(String path, Map<String, dynamic>? row, FileStat stat) =>
      row != null &&
      row['v'] == kScanCacheVersion &&
      row['size'] == stat.size &&
      row['mtime'] == stat.modified.millisecondsSinceEpoch &&
      (row['motionPlatform'] == 'Android' ||
          row['motionCompanion'] == companion(path));

  if (previousFiles != null &&
      cache != null &&
      errors == 0 &&
      previousFiles.length == total &&
      cache.length == total &&
      stats.length == total &&
      !(shouldStop?.call() ?? false) &&
      previousFiles.every((file) {
        final stat = stats[file.fullPath];
        return stat != null &&
            matches(file.fullPath, cache[file.fullPath], stat);
      })) {
    sw.stop();
    onProgress?.call(total, total);
    return ScanResult(
      files: previousFiles,
      elapsed: sw.elapsed,
      errors: 0,
      root: rootPath,
      cacheHits: total,
    );
  }

  // 命中缓存的直接复用，其余待解析
  final pending = <String>[];
  final newCache = <String, Map<String, dynamic>>{};
  for (var index = 0; index < mediaPaths.length; index++) {
    final p = mediaPaths[index];
    if (index % 1024 == 0) {
      await Future<void>.delayed(Duration.zero);
      if (shouldStop?.call() ?? false) return interrupted();
    }
    final s = stats[p];
    if (s == null) continue;
    final c = cache?[p];
    if (c != null && matches(p, c, s)) {
      final item = MediaFile.fromJson(
        p,
        _relative(rootPath, p),
        p.substring(p.lastIndexOf('/') + 1),
        c,
      );
      if (item != null) {
        files.add(item);
        newCache[p] = c;
        cacheHits++;
        continue;
      }
    }
    pending.add(p);
  }

  const batchSize = 32;
  int done = 0;
  Future<MediaFile?> _buildItem(String path) async {
    try {
      final s = stats[path]!;
      final suffix = _ext(path);
      final name = path.substring(path.lastIndexOf('/') + 1);
      final item = MediaFile(
        name: name,
        fullPath: path,
        relPath: _relative(rootPath, path),
        size: s.size,
        suffix: suffix,
        modified: s.modified,
      );
      if (suffix == '.jpg' || suffix == '.jpeg') {
        await _readImageHeader(File(path), item, true);
      }
      final paired = companion(path);
      if (paired != null && (!item.isMotion || item.motionPlatform == 'iOS')) {
        item.motionCompanion = paired;
        item.isMotion = true;
        item.motionPlatform = 'iOS';
        item.motionVendor = 'Apple';
        item.motionType = 'apple_live';
      }
      if (item.dateTaken == null) {
        final inferred = _inferDateFromName(item.name);
        if (inferred != null) {
          item.dateTaken = inferred;
          item.dateSource = 'filename';
        } else {
          item.dateSource = 'modified';
        }
      } else {
        item.dateSource = 'exif';
      }
      return item;
    } catch (_) {
      return null;
    }
  }

  for (int bi = 0; bi < pending.length; bi += batchSize) {
    if (shouldStop?.call() ?? false) break;
    final batch = pending.sublist(
      bi,
      (bi + batchSize).clamp(0, pending.length),
    );
    onCurrent?.call(batch.first);
    final results = await Future.wait<MediaFile?>(batch.map(_buildItem));
    for (int k = 0; k < results.length; k++) {
      final item = results[k];
      if (item == null) {
        errors++;
      } else {
        files.add(item);
        newCache[item.fullPath] = item.toJson();
        refreshed++;
      }
    }
    done += batch.length;
    onProgress?.call((total + 4 * (cacheHits + done)) ~/ 5, total);
  }

  if (shouldStop?.call() ?? false) {
    cache?.addAll(newCache);
    return interrupted();
  }
  files.sort(MediaFile.newestFirst);
  if (cache != null) {
    cache
      ..clear()
      ..addAll(newCache);
  }
  onProgress?.call(total, total);
  sw.stop();
  return ScanResult(
    files: files,
    elapsed: sw.elapsed,
    errors: errors,
    root: rootPath,
    cacheHits: cacheHits,
    refreshed: refreshed,
    stopped: (shouldStop?.call() ?? false),
  );
}

String _ext(String path) {
  final i = path.lastIndexOf('.');
  return i >= 0 && i < path.length - 1 ? path.substring(i).toLowerCase() : '';
}

String _companionKey(String path, String suffix) {
  final separator = path.lastIndexOf('/') + 1;
  return '${path.substring(0, separator)}${path.substring(separator, path.length - suffix.length).toLowerCase()}';
}

String _relative(String root, String path) {
  if (path.startsWith(root)) {
    return path
        .substring(root.length)
        .replaceAll('\\', '/')
        .replaceFirst(RegExp(r'^/'), '');
  }
  return path;
}

/// 从文件名推断日期（支持常见安卓/微信/截图命名）。
DateTime? _inferDateFromName(String name) {
  // IMG20261207171851.jpg / IMG_20261207_171851.jpg
  final m1 = RegExp(
    r'(?:IMG|img|DCIM)[_-]?(\d{4})(\d{2})(\d{2})[_-]?(\d{2})(\d{2})(\d{2})',
  ).firstMatch(name);
  if (m1 != null) {
    return _safeDate(m1);
  }
  // mmexport1795882678107.jpg (毫秒时间戳)
  final m2 = RegExp(r'(?:mmexport|weixin|wx_camera_)(\d{13})').firstMatch(name);
  if (m2 != null) {
    final ms = int.tryParse(m2.group(1)!);
    if (ms != null) {
      final d = DateTime.fromMillisecondsSinceEpoch(ms);
      if (d.year >= 2000 && d.year <= 2100) return d;
    }
  }
  // Screenshot_2026-12-07-19-22-44.jpg
  final m3 = RegExp(r'(\d{4})-(\d{2})-(\d{2})[-_](\d{2})-(\d{2})-(\d{2})')
      .firstMatch(name);
  if (m3 != null) return _safeDate(m3);
  // 20261207_171851.jpg
  final m4 = RegExp(r'^(\d{4})(\d{2})(\d{2})[_-](\d{2})(\d{2})(\d{2})')
      .firstMatch(name);
  if (m4 != null) return _safeDate(m4);
  // 纯日期 IMG20261207.jpg
  final m5 = RegExp(r'(?:IMG|img|DCIM)[_-]?(\d{4})(\d{2})(\d{2})(?!\d)')
      .firstMatch(name);
  if (m5 != null &&
      _plausibleDate(
        int.parse(m5.group(1)!),
        int.parse(m5.group(2)!),
        int.parse(m5.group(3)!),
      )) {
    return DateTime.tryParse(
      '${m5.group(1)}-${m5.group(2)}-${m5.group(3)}T00:00:00',
    );
  }
  return null;
}

DateTime? _safeDate(RegExpMatch m) {
  try {
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    final d = int.parse(m.group(3)!);
    final h = int.parse(m.group(4) ?? '0');
    final mi = int.parse(m.group(5) ?? '0');
    final se = int.parse(m.group(6) ?? '0');
    if (!_plausibleDate(y, mo, d, h, mi, se)) return null;
    return DateTime(y, mo, d, h, mi, se);
  } catch (_) {
    return null;
  }
}

/// 只接受 1990 年之后、今年+1 之内的日期，以及合法的月/日/时分秒。
/// 文件名里的长串数字（img26892292_1776…）很容易被误读成日期，
/// 不校验的话会出现“2690 年”这种鬼年份。
bool _plausibleDate(int y, int mo, int d, [int h = 0, int mi = 0, int se = 0]) {
  final maxYear = DateTime.now().year + 1;
  if (y < 1990 || y > maxYear) return false;
  if (mo < 1 || mo > 12) return false;
  if (d < 1 || d > 31) return false;
  if (h < 0 || h > 23 || mi < 0 || mi > 59 || se < 0 || se > 59) return false;
  return true;
}

/// 轻量图片头解析：EXIF + 实况检测。只读前 512KB。
Future<void> _readImageHeader(File file, MediaFile item, bool parseExif) async {
  final raf = await file.open(mode: FileMode.read);
  try {
    final buf = Uint8List(320 * 1024);
    final n = await raf.readInto(buf);
    if (n < 4) return;
    final head = Uint8List.sublistView(buf, 0, n);
    if (head[0] == 0xFF && head[1] == 0xD8) {
      if (parseExif) _parseApp1(head, item);
      // EXIF 里的尺寸缺失或不可信时，用 JPEG 自己的帧头（最权威）
      if (item.width < 16 || item.height < 16) _parseSofSize(head, item);
      _detectMotion(head, item);
    } else if (head.length > 24 &&
        head[1] == 0x50 &&
        head[2] == 0x4E &&
        head[3] == 0x47) {
      // PNG：IHDR 就在固定的 16 字节处，宽高各 4 字节大端
      int be32(int o) =>
          (head[o] << 24) |
          (head[o + 1] << 16) |
          (head[o + 2] << 8) |
          head[o + 3];
      final w = be32(16), h = be32(20);
      if (w > 0 && h > 0) {
        item.width = w;
        item.height = h;
      }
    } else if (head.length > 10 &&
        head[0] == 0x47 &&
        head[1] == 0x49 &&
        head[2] == 0x46) {
      // GIF：宽高是小端 2 字节
      final w = head[6] | (head[7] << 8), h = head[8] | (head[9] << 8);
      if (w > 0 && h > 0) {
        item.width = w;
        item.height = h;
      }
    } else if (head.length > 12 &&
        head[4] == 0x66 &&
        head[5] == 0x74 &&
        head[6] == 0x79 &&
        head[7] == 0x70) {
      // HEIC 文件：检测 Apple Live Photo 标记
      if (_findBytes(head, 'com.apple.live-photo'.codeUnits) != -1) {
        item.isMotion = true;
        item.motionPlatform = 'iOS';
        item.motionVendor = 'Apple';
        item.motionType = 'apple_live_heic';
      }
    }
  } finally {
    await raf.close();
  }
}

/// 从 JPEG 的 SOF0/1/2 段读真实宽高。
void _parseSofSize(Uint8List d, MediaFile item) {
  int p = 2;
  while (p + 9 < d.length) {
    if (d[p] != 0xFF) {
      p++;
      continue;
    }
    final m = d[p + 1];
    if (m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7)) {
      p += 2;
      continue;
    }
    if (m == 0xD9 || m == 0xDA) return;
    final len = (d[p + 2] << 8) | d[p + 3];
    if (len < 2) return;
    if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
      final h = (d[p + 5] << 8) | d[p + 6];
      final w = (d[p + 7] << 8) | d[p + 8];
      if (w > 0 && h > 0) {
        item.width = w;
        item.height = h;
      }
      return;
    }
    p += 2 + len;
  }
}

int _findBytes(Uint8List data, List<int> pattern, [int start = 0]) {
  if (pattern.isEmpty || start > data.length - pattern.length) return -1;
  outer:
  for (int i = start; i <= data.length - pattern.length; i++) {
    for (int j = 0; j < pattern.length; j++) {
      if (data[i + j] != pattern[j]) continue outer;
    }
    return i;
  }
  return -1;
}

/// 检测实况照片类型和厂商。
void _detectMotion(Uint8List head, MediaFile item) {
  final mpIdx = _findBytes(head, 'MotionPhoto'.codeUnits);
  final legacy = _findBytes(head, 'MicroVideoOffset'.codeUnits);
  final appleIdx = _findBytes(head, 'live-photo'.codeUnits);

  // iOS Live Photo（XMP 标记）
  if (appleIdx != -1) {
    item.isMotion = true;
    item.motionPlatform = 'iOS';
    item.motionVendor = 'Apple';
    item.motionType = 'apple_live';
    return;
  }
  if (mpIdx == -1 && legacy == -1) return;

  // 判断厂商
  String vendor = 'Unknown';
  if (_findBytes(head, 'GCamera:'.codeUnits) != -1)
    vendor = 'Google';
  else if (_findBytes(head, 'OpCamera:'.codeUnits) != -1)
    vendor = 'OPPO';
  else if (_findBytes(head, 'Samsung'.codeUnits) != -1)
    vendor = 'Samsung';
  else if (_findBytes(head, 'Xiaomi'.codeUnits) != -1)
    vendor = 'Xiaomi';

  // 提取所有 Item:Length，取最大值
  final meta = String.fromCharCodes(head);
  int? readLength(String value) {
    final length = int.tryParse(value);
    return length != null && length > 0 && length < item.size ? length : null;
  }

  var videoLen = 0;
  final offset = RegExp(r'''\bMicroVideoOffset\s*=\s*["'](\d+)["']''')
      .firstMatch(meta);
  if (offset != null) videoLen = readLength(offset.group(1)!) ?? 0;
  if (videoLen == 0 && mpIdx != -1) {
    final containers = RegExp(r'<(?:\w+:)?Item\b[^>]*>', multiLine: true);
    final motion = RegExp(r'''\bSemantic\s*=\s*["']MotionPhoto["']''');
    final length = RegExp(r'''\bLength\s*=\s*["'](\d+)["']''');
    for (final match in containers.allMatches(meta)) {
      final tag = match.group(0)!;
      final size = motion.hasMatch(tag)
          ? length.firstMatch(tag)?.group(1)
          : null;
      if (size != null) videoLen = readLength(size) ?? videoLen;
    }
  }
  if (videoLen == 0 && mpIdx != -1) {
    final xmpVendor =
        _findBytes(head, 'http://ns.google.com/photos/1.0/camera/'.codeUnits) >=
        0;
    final signaled = RegExp(r'''\bMotionPhoto\s*=\s*["']1["']''')
        .hasMatch(meta);
    if (!xmpVendor || !signaled) return;
  } else if (videoLen == 0) {
    return;
  }

  item.isMotion = true;
  item.motionPlatform = 'Android';
  item.motionVendor = vendor;
  item.motionType = 'google_container';
  item.motionVideoLength = videoLen;
  if (videoLen > 0) item.motionVideoOffset = item.size - videoLen;
}

void _parseApp1(Uint8List d, MediaFile item) {
  int p = 2;
  while (p + 4 < d.length) {
    if (d[p] != 0xFF) break;
    final marker = d[p + 1];
    if (marker == 0xD9 || marker == 0xDA) break;
    if (marker == 0xE1) {
      if (p + 10 < d.length &&
          d[p + 4] == 0x45 &&
          d[p + 5] == 0x78 &&
          d[p + 6] == 0x69 &&
          d[p + 7] == 0x66) {
        _parseTiff(d, p + 10, item);
        return;
      }
    }
    final len = (d[p + 2] << 8) | d[p + 3];
    if (len < 2) break;
    p += 2 + len;
  }
}

void _parseTiff(Uint8List d, int tiff, MediaFile item) {
  if (tiff + 8 > d.length) return;
  final le = d[tiff] == 0x49 && d[tiff + 1] == 0x49;
  int u16(int o) => le ? d[o] | (d[o + 1] << 8) : (d[o] << 8) | d[o + 1];
  int u32(int o) => le
      ? d[o] | (d[o + 1] << 8) | (d[o + 2] << 16) | (d[o + 3] << 24)
      : (d[o] << 24) | (d[o + 1] << 16) | (d[o + 2] << 8) | d[o + 3];
  if (u16(tiff + 2) != 42) return;
  final ifd0 = tiff + u32(tiff + 4);
  if (ifd0 + 2 > d.length) return;

  final n0 = u16(ifd0);
  int exifIfd = 0;
  int gpsIfd = 0;
  for (int i = 0; i < n0; i++) {
    final e = ifd0 + 2 + i * 12;
    if (e + 12 > d.length) break;
    final tag = u16(e);
    if (tag == 0x010F) item.make = _ascii(d, e, tiff, u32, le);
    if (tag == 0x0110) item.model = _ascii(d, e, tiff, u32, le);
    if (tag == 0x8769) exifIfd = tiff + u32(e + 8);
    if (tag == 0x8825) gpsIfd = tiff + u32(e + 8);
    // 尺寸要按类型读：有的机型（如 realme）把 LONG 写成 SHORT，
    // 直接按 4 字节读会得到 3072 → 201326592 这种鬼尺寸
    if (tag == 0x0100) item.width = _dimValue(d, e, le, u16, u32);
    if (tag == 0x0101) item.height = _dimValue(d, e, le, u16, u32);
  }
  if (exifIfd > 0 && exifIfd + 2 <= d.length) {
    final n1 = u16(exifIfd);
    for (int i = 0; i < n1; i++) {
      final e = exifIfd + 2 + i * 12;
      if (e + 12 > d.length) break;
      final tg = u16(e);
      if (tg == 0x829D) item.fNumber = _rational(d, e, tiff, u32, le);
      if (tg == 0x829A) item.exposureSec = _rational(d, e, tiff, u32, le);
      if (tg == 0x8827) {
        final v = u32(e + 8) & 0xFFFF;
        if (v > 0) item.iso = v; // 0 表示没写，别在界面上显示 ISO 0
      }
      if (tg == 0x920A) item.focalMm = _rational(d, e, tiff, u32, le);
      if (tg == 0xA434) item.lens = _ascii(d, e, tiff, u32, le);
      if (u16(e) == 0x9003) {
        final s = _ascii(d, e, tiff, u32, le);
        if (s != null && s.length >= 19) {
          try {
            final d = DateTime.parse(
              '${s.substring(0, 4)}-${s.substring(5, 7)}-${s.substring(8, 10)}T${s.substring(11, 19)}',
            );
            if (_plausibleDate(
              d.year,
              d.month,
              d.day,
              d.hour,
              d.minute,
              d.second,
            )) {
              item.dateTaken = d;
            }
          } catch (_) {}
        }
      }
    }
  }
  _parseGps(d, gpsIfd, tiff, item, u16, u32, le);
}

/// 按 EXIF 类型取宽/高，并挡掉明显不可能是尺寸的值。
int _dimValue(
  Uint8List d,
  int e,
  bool le,
  int Function(int) u16,
  int Function(int) u32,
) {
  final type = u16(e + 2);
  final v = type == 3 ? u16(e + 8) : (type == 4 ? u32(e + 8) : 0);
  if (v < 16 || v > 100000) return 0; // 交给 JPEG 头兜底
  return v;
}

/// 读 GPS IFD：纬度/经度是 3 个有理数（度/分/秒）。
void _parseGps(
  Uint8List d,
  int gpsIfd,
  int tiff,
  MediaFile item,
  int Function(int) u16,
  int Function(int) u32,
  bool le,
) {
  if (gpsIfd <= 0 || gpsIfd + 2 > d.length) return;
  final n = u16(gpsIfd);
  String? latRef, lonRef;
  double? lat, lon;
  for (int i = 0; i < n; i++) {
    final e = gpsIfd + 2 + i * 12;
    if (e + 12 > d.length) break;
    final tag = u16(e);
    if (tag == 1) latRef = _ascii(d, e, tiff, u32, le);
    if (tag == 3) lonRef = _ascii(d, e, tiff, u32, le);
    if (tag == 2) lat = _dms(d, e, tiff, u32, le);
    if (tag == 4) lon = _dms(d, e, tiff, u32, le);
  }
  if (lat == null || lon == null) return;
  if (latRef != null && latRef.toUpperCase().startsWith('S')) lat = -lat;
  if (lonRef != null && lonRef.toUpperCase().startsWith('W')) lon = -lon;
  if (lat.abs() < 0.0001 && lon.abs() < 0.0001) return; // 0,0 是没定位
  item.gpsLat = lat;
  item.gpsLon = lon;
}

/// 3 个有理数（度/分/秒）合成十进制角度。
double? _dms(Uint8List d, int e, int tiff, int Function(int) u32, bool le) {
  final count = u32(e + 4);
  if (count < 3) return null;
  final off = tiff + u32(e + 8);
  if (off + 24 > d.length) return null;
  double r(int i) {
    final o = off + i * 8;
    final num = u32(o), den = u32(o + 4);
    if (den == 0) return 0;
    return num / den;
  }

  return r(0) + r(1) / 60 + r(2) / 3600;
}

/// 单个有理数（光圈 / 快门 / 焦距）。
double? _rational(
  Uint8List d,
  int e,
  int tiff,
  int Function(int) u32,
  bool le,
) {
  final off = tiff + u32(e + 8);
  if (off + 8 > d.length) return null;
  final num = u32(off), den = u32(off + 4);
  if (den == 0 || num == 0) return null;
  return num / den;
}

String? _ascii(Uint8List d, int e, int tiff, int Function(int) u32, bool le) {
  final count = u32(e + 4);
  final off = count <= 4 ? e + 8 : tiff + u32(e + 8);
  if (off + count > d.length) return null;
  final bytes = Uint8List.sublistView(d, off, off + count);
  final sb = StringBuffer();
  for (final b in bytes) {
    if (b == 0) break;
    sb.writeCharCode(b);
  }
  final s = sb.toString().trim();
  return s.isEmpty ? null : s;
}
