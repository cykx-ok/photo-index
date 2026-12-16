import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_index_app/brand.dart';

int _crc(List<int> bytes) {
  var value = 0xffffffff;
  for (final byte in bytes) {
    value ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      value = (value >> 1) ^ (value.isOdd ? 0xedb88320 : 0);
    }
  }
  return value ^ 0xffffffff;
}

Uint8List _opaquePng(Uint8List rgba, int size) {
  final png = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  Uint8List word(int value) =>
      (ByteData(4)..setUint32(0, value)).buffer.asUint8List();
  void chunk(String name, List<int> data) {
    final body = [...ascii.encode(name), ...data];
    png
      ..add(word(data.length))
      ..add(body)
      ..add(word(_crc(body)));
  }

  chunk('IHDR', [...word(size), ...word(size), 8, 2, 0, 0, 0]);
  final rows = Uint8List(size * (1 + 3 * size));
  var target = 0;
  for (var source = 0; source < rgba.length; source += 4) {
    if (source % (size * 4) == 0) target++;
    rows.setRange(target, target + 3, rgba, source);
    target += 3;
  }
  chunk('IDAT', zlib.encode(rows));
  chunk('IEND', []);
  return png.takeBytes();
}

Future<void> _render(String path, int pixels, {bool opaque = false}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  SeaPainter(
    icon: true,
    square: opaque,
  ).paint(canvas, ui.Size.square(pixels.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(pixels, pixels);
  final data = await image.toByteData(
    format: opaque ? ui.ImageByteFormat.rawRgba : ui.ImageByteFormat.png,
  );
  final bytes = data!.buffer.asUint8List();
  await File(path).writeAsBytes(opaque ? _opaquePng(bytes, pixels) : bytes);
  image.dispose();
  picture.dispose();
}

Future<void> _renderAppIcon(String path, int pixels) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  paintPhotoAppIcon(canvas, ui.Size.square(pixels.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(pixels, pixels);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  await File(path).writeAsBytes(data!.buffer.asUint8List());
  image.dispose();
  picture.dispose();
}

void main() {
  test('生成菜鱼图标和启动图', () async {
    for (final platform in ['ios', 'macos']) {
      final folder = '$platform/Runner/Assets.xcassets/AppIcon.appiconset';
      final catalog = jsonDecode(
        await File('$folder/Contents.json').readAsString(),
      );
      final rendered = <String>{};
      for (final entry in catalog['images']) {
        final name = entry['filename'] as String;
        if (!rendered.add(name)) continue;
        final points = double.parse(entry['size'].split('x').first);
        final scale = int.parse(entry['scale'].split('x').first);
        await _renderAppIcon('$folder/$name', (points * scale).round());
      }
    }
    for (final option in const {
      'mdpi': 48,
      'hdpi': 72,
      'xhdpi': 96,
      'xxhdpi': 144,
      'xxxhdpi': 192,
    }.entries) {
      await _renderAppIcon(
        'android/app/src/main/res/mipmap-${option.key}/ic_launcher.png',
        option.value,
      );
    }
    for (final scale in [1, 2, 3]) {
      final suffix = scale == 1 ? '' : '@${scale}x';
      await _render(
        'ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage$suffix.png',
        88 * scale,
      );
    }
  });
}
