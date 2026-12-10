import 'dart:typed_data';

/// 安卓「动态照片」= JPEG 尾部追加一段 MP4，靠 XMP 里的偏移定位。
/// 这里只做字节级处理，不依赖 ffmpeg。

class MotionSplit {
  final Uint8List jpeg;
  final Uint8List video;
  MotionSplit(this.jpeg, this.video);
}

int _u32(Uint8List b, int i) =>
    (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];

bool _ftypAt(Uint8List b, int i) =>
    i + 4 <= b.length &&
    b[i] == 0x66 &&
    b[i + 1] == 0x74 &&
    b[i + 2] == 0x79 &&
    b[i + 3] == 0x70;

/// 返回尾部视频的起始下标；找不到返回 null。
const _brands = ['mp41', 'mp42', 'isom', 'iso2', 'iso4', 'iso5', 'iso6',
    'M4V ', 'M4VP', 'avc1', '3gp4', '3gp5', 'dash', 'qt  '];

int? findVideoStart(Uint8List b) {
  for (var i = b.length - 8; i > 24; i--) {
    if (!_ftypAt(b, i)) continue;
    final boxStart = i - 4;
    final size = _u32(b, boxStart);
    if (size < 12 || size > b.length - boxStart) continue;
    final brand = String.fromCharCodes(
        List<int>.generate(4, (k) => i + 4 + k < b.length ? b[i + 4 + k] : 0));
    if (!_brands.contains(brand)) continue;
    return boxStart;
  }
  return null;
}

/// 只看尾部若干字节就能判断是不是「照片+视频」的实况文件。
bool hasMotionTail(Uint8List? tail) => tail != null && findVideoStart(tail) != null;

bool _contains(Uint8List b, String needle) {
  final n = needle.codeUnits;
  outer:
  for (var i = 0; i + n.length <= b.length; i++) {
    for (var k = 0; k < n.length; k++) {
      if (b[i + k] != n[k]) continue outer;
    }
    return true;
  }
  return false;
}

/// 文件头部 256KB 里有没有「实况」的 XMP 标记（Pixel/三星/微信转换的都有）。
bool hasMotionHead(Uint8List? head) {
  if (head == null) return false;
  return _contains(head, 'MicroVideo') ||
      _contains(head, 'MotionPhoto') ||
      _contains(head, 'GCamera:MicroVideoOffset');
}

MotionSplit? splitMotion(Uint8List b) {
  final start = findVideoStart(b);
  if (start == null) return null;
  var end = start;
  while (end > 2 && !(b[end - 2] == 0xFF && b[end - 1] == 0xD9)) {
    end--;
    if (start - end > 4096) return null;
  }
  return MotionSplit(
    Uint8List.sublistView(b, 0, end),
    Uint8List.sublistView(b, start, b.length),
  );
}

const _ident = 'http://ns.adobe.com/xap/1.0/\x00';

String _xmp(int motionLen, int primaryLen) {
  return '<x:xmpmeta xmlns:x="adobe:ns:meta/">'
      '<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
      '<rdf:Description rdf:about="" '
      'xmlns:GCamera="http://ns.google.com/photos/1.0/camera/" '
      'xmlns:Container="http://ns.google.com/photos/1.0/container/" '
      'xmlns:Item="http://ns.google.com/photos/1.0/container/item/" '
      'GCamera:MicroVideo="1" GCamera:MicroVideoVersion="1" '
      'GCamera:MicroVideoPresentationTimestampUs="0" '
      'GCamera:MicroVideoOffset="$motionLen">'
      '<Container:Directory><rdf:Seq>'
      '<rdf:li rdf:parseType="Resource">'
      '<Container:Item Item:Mime="image/jpeg" Item:Semantic="Primary" '
      'Item:Length="$primaryLen" Item:Padding="0"/>'
      '</rdf:li>'
      '<rdf:li rdf:parseType="Resource">'
      '<Container:Item Item:Mime="video/mp4" Item:Semantic="MotionPhoto" '
      'Item:Length="$motionLen"/>'
      '</rdf:li>'
      '</rdf:Seq></Container:Directory>'
      '</rdf:Description></rdf:RDF></x:xmpmeta>';
}

/// JPEG + 视频 → 安卓动态照片（偏移按最终文件长度迭代算准）
Uint8List composeMotion(Uint8List jpegIn, Uint8List video) {
  var jpeg = jpegIn;
  if (jpeg.length < 2 ||
      jpeg[jpeg.length - 2] != 0xFF ||
      jpeg[jpeg.length - 1] != 0xD9) {
    final b = BytesBuilder()
      ..add(jpeg)
      ..add([0xFF, 0xD9]);
    jpeg = b.toBytes();
  }

  const identLen = 29;
  var xml = _xmp(video.length, jpeg.length + 4096);
  var total = jpeg.length;
  for (var i = 0; i < 6; i++) {
    xml = _xmp(video.length, total);
    final added = identLen + xml.length + 4; // 标记 2 + 长度 2 + 载荷
    final next = jpeg.length + added;
    if (next == total) break;
    total = next;
  }
  final segLen = identLen + xml.length + 2;

  final out = BytesBuilder();
  out.add([0xFF, 0xD8, 0xFF, 0xE1, (segLen >> 8) & 0xFF, segLen & 0xFF]);
  out.add(_ident.codeUnits);
  out.add(xml.codeUnits);
  out.add(Uint8List.sublistView(jpeg, 2));
  out.add(video);
  return out.toBytes();
}

String baseNameWithoutExt(String name) {
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}
