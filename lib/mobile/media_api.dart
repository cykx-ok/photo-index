import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/services.dart';

/// 一条媒体（照片 / 视频），来自系统 MediaStore。
/// 文件落在哪：安卓进「下载」，iOS 进 App 沙盒的「文件 App › 相册小帮手」
/// （iOS 侧已开 UIFileSharingEnabled，用户在「文件」里能直接看到这几层）
String outPlace([String? sub]) {
  if (Platform.isIOS) {
    return sub == null ? '文件 App › 菜鱼照片小助手' : '文件 App › 菜鱼照片小助手 › $sub';
  }
  return sub == null ? '下载 / 相册小帮手' : '下载 / 相册小帮手 / $sub';
}

class MediaItem {
  final int id;
  final String uri;
  final String name;
  final String mime;
  final int dateMs;
  final int size;
  final int width;
  final int height;
  final String bucket;
  final bool isVideo;
  final int durationMs;
  final bool isMotion;

  const MediaItem({
    required this.id,
    required this.uri,
    required this.name,
    required this.mime,
    required this.dateMs,
    required this.size,
    required this.width,
    required this.height,
    required this.bucket,
    required this.isVideo,
    required this.durationMs,
    required this.isMotion,
  });

  DateTime get date => DateTime.fromMillisecondsSinceEpoch(dateMs);

  String get key => '${isVideo ? 'v' : 'i'}$id';

  factory MediaItem.fromMap(Map<dynamic, dynamic> m) {
    return MediaItem(
      id: (m['id'] as num).toInt(),
      uri: m['uri'] as String? ?? '',
      name: m['name'] as String? ?? '',
      mime: m['mime'] as String? ?? '',
      dateMs: (m['date'] as num?)?.toInt() ?? 0,
      size: (m['size'] as num?)?.toInt() ?? 0,
      width: (m['w'] as num?)?.toInt() ?? 0,
      height: (m['h'] as num?)?.toInt() ?? 0,
      bucket: m['bucket'] as String? ?? '',
      isVideo: m['video'] as bool? ?? false,
      durationMs: (m['duration'] as num?)?.toInt() ?? 0,
      isMotion: m['motion'] as bool? ?? false,
    );
  }
}

class PermState {
  final bool granted;
  final bool partial;
  final int sdk;
  const PermState({this.granted = false, this.partial = false, this.sdk = 0});

  bool get usable => granted || partial;
  bool get none => false;

  factory PermState.fromMap(Map<dynamic, dynamic> m) => PermState(
        granted: m['granted'] as bool? ?? false,
        partial: m['partial'] as bool? ?? false,
        sdk: (m['sdk'] as num?)?.toInt() ?? 0,
      );
}

class _Sem {
  int _n;
  final Queue<Completer<void>> _q = Queue();
  _Sem(this._n);

  Future<void> acquire() {
    if (_n > 0) {
      _n--;
      return Future.value();
    }
    final c = Completer<void>();
    _q.add(c);
    return c.future;
  }

  void release() {
    if (_q.isNotEmpty) {
      _q.removeFirst().complete();
    } else {
      _n++;
    }
  }
}

class MediaApi {
  static const _ch = MethodChannel('photoindex/media');

  final _sem = _Sem(5);
  final Map<String, Uint8List> _cache = {};
  final List<String> _order = [];
  final Map<String, Future<Uint8List?>> _inflight = {};
  static const _cacheMax = 900;

  Future<PermState> permissions() async {
    final m = await _ch.invokeMethod<Map>('permissions');
    return m == null ? const PermState() : PermState.fromMap(m);
  }

  Future<PermState> request({bool force = false}) async {
    final m = await _ch.invokeMethod<Map>('requestPermission', {'force': force});
    return m == null ? const PermState() : PermState.fromMap(m);
  }

  Future<List<MediaItem>> query() async {
    final list = await _ch.invokeListMethod<Map>('query') ?? [];
    final out = <MediaItem>[];
    for (final m in list) {
      out.add(MediaItem.fromMap(m));
    }
    return out;
  }

