import 'package:flutter/material.dart';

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
  bg: Color(0xFF101012),
  surface: Color(0xFF1A1A1E),
  surfaceHi: Color(0xFF23232A),
  accent: Color(0xFF8B8CFF),
  textPri: Color(0xFFEDEDF2),
  textSec: Color(0xFF91919D),
);

const palLight = Pal(
  bg: Color(0xFFF5F5F8),
  surface: Color(0xFFFFFFFF),
  surfaceHi: Color(0xFFEDEDF3),
  accent: Color(0xFF5A5BE0),
  textPri: Color(0xFF17171B),
  textSec: Color(0xFF6C6C78),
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

Color get cBg => pal.bg;
Color get cSurface => pal.surface;
Color get cSurfaceHi => pal.surfaceHi;
Color get cAccent => pal.accent;
Color get cTextPri => pal.textPri;
Color get cTextSec => pal.textSec;
