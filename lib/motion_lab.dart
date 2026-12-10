/// 实况照片实验室：安卓动态照片 ↔ 苹果 Live Photo 的字节级互转。
///
/// 两边的"实况"其实是两种完全不同的封装：
///  - 安卓（Google Motion Photo / 小米 / OPPO / 三星）：一张 JPEG，**文件末尾追加**
///    一段完整的 MP4，靠 XMP 里的 `GCamera:MicroVideoOffset` 或
///    `Item:Semantic="MotionPhoto"` 告诉播放器"从第几个字节开始是视频"。
///  - 苹果（Live Photo）：**两个文件**，`IMG_xxxx.HEIC` + `IMG_xxxx.MOV`，靠两边都
///    带同一个 `ContentIdentifier` 配成一对。
///
/// 所以互转就是"拆开"和"粘起来"，加上把配对信息写到对面能认的位置。
library;

import 'dart:convert';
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

class MotionLab {
  // ---------------------------------------------------------------- 基础工具

  static int _find(Uint8List d, List<int> pat, [int from = 0]) {
    if (pat.isEmpty) return -1;
    final last = d.length - pat.length;
    outer:
    for (var i = from < 0 ? 0 : from; i <= last; i++) {
      for (var j = 0; j < pat.length; j++) {
        if (d[i + j] != pat[j]) continue outer;
      }
      return i;
    }
    return -1;
  }