  Future<bool> open(MediaItem item) async {
    try {
      return await _ch.invokeMethod<bool>('open', {
            'uri': item.uri,
            'mime': item.mime,
          }) ??
          false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> share(List<MediaItem> items) async {
    if (items.isEmpty) return false;
    return _shareUris(items.map((e) => e.uri).toList(),
        items.length == 1 ? items.first.mime : '*/*');
  }

  Future<bool> shareBackup(String uri) => _shareUris([uri], 'application/zip');

  Future<bool> _shareUris(List<String> uris, String mime) async {
    try {
      return await _ch.invokeMethod<bool>('share', {
            'uris': uris,
            'mime': mime,
          }) ??
          false;
    } on PlatformException {
      return false;
    }
  }

  Future<Map<String, dynamic>?> ocr(MediaItem item) async {
    try {
      final m = await _ch.invokeMethod<Map>('ocr', {
        'id': item.id,
        'uri': item.uri,
        'video': item.isVideo,
      });
      return m?.cast<String, dynamic>();
    } on PlatformException catch (e) {
      throw MediaFailure('${e.code}: ${e.message ?? ''}');
    }
  }

  Future<Uint8List?> readBytes(MediaItem item) async {
    try {
      return await _ch.invokeMethod<Uint8List>('readBytes', {'uri': item.uri});
    } on PlatformException {
      return null;
    }
  }

  Future<void> faceFlush() async {
    try {
      await _ch.invokeMethod('faceFlush');
    } catch (_) {}
  }

  Future<String> kvGet(String key) async {
    try {
      return await _ch.invokeMethod<String>('kvGet', {'key': key}) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> kvSet(String key, String value) async {
    try {
      await _ch.invokeMethod('kvSet', {'key': key, 'value': value});
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> faceStatus() async {
    try {
      final m = await _ch.invokeMethod<Map>('faceStatus');
      return m?.cast<String, dynamic>();
    } on PlatformException catch (e) {
      throw MediaFailure('${e.code}: ${e.message ?? ''}');
    }
  }

  Future<Map<String, dynamic>?> faces(MediaItem item) async {
    try {
      final m = await _ch.invokeMethod<Map>('faces', {
        'id': item.id,
        'uri': item.uri,
        'video': item.isVideo,
      });
      return m?.cast<String, dynamic>();
    } on PlatformException catch (e) {
      throw MediaFailure('${e.code}: ${e.message ?? ''}');
    }
  }

  /// 系统里存的实况视频（iOS 的实况由「照片 + pairedVideo」两份资源组成，
  /// 字节里抠不出来，得单独问系统要；安卓动态照片返回 null，走字节拆包）
  Future<String?> motionVideo(MediaItem item) async {
    try {
      return await _ch.invokeMethod<String>('motionVideo', {'id': item.id});
    } catch (_) {
      return null;
    }
  }

  /// 用系统里的应用打开一个 content:// 或文件路径（实况视频用）
  Future<bool> openPath(String path, {String mime = '*/*'}) async {
    try {
      return await _ch.invokeMethod<bool>('openPath', {'path': path, 'mime': mime}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 本应用的本地缓存体积（人脸特征 / 缩略图 / 设置 / 模型）。
  Future<Map<String, int>> cacheInfo() async {
    try {
      final m = await _ch.invokeMethod<Map>('cacheInfo');
      return {
        for (final e in (m ?? {}).entries)
          e.key.toString(): (e.value as num?)?.toInt() ?? 0,
      };
    } catch (_) {
      return const {};
    }
  }

  /// 通知栏进度条（安卓：前台服务常驻，切走也不怕被杀）
  /// [finish] = true 时收掉常驻那条，并补一条「完成」提示
  Future<void> jobNotify(String title, String text,
      {int done = 0, int total = 0, bool stop = false, bool finish = false}) async {
    try {
      await _ch.invokeMethod('jobNotify', {
        'title': title,
        'text': text,
        'done': done,
        'total': total,
        'stop': stop,
        'finish': finish,
      });
    } catch (_) {}
  }

  /// 首次进入时申请通知权限（安卓 13+ 是运行时权限）
  Future<void> requestNotify() async {
    try {
      await _ch.invokeMethod('requestNotify');
    } catch (_) {}
  }

  /// iOS：当前通知授权状态（已允许 / 已关闭 / 还没问过）
  Future<String> notifyStatus() async {
    try {
      final r = await _ch.invokeMethod<String>('notifyStatus');
      return r ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 跳到本应用的系统设置页
  Future<void> openSettings() async {
    try {
      await _ch.invokeMethod('openSettings');
    } catch (_) {}
  }

  /// 按类别清缓存：face 人脸特征 / thumbs 缩略图 / kv 设置项 / export 导出副本 / all 全清
  Future<void> clearCacheKind(String kind) async {
    try {
      await _ch.invokeMethod('clearCacheKind', {'kind': kind});
    } catch (_) {}
  }

  Future<void> clearCacheFiles() async {
    try {
      await _ch.invokeMethod('clearCacheFiles');
    } catch (_) {}
  }

  /// 读取一条媒体的 EXIF：机型与经纬度（没有就返回 null 字段）。
  Future<Map<String, dynamic>?> exif(MediaItem item) async {
    try {
      final m = await _ch.invokeMethod<Map>('exif', {'uri': item.uri});
      return m?.cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> compress(
    MediaItem item, {
    int maxDim = 2048,
    int quality = 80,
    String? name,
  }) async {
    try {
      final m = await _ch.invokeMethod<Map>('compress', {
        'uri': item.uri,
        'maxDim': maxDim,
        'quality': quality,
        'name': name ?? item.name,
      });
      return m?.cast<String, dynamic>();
    } on PlatformException catch (e) {
      throw MediaFailure('${e.code}: ${e.message ?? ''}');
    }
  }

  static const _backupEvents = MethodChannel('photoindex/backup');
  static bool _backupRunning = false;

  Future<Map<String, dynamic>?> backupZip(
    List<MediaItem> items,
    String zipName, {
    void Function(int done, int bytes)? onProgress,
  }) async {
    if (_backupRunning) throw const BackupFailure('backup_busy');
    _backupRunning = true;
    try {
      if (onProgress != null) {
        _backupEvents.setMethodCallHandler((call) async {
          if (call.method != 'progress') return;
          final data = call.arguments as Map;
          onProgress(data['done'] as int, data['bytes'] as int);
        });
      }
      final m = await _ch.invokeMethod<Map>('backupZip', {
        'uris': items.map((e) => e.uri).toList(),
        'names': items.map((e) => e.name).toList(),
        'sizes': items.map((e) => e.size).toList(),
        'zipName': zipName,
      });
      return m?.cast<String, dynamic>();
    } on PlatformException catch (e) {
      throw BackupFailure(e.code, entry: e.details is String ? e.details as String : null);
    } finally {
      if (onProgress != null) _backupEvents.setMethodCallHandler(null);
      _backupRunning = false;
    }
  }

  Future<bool> pauseBackup(bool paused) async {
    try {
      return await _ch.invokeMethod<bool>('pauseBackup', {'paused': paused}) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<bool> cancelBackup() async {
    try {
      return await _ch.invokeMethod<bool>('cancelBackup') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<Uint8List?> tail(MediaItem item, {int n = 65536}) async {
    try {
      return await _ch.invokeMethod<Uint8List>('tailBytes', {
        'uri': item.uri,
        'n': n,
      });
    } on PlatformException {
      return null;
    }
  }

  Future<String?> saveBytes(
    String name,
    String mime,
    Uint8List bytes, {
    String folder = '相册小帮手',
  }) async {
    try {
      return await _ch.invokeMethod<String>('saveBytes', {
        'name': name,
        'mime': mime,
        'bytes': bytes,
        'folder': folder,
      });
    } on PlatformException {
      return null;
    }
  }

  Uint8List? cached(MediaItem item, int px) => _cache['${item.key}@$px'];

  Future<Uint8List?> thumb(MediaItem item, int px) {
    final k = '${item.key}@$px';
    final hit = _cache[k];
    if (hit != null) {
      _touch(k);
      return Future.value(hit);
    }
    final flying = _inflight[k];
    if (flying != null) return flying;
    final f = _load(item, px, k);
    _inflight[k] = f;
    f.whenComplete(() => _inflight.remove(k));
    return f;
  }

  Future<Uint8List?> _load(MediaItem item, int px, String k) async {
    await _sem.acquire();
    try {
      final bytes = await _ch.invokeMethod<Uint8List>('thumb', {
        'id': item.id,
        'uri': item.uri,
        'video': item.isVideo,
        'px': px,
      });
      if (bytes != null && bytes.isNotEmpty) {
        _cache[k] = bytes;
        _order.add(k);
        while (_order.length > _cacheMax) {
          final old = _order.removeAt(0);
          _cache.remove(old);
        }
      }
      return bytes;
    } catch (_) {
      return null;
    } finally {
      _sem.release();
    }
  }

  void _touch(String k) {
    _order.remove(k);
    _order.add(k);
  }

  void clearCache() {
    _cache.clear();
    _order.clear();
  }
}

String durationText(int ms) {
  if (ms <= 0) return '';
  final total = (ms / 1000).round();
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
  return '$m:${s.toString().padLeft(2, '0')}';
}

String sizeText(int bytes) {
  if (bytes <= 0) return '未知';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

class MediaFailure implements Exception {
  final String message;
  MediaFailure(this.message);
  @override
  String toString() => message;
}

class BackupFailure implements Exception {
  final String code;
  final String? entry;

  const BackupFailure(this.code, {this.entry});
}
