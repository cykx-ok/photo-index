import 'dart:convert';
import 'dart:io';
import 'package:photo_index_app/motion_lab.dart';

Future<void> main() async {
  final home = Platform.environment['HOME']!;
  final cache = File('$home/Library/Application Support/相册小帮手/scan-cache.json');
  final data = jsonDecode(cache.readAsStringSync()) as Map<String, dynamic>;
  String? sample;
  for (final e in data.entries) {
    final rec = e.value;
    if (rec is! Map || rec['isMotion'] != true) continue;
    if (!File(e.key).existsSync()) continue;
    if (MotionLab.findAppendedVideo(File(e.key).readAsBytesSync()) != null) { sample = e.key; break; }
  }
  final out = '/tmp/motiondemo';
  Directory(out).createSync(recursive: true);
  final r1 = await MotionLab.androidToApple(sample!, '$out/ios');
  final r2 = await MotionLab.appleToAndroid(r1.stillOut!, r1.videoOut!, '$out/android');
  print('ios_still=${r1.stillOut}');
  print('ios_video=${r1.videoOut}');
  print('android_motion=${r2.stillOut}');
}
