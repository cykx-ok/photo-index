/// 实况照片实验室：JPEG 动态照片与 JPEG + MOV/MP4 文件对之间的无转码拆装。
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// 一次转换的结果，直接喂给界面表格。
class MotionConvertResult {
  final String input;
  final bool ok;
  final String message;

  /// 产出的静态图 / 视频（苹果方向是两个文件，安卓方向只有一个 jpg）
  final String? stillOut;
  final String? videoOut;
  final int inputBytes;
  final int outputBytes;

  const MotionConvertResult({
    required this.input,
    required this.ok,
    required this.message,
    this.stillOut,
    this.videoOut,
    this.inputBytes = 0,
    this.outputBytes = 0,
  });
}

/// 实况转换的方向。
enum MotionDirection { androidToApple, appleToAndroid }

typedef _Jpeg = ({int end, int insertAt, List<(int, int)> xmp});
typedef _Box = ({String type, int data, int end});

class MotionLab {
  static _Jpeg _readJpeg(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0xff || bytes[1] != 0xd8) {
      throw const FormatException('不是 JPEG 静态图');
    }
    final xmp = <(int, int)>[];
    var cursor = 2;
    var insertAt = 2;
    var inScan = false;
    var hasFrame = false;
    var hasScan = false;
    var hasScanData = false;
    while (cursor < bytes.length) {
      if (inScan && bytes[cursor] != 0xff) {
        hasScanData = true;
        cursor++;
        continue;
      }
      final start = cursor;
      if (bytes[cursor] != 0xff) break;
      while (cursor < bytes.length && bytes[cursor] == 0xff) {
        cursor++;
      }
      if (cursor == bytes.length) break;
      final marker = bytes[cursor++];
      if (inScan && (marker == 0x00 || marker >= 0xd0 && marker <= 0xd7)) {
        hasScanData |= marker == 0x00;
        continue;
      }
      if (inScan && !hasScanData) break;
      inScan = false;
      if (marker == 0xd9 && hasScan) {
        return (end: cursor, insertAt: insertAt, xmp: xmp);
      }
      if (marker < 0xc0 || marker >= 0xd0 && marker <= 0xd9) break;
      if (cursor + 2 > bytes.length) break;
      final length = bytes[cursor] << 8 | bytes[cursor + 1];
      final end = cursor + length;
      if (length < 2 || end > bytes.length) break;
      if (marker >= 0xe0 && marker <= 0xef && start == insertAt) {
        insertAt = end;
      }
      if (marker == 0xe1 &&
          _matches(bytes, cursor + 2, _xmpPreamble, end)) {
        xmp.add((start, end));
      }
      if (marker >= 0xc0 && marker <= 0xcf &&
          marker != 0xc4 && marker != 0xc8 && marker != 0xcc) {
        if (length < 8 || bytes[cursor + 7] == 0 ||
            length != 8 + 3 * bytes[cursor + 7]) {
          break;
        }
        hasFrame = true;
      }
      if (marker == 0xda) {
        if (!hasFrame || length < 6 || bytes[cursor + 2] == 0 ||
            length != 6 + 2 * bytes[cursor + 2]) {
          break;
        }
        hasScan = true;
        hasScanData = false;
        inScan = true;
      }
      cursor = end;
    }
    throw const FormatException('JPEG 结构不完整或损坏');
  }

  static bool _matches(Uint8List bytes, int start, List<int> pattern, int end) {
    if (start + pattern.length > end) return false;
    for (var offset = 0; offset < pattern.length; offset++) {
      if (bytes[start + offset] != pattern[offset]) return false;
    }
    return true;
  }

  static String _xmpText(Uint8List jpeg, (int, int) span) {
    var payload = span.$1 + 1;
    while (jpeg[payload] == 0xff) {
      payload++;
    }
    return utf8.decode(
      Uint8List.sublistView(jpeg, payload + 3 + _xmpPreamble.length, span.$2),
      allowMalformed: true,
    );
  }

  static Iterable<_Box> _boxes(ByteData data, int start, int end) sync* {
    while (start < end) {
      final remaining = end - start;
      if (remaining < 8) throw const FormatException('视频 box 头被截断');
      final type = String.fromCharCodes([
        for (var offset = 4; offset < 8; offset++) data.getUint8(start + offset),
      ]);
      var size = data.getUint32(start);
      var header = 8;
      if (size == 1) {
        if (remaining < 16) throw const FormatException('视频扩展 box 头被截断');
        size = data.getUint64(start + 8);
        header = 16;
      } else if (size == 0) {
        size = remaining;
      }
      if (type == 'uuid') header += 16;
      if (size < header || size > remaining) {
        throw const FormatException('视频 box 长度无效');
      }
      yield (type: type, data: start + header, end: start + size);
      start += size;
    }
  }

  static bool _hasVideoTrack(ByteData data, _Box movie) {
    var hasVideo = false;
    for (final track in _boxes(data, movie.data, movie.end)) {
      if (track.type != 'trak') continue;
      for (final media in _boxes(data, track.data, track.end)) {
        if (media.type != 'mdia') continue;
        for (final box in _boxes(data, media.data, media.end)) {
          if (box.type == 'hdlr' && box.end - box.data >= 24 &&
              data.getUint32(box.data + 8) == 0x76696465) {
            hasVideo = true;
          }
        }
      }
    }
    return hasVideo;
  }

  static String _videoMime(Uint8List bytes, int start, int end) {
    final data = ByteData.sublistView(bytes);
    var first = true;
    var hasType = false;
    var hasMovie = false;
    var hasData = false;
    var quicktime = true;
    for (final box in _boxes(data, start, end)) {
      if (first && !const {'ftyp', 'moov', 'mdat', 'wide', 'free', 'skip'}.contains(box.type)) {
        throw const FormatException('不是 MP4 或 MOV 视频');
      }
      first = false;
      final length = box.end - box.data;
      switch (box.type) {
        case 'ftyp':
          if (hasType || length < 8 || length % 4 != 0) {
            throw const FormatException('视频 ftyp 无效或重复');
          }
          hasType = true;
          quicktime = data.getUint32(box.data) == 0x71742020;
        case 'moov':
          if (hasMovie || !_hasVideoTrack(data, box)) {
            throw const FormatException('视频没有有效的视频轨道，或存在多个 moov');
          }
          hasMovie = true;
        case 'mdat':
          hasData |= length > 0;
      }
    }
    if (!hasMovie || !hasData) {
      throw const FormatException('视频缺少轨道或媒体数据');
    }
    return quicktime ? 'video/quicktime' : 'video/mp4';
  }

  static (int, int)? _appendedVideo(Uint8List bytes, _Jpeg jpeg) {
    final start = jpeg.end;
    if (start == bytes.length) return null;

    final candidates = <int>{start};
    var firstData = start;
    while (firstData < bytes.length && bytes[firstData] == 0) {
      firstData++;
    }
    for (var offset = max(start, firstData - 3); offset <= firstData; offset++) {
      candidates.add(offset);
    }
    for (final packet in jpeg.xmp) {
      final text = _xmpText(bytes, packet);
      if (!_motionXmp(text)) continue;
      for (final match in _motionLength.allMatches(text)) {
        final length = int.tryParse(match[1]!);
        if (length != null && length > 0 && length <= bytes.length - start) {
          candidates.add(bytes.length - length);
        }
      }
    }
    for (final candidate in candidates) {
      try {
        _videoMime(bytes, candidate, bytes.length);
        return (candidate, bytes.length - candidate);
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  /// 找出追加在完整 JPEG 后的 MOV/MP4：返回 (起点, 长度)。
  static (int, int)? findAppendedVideo(Uint8List bytes) {
    try {
      return _appendedVideo(bytes, _readJpeg(bytes));
    } on FormatException {
      return null;
    }
  }

  /// 生成 32 位十六进制标识符（苹果用 ContentIdentifier 配对，格式上是大写 hex 的 UUID）。
  static String newIdentifier([Random? rng]) {
    final r = rng ?? Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final sb = StringBuffer();
    for (final x in b) {
      sb.write(x.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString().toUpperCase();
  }

  static final _xmpPreamble = ascii.encode('http://ns.adobe.com/xap/1.0/\x00');
  static final _motionLength = RegExp(
    r'''\b(?:MicroVideoOffset|Length)\s*=\s*["'](\d+)["']''',
  );
  static final _motionTag = RegExp(r'\b(?:MicroVideo\w*|MotionPhoto\w*|ContentIdentifier)\b');
  static bool _motionXmp(String text) => _motionTag.hasMatch(text) &&
      (text.contains('http://ns.google.com/photos/1.0/camera/') ||
          text.contains('http://ns.google.com/photos/1.0/container/') ||
          text.contains('http://ns.apple.com/faceinfo/1.0/'));

  /// 插入 UTF-8 XMP APP1，保留原图像数据与原有段。
  static Uint8List insertXmp(Uint8List jpeg, String xmpBody) {
    final parsed = _readJpeg(jpeg);
    return _patchXmp(jpeg, parsed, xmpBody, jpeg.length, replaceMotion: false);
  }

  static Uint8List _patchXmp(
    Uint8List jpeg, _Jpeg parsed, String body, int end, {bool replaceMotion = true}
  ) {
    final payload = utf8.encode(body);
    final segLen = payload.length + _xmpPreamble.length + 2;
    if (segLen > 0xFFFF) {
      throw const FormatException('XMP 太长，放不进一个 APP1 段');
    }
    final out = BytesBuilder(copy: false);
    var cursor = 0;
    for (final packet in parsed.xmp) {
      if (packet.$1 >= parsed.insertAt) break;
      if (!replaceMotion || !_motionXmp(_xmpText(jpeg, packet))) continue;
      out.add(Uint8List.sublistView(jpeg, cursor, packet.$1));
      cursor = packet.$2;
    }
    out
      ..add(Uint8List.sublistView(jpeg, cursor, parsed.insertAt))
      ..add([0xff, 0xe1, segLen >> 8, segLen & 0xff, ..._xmpPreamble])
      ..add(payload);
    cursor = parsed.insertAt;
    for (final packet in parsed.xmp) {
      if (packet.$1 < parsed.insertAt || !replaceMotion ||
          !_motionXmp(_xmpText(jpeg, packet))) {
        continue;
      }
      out.add(Uint8List.sublistView(jpeg, cursor, packet.$1));
      cursor = packet.$2;
    }
    out.add(Uint8List.sublistView(jpeg, cursor, end));
    return out.takeBytes();
  }

  /// 写入实验室标识符；不等同于苹果相册的原生配对元数据。
  static String appleXmp(String identifier, {int? stillW, int? stillH}) {
    return '<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>'
        '<x:xmpmeta xmlns:x="adobe:ns:meta/">'
        '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
        '<rdf:Description rdf:about=""'
        ' xmlns:apple-fi="http://ns.apple.com/faceinfo/1.0/"'
        ' xmlns:GCamera="http://ns.google.com/photos/1.0/camera/">'
        '<apple-fi:ContentIdentifier>${const HtmlEscape(HtmlEscapeMode.element).convert(identifier)}</apple-fi:ContentIdentifier>'
        '</rdf:Description></rdf:RDF></x:xmpmeta>'
        '<?xpacket end="w"?>';
  }

  /// 安卓方向要写进去的 XMP：同时给新旧两套写法，尽量让各家相册都认。
  ///
  /// `MicroVideoOffset` 按 Google 的约定是**从文件末尾往回数**的偏移；
  /// 新的 Container 写法则是 `Item:Length` + `Item:Semantic="MotionPhoto"`。
  static String androidXmp({
    required int microVideoOffset,
    required int videoLength,
    required int presentationUs,
  }) {
    return _androidXmp(microVideoOffset, videoLength, presentationUs, 'video/mp4');
  }

  static String _androidXmp(
    int microVideoOffset, int videoLength, int presentationUs, String videoMime,
  ) {
    return '<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>'
        '<x:xmpmeta xmlns:x="adobe:ns:meta/">'
        '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
        '<rdf:Description rdf:about=""'
        ' xmlns:GCamera="http://ns.google.com/photos/1.0/camera/"'
        ' xmlns:Container="http://ns.google.com/photos/1.0/container/"'
        ' xmlns:Item="http://ns.google.com/photos/1.0/container/item/"'
        ' GCamera:MicroVideo="1"'
        ' GCamera:MicroVideoVersion="1"'
        ' GCamera:MicroVideoOffset="$microVideoOffset"'
        ' GCamera:MicroVideoPresentationTimestampUs="$presentationUs"'
        ' GCamera:MotionPhoto="1"'
        ' GCamera:MotionPhotoVersion="1"'
        ' GCamera:MotionPhotoPresentationTimestampUs="$presentationUs">'
        '<Container:Directory><rdf:Seq>'
        '<rdf:li rdf:parseType="Resource">'
        '<Container:Item Item:Mime="image/jpeg" Item:Semantic="Primary" Item:Padding="0"/>'
        '</rdf:li><rdf:li rdf:parseType="Resource">'
        '<Container:Item Item:Mime="$videoMime" Item:Semantic="MotionPhoto"'
        ' Item:Length="$videoLength"/>'
        '</rdf:li></rdf:Seq></Container:Directory>'
        '</rdf:Description></rdf:RDF></x:xmpmeta>'
        '<?xpacket end="w"?>';
  }

  /// 拆出 JPEG 和独立视频；视频逐字节保留，不保证可作为原生 Live Photo 导入。
  static Future<MotionConvertResult> androidToApple(String path, String outDir) async {
    var inputBytes = 0;
    try {
      final bytes = await File(path).readAsBytes();
      inputBytes = bytes.length;
      final jpeg = _readJpeg(bytes);
      final span = _appendedVideo(bytes, jpeg);
      if (span == null) {
        throw const FormatException('没找到完整的追加视频，可能不是动态照片或文件已损坏');
      }
      final identifier = newIdentifier();
      final patched = _patchXmp(bytes, jpeg, appleXmp(identifier), jpeg.end);
      final video = Uint8List.sublistView(bytes, span.$1, span.$1 + span.$2);
      final (stillOut, videoOut) = await _publish(outDir, _stem(path), patched, video: video);
      return MotionConvertResult(
        input: path,
        ok: true,
        message: '已无损拆出静态图和视频（同名保存，未写入原生 Live Photo 配对元数据）',
        stillOut: stillOut,
        videoOut: videoOut,
        inputBytes: inputBytes,
        outputBytes: patched.length + video.length,
      );
    } on FormatException catch (error) {
      return _failure(path, error.message, inputBytes);
    } on FileSystemException catch (error) {
      return _failure(path, _ioMessage(error), inputBytes);
    }
  }

  /// 无转码合成 JPEG 动态照片；HEIC 须先转成 JPEG。
  static Future<MotionConvertResult> appleToAndroid(
    String stillPath,
    String videoPath,
    String outDir, {
    int presentationUs = 0,
  }) async {
    var inputBytes = 0;
    try {
      if (presentationUs < -1) {
        throw const FormatException('静态图时间戳必须为 -1 或非负微秒');
      }
      final still = await File(stillPath).readAsBytes();
      inputBytes = still.length;
      final jpeg = _readJpeg(still);
      if (jpeg.end != still.length && _appendedVideo(still, jpeg) == null) {
        throw const FormatException('JPEG 尾部有未识别或损坏的数据，未合成');
      }
      final video = await File(videoPath).readAsBytes();
      inputBytes += video.length;
      final mime = _videoMime(video, 0, video.length);
      final patched = _patchXmp(
        still,
        jpeg,
        _androidXmp(video.length, video.length, presentationUs, mime),
        jpeg.end,
      );
      final (stillOut, _) = await _publish(outDir, _stem(stillPath), patched, appended: video);
      return MotionConvertResult(
        input: stillPath,
        ok: true,
        message: '已合成动态照片（视频 ${_kb(video.length)}，偏移 ${video.length}）',
        stillOut: stillOut,
        inputBytes: inputBytes,
        outputBytes: patched.length + video.length,
      );
    } on FormatException catch (error) {
      return _failure(stillPath, error.message, inputBytes);
    } on FileSystemException catch (error) {
      return _failure(stillPath, _ioMessage(error), inputBytes);
    }
  }

  static MotionConvertResult _failure(String path, String reason, int inputBytes) =>
      MotionConvertResult(input: path, ok: false, message: reason, inputBytes: inputBytes);

  static String _ioMessage(FileSystemException error) => switch (error.osError?.errorCode) {
    2 => '找不到输入文件或输出目录',
    1 || 13 || 30 => '无法访问文件或写入目录，请检查权限',
    28 => '输出磁盘空间不足',
    _ => '无法读取或保存文件：${error.osError?.message ?? error.message}',
  };

  static Future<void> _stage(File file, Uint8List bytes, Uint8List? appended) async {
    final output = await file.open(mode: FileMode.write);
    try {
      await output.writeFrom(bytes);
      if (appended != null) await output.writeFrom(appended);
      await output.flush();
    } finally {
      await output.close();
    }
  }

  static Future<(String, String?)> _publish(
    String outDir, String stem, Uint8List still, {Uint8List? appended, Uint8List? video}
  ) async {
    final directory = Directory(outDir).absolute;
    await directory.create(recursive: true);
    final temporary = await directory.createTemp('.motion-');
    try {
      final stagedStill = File('${temporary.path}/still');
      final stagedVideo = File('${temporary.path}/video');
      await _stage(stagedStill, still, appended);
      if (video != null) await _stage(stagedVideo, video, null);
      for (var suffix = 1; ; suffix++) {
        final base = '${directory.path}/$stem${suffix == 1 ? '' : ' ($suffix)'}';
        final stillPath = '$base.jpg';
        final videoPath = '$base.mov';
        if (await _occupied(stillPath) || await _occupied(videoPath)) continue;
        var publishedVideo = false;
        var complete = false;
        try {
          if (video != null) {
            if (!_publishFile(stagedVideo.path, videoPath)) continue;
            publishedVideo = true;
          }
          complete = _publishFile(stagedStill.path, stillPath);
          if (complete) return (stillPath, video != null ? videoPath : null);
        } finally {
          if (publishedVideo && !complete) {
            await File(videoPath).rename(stagedVideo.path);
          }
        }
      }
    } finally {
      try {
        await temporary.delete(recursive: true);
      } on FileSystemException {
        // A failed cleanup must not invalidate a completed export.
      }
    }
  }

  static Future<bool> _occupied(String path) async =>
      await FileSystemEntity.type(path, followLinks: false) != FileSystemEntityType.notFound;

  static final _libc = DynamicLibrary.process();
  static final _malloc = _libc.lookupFunction<Pointer<Uint8> Function(IntPtr), Pointer<Uint8> Function(int)>('malloc');
  static final _free = _libc.lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('free');
  static final _renameExclusive = _libc.lookupFunction<
      Int Function(Pointer<Uint8>, Pointer<Uint8>, UnsignedInt),
      int Function(Pointer<Uint8>, Pointer<Uint8>, int)>('renamex_np');
  static final _errno = _libc.lookupFunction<Pointer<Int> Function(), Pointer<Int> Function()>('__error');

  static bool _publishFile(String source, String destination) {
    if (!Platform.isMacOS) {
      throw FileSystemException('原子实况导出仅支持 macOS', destination);
    }
    final from = utf8.encode('$source\x00');
    final to = utf8.encode('$destination\x00');
    final buffer = _malloc(from.length + to.length);
    if (buffer == nullptr) throw FileSystemException('无法分配导出路径', destination);
    try {
      buffer.asTypedList(from.length + to.length)
        ..setRange(0, from.length, from)
        ..setRange(from.length, from.length + to.length, to);
      if (_renameExclusive(buffer, buffer + from.length, 0x4) == 0) return true;
      final errno = _errno().value;
      if (errno == 17) return false;
      throw FileSystemException('无法安全移动导出文件', destination, OSError('原子写入失败', errno));
    } finally {
      _free(buffer);
    }
  }

  /// 检查 JPEG 的 XMP 和追加视频；不从像素或视频里猜测标签。
  static Map<String, Object?> inspect(String path) {
    final bytes = File(path).readAsBytesSync();
    (int, int)? span;
    var motionPhoto = false;
    var microVideo = false;
    var appleId = false;
    try {
      final jpeg = _readJpeg(bytes);
      span = _appendedVideo(bytes, jpeg);
      for (final packet in jpeg.xmp) {
        final text = _xmpText(bytes, packet);
        if (!_motionXmp(text)) continue;
        motionPhoto |= text.contains('MotionPhoto');
        microVideo |= text.contains('MicroVideo');
        appleId |= text.contains('ContentIdentifier');
      }
    } on FormatException {
      return {
        'bytes': bytes.length,
        'videoStart': null,
        'videoLength': null,
        'motionPhotoTag': false,
        'microVideoTag': false,
        'contentIdentifier': false,
      };
    }
    return {
      'bytes': bytes.length,
      'videoStart': span?.$1,
      'videoLength': span?.$2,
      'motionPhotoTag': motionPhoto,
      'microVideoTag': microVideo,
      'contentIdentifier': appleId,
    };
  }

  static String _stem(String path) {
    final name = File(path).uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  static String _kb(int bytes) => bytes >= 1048576
      ? '${(bytes / 1048576).toStringAsFixed(1)} MB'
      : '${(bytes / 1024).round()} KB';
}