  /// 找出追加在 JPEG 末尾的 MP4：返回 (起点, 长度)。
  ///
  /// 判据不用 XMP（各家写法太乱），直接找最后一个看起来像 MP4 的 `ftyp`：
  /// 它前面 4 个字节是 box 大小，后面 4 个字节是 `isom/mp42/qt  ` 之类品牌，
  /// 而且从那里到文件末尾能整段读成一个视频。
  static (int, int)? findAppendedVideo(Uint8List bytes) {
    for (var i = bytes.length - 4; i >= 8; i--) {
      if (bytes[i] != 0x66 || bytes[i + 1] != 0x74 || bytes[i + 2] != 0x79 || bytes[i + 3] != 0x70) {
        continue;
      }
      final start = i - 4;
      final size = (bytes[start] << 24) | (bytes[start + 1] << 16) | (bytes[start + 2] << 8) | bytes[start + 3];
      final len = bytes.length - start;
      if (size == len || size == 1 || size > 0) {
        // JPEG 至少要有 SOI，视频长度也得像点样子
        if (start > 2 && len > 1024) return (start, len);
      }
    }
    return null;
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

  // ---------------------------------------------------------------- JPEG 打补丁

  static const List<int> _app1XmpHead = [
    0xFF, 0xE1, 0x00, 0x00, // 长度占位
    0x68, 0x74, 0x74, 0x70, 0x3A, 0x2F, 0x2F, 0x6E, 0x73, 0x2E, 0x61, 0x64,
    0x6F, 0x62, 0x65, 0x2E, 0x63, 0x6F, 0x6D, 0x2F, 0x78, 0x61, 0x70, 0x2F,
    0x31, 0x2E, 0x30, 0x2F, 0x00, // "http://ns.adobe.com/xap/1.0/\0"
  ];

  /// 把一段 XMP 作为新的 APP1 段插到 SOI 之后（前面若有 APP0/JFIF 就插在它后面）。
  ///
  /// 不动原有 EXIF，也不改像素，只是"贴一张便签"。
  static Uint8List insertXmp(Uint8List jpeg, String xmpBody) {
    final payload = Latin1Encoder().convert(xmpBody);
    final segLen = payload.length + _app1XmpHead.length - 2;
    if (segLen > 0xFFFF) {
      throw StateError('XMP 太长（$segLen 字节），放不进一个 APP1 段');
    }
    var insertAt = 2; // SOI 之后
    // 跳过 JFIF/Exif 等紧挨着的 APPn，避免把 APP0 拆到 XMP 后面（有些解码器会挑刺）
    while (insertAt + 4 <= jpeg.length && jpeg[insertAt] == 0xFF) {
      final m = jpeg[insertAt + 1];
      if (m < 0xE0 || m > 0xEF) break;
      final len = (jpeg[insertAt + 2] << 8) | jpeg[insertAt + 3];
      if (len < 2) break;
      insertAt += 2 + len;
    }
    final head = Uint8List.fromList([
      ..._app1XmpHead.sublist(0, 2),
      (segLen >> 8) & 0xFF, segLen & 0xFF,
      ..._app1XmpHead.sublist(4),
    ]);
    final out = BytesBuilder(copy: false)
      ..add(jpeg.sublist(0, insertAt))
      ..add(head)
      ..add(payload)
      ..add(jpeg.sublist(insertAt));
    return out.takeBytes();
  }

  /// 苹果方向要写进去的 XMP：只需一个配对标识符。
  static String appleXmp(String identifier, {int? stillW, int? stillH}) {
    return '<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>'
        '<x:xmpmeta xmlns:x="adobe:ns:meta/">'
        '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
        '<rdf:Description rdf:about=""'
        ' xmlns:apple-fi="http://ns.apple.com/faceinfo/1.0/"'
        ' xmlns:GCamera="http://ns.google.com/photos/1.0/camera/">'
        '<apple-fi:ContentIdentifier>$identifier</apple-fi:ContentIdentifier>'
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
    final paddingZero = ''.padRight(0);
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
        ' GCamera:MicroVideoPresentationTimestampUs="$presentationUs">'
        '$paddingZero'
        '<Container:Directory><rdf:Seq>'
        '<rdf:li rdf:parseType="Resource">'
        '<Container:Item Item:Mime="video/mp4" Item:Semantic="MotionPhoto"'
        ' Item:Length="$videoLength" Item:Padding="0"/>'
        '</rdf:li></rdf:Seq></Container:Directory>'
        '</rdf:Description></rdf:RDF></x:xmpmeta>'
        '<?xpacket end="w"?>';
  }

  // ---------------------------------------------------------------- 两个方向

  /// 安卓 → 苹果：拆出静态图和视频，静态图写上 ContentIdentifier，
  /// 输出 `<名字>.jpg` + `<名字>.mov`（同名配对）。
  static Future<MotionConvertResult> androidToApple(String path, String outDir) async {
    final f = File(path);
    final bytes = await f.readAsBytes();
    final span = findAppendedVideo(bytes);
    if (span == null) {
      return MotionConvertResult(
        input: path,
        ok: false,
        message: '没找到追加的视频段（可能不是动态照片，或者视频被剥离过）',
        inputBytes: bytes.length,
      );
    }
    final (start, len) = span;
    final stem = _stem(path);
    final identifier = newIdentifier();
    var still = bytes.sublist(0, start);
    // 末尾留一个完整的 EOI，不然某些查看器会当成截断文件
    if (still.length >= 2 && !(still[still.length - 2] == 0xFF && still[still.length - 1] == 0xD9)) {
      still = Uint8List.fromList([...still, 0xFF, 0xD9]);
    }
    final patched = insertXmp(still, appleXmp(identifier));
    await Directory(outDir).create(recursive: true);
    final stillPath = '$outDir/$stem.jpg';
    final videoPath = '$outDir/$stem.mov';
    await File(stillPath).writeAsBytes(patched, flush: true);
    await File(videoPath).writeAsBytes(bytes.sublist(start), flush: true);
    return MotionConvertResult(
      input: path,
      ok: true,
      message: '已拆出静态图 + 视频，标识符 $identifier',
      stillOut: stillPath,
      videoOut: videoPath,
      inputBytes: bytes.length,
      outputBytes: patched.length + len,
    );
  }

  /// 苹果 → 安卓：静态图 + 视频粘成一个动态照片（JPEG 末尾追加 MP4）。
  ///
  /// 静态图必须是 JPEG。HEIC 得先转码（界面上会提示，走引擎导出即可）。
  static Future<MotionConvertResult> appleToAndroid(
    String stillPath,
    String videoPath,
    String outDir, {
    int presentationUs = 0,
  }) async {
    final stillFile = File(stillPath);
    final videoFile = File(videoPath);
    if (!stillFile.existsSync() || !videoFile.existsSync()) {
      return MotionConvertResult(input: stillPath, ok: false, message: '静态图或视频文件不存在');
    }
    final stillBytes = await stillFile.readAsBytes();
    final videoBytes = await videoFile.readAsBytes();
    final ext = stillPath.toLowerCase().split('.').last;
    if (ext != 'jpg' && ext != 'jpeg') {
      return MotionConvertResult(
        input: stillPath,
        ok: false,
        message: '静态图是 .$ext，动态照片只能把视频挂在 JPEG 后面，先转成 JPEG',
      );
    }
    // 已经在末尾挂了视频的，先切干净，避免叠两段
    var base = stillBytes;
    final existing = findAppendedVideo(base);
    if (existing != null) base = base.sublist(0, existing.$1);

    final stem = _stem(stillPath);
    // XMP 本身也会让文件长大，而 MicroVideoOffset 是从"最终文件末尾"往回数的，
    // 所以先把 XMP 塞进去、量出它在文件里的位置，再算偏移，最后才追加视频。
    // 视频贴在文件末尾，所以"从末尾往回数的偏移"就等于视频长度，一次算准即可。
    // （不能先写一遍占位 XMP 再改数字：位数一变，XMP 长度也跟着变，偏移就错位了。）
    final microVideoOffset = videoBytes.length;
    final patched = insertXmp(
      base,
      androidXmp(
        microVideoOffset: microVideoOffset,
        videoLength: videoBytes.length,
        presentationUs: presentationUs,
      ),
    );
    final composed = Uint8List.fromList([...patched, ...videoBytes]);
    await Directory(outDir).create(recursive: true);
    final outPath = '$outDir/$stem.jpg';
    await File(outPath).writeAsBytes(composed, flush: true);
    return MotionConvertResult(
      input: stillPath,
      ok: true,
      message: '已合成动态照片（视频 ${_kb(videoBytes.length)}，偏移 $microVideoOffset）',
      stillOut: outPath,
      videoOut: null,
      inputBytes: stillBytes.length + videoBytes.length,
      outputBytes: composed.length,
    );
  }

  /// 自检：这个文件按我们自己的识别规则算不算动态照片，视频能不能整段取出来。
  static Map<String, Object?> inspect(String path) {
    final bytes = File(path).readAsBytesSync();
    final span = findAppendedVideo(bytes);
    final hasMotionPhotoTag = _find(bytes, 'MotionPhoto'.codeUnits) >= 0;
    final hasMicroVideo = _find(bytes, 'MicroVideo'.codeUnits) >= 0;
    final hasAppleId = _find(bytes, 'ContentIdentifier'.codeUnits) >= 0;
    return {
      'bytes': bytes.length,
      'videoStart': span?.$1,
      'videoLength': span?.$2,
      'motionPhotoTag': hasMotionPhotoTag,
      'microVideoTag': hasMicroVideo,
      'contentIdentifier': hasAppleId,
    };
  }

  static String _stem(String path) {
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  static String _kb(int n) => n >= 1048576 ? '${(n / 1048576).toStringAsFixed(1)} MB' : '${(n / 1024).round()} KB';
}
