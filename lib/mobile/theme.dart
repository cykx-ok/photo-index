import 'package:flutter/material.dart';

import '../brand.dart';
import 'media_api.dart';

/// 一套配色。深色是原来的默认，浅色按同一套语义重新配过，保证对比度。
class Pal {
  final Color bg;
  final Color surface;
  final Color surfaceHi;
  final Color accent;
  final Color textPri;
  final Color textSec;
  const Pal({
    required this.bg,
    required this.surface,
    required this.surfaceHi,
    required this.accent,
    required this.textPri,
    required this.textSec,
  });
}

const palDark = Pal(
  bg: midnight,
  surface: Color(0xFF19223F),
  surfaceHi: Color(0xFF273254),
  accent: mint,
  textPri: Color(0xFFF5F6FF),
  textSec: Color(0xFFAAB5D5),
);

const palLight = Pal(
  bg: foam,
  surface: Color(0xFFFFFFFF),
  surfaceHi: Color(0xFFDCECEF),
  accent: lagoon,
  textPri: Color(0xFF132C40),
  textSec: Color(0xFF506874),
);

/// 0 跟随系统（默认深色）／1 浅色／2 深色
int themeMode = 2;

/// 由根节点按系统亮暗写入，「跟随系统」时用它
bool systemIsLight = false;

Pal get pal => switch (themeMode) {
      1 => palLight,
      2 => palDark,
      _ => systemIsLight ? palLight : palDark,
    };

bool get isLight => identical(pal, palLight);

/// 主题变更时 +1，根节点监听它整棵树重画
final ValueNotifier<int> themeRev = ValueNotifier<int>(0);

Future<void> setMobileTheme(int mode) async {
  if (themeMode == mode) return;
  themeMode = mode;
  themeRev.value++;
  try {
    await MediaApi().kvSet('theme.mode', '$mode');
  } on Exception {
    return;
  }
}

Color get cBg => pal.bg;
Color get cSurface => pal.surface;
Color get cSurfaceHi => pal.surfaceHi;
Color get cAccent => pal.accent;
Color get cOnAccent => isLight ? Colors.white : midnight;
Color get cTextPri => pal.textPri;
Color get cTextSec => pal.textSec;
