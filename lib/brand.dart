import 'package:material_ui/material_ui.dart';

const appName = '菜鱼照片小助手';
const midnight = Color(0xFF111A31);
const indigoSea = Color(0xFF343467);
const mint = Color(0xFF80E7D3);
const peach = Color(0xFFFFBD90);
const lagoon = Color(0xFF006E72);
const foam = Color(0xFFF7FCFC);

ColorScheme seaColors(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return ColorScheme.fromSeed(
    seedColor: lagoon,
    brightness: brightness,
  ).copyWith(
    primary: dark ? mint : lagoon,
    onPrimary: dark ? midnight : Colors.white,
    primaryContainer: dark ? const Color(0xFF214657) : const Color(0xFFC9F4EC),
    onPrimaryContainer: dark
        ? const Color(0xFFB7FFF0)
        : const Color(0xFF075458),
    secondary: dark ? const Color(0xFF96CFFF) : const Color(0xFF285F92),
    secondaryContainer: dark
        ? const Color(0xFF2B3D61)
        : const Color(0xFFDCEFFD),
    onSecondaryContainer: dark ? const Color(0xFFE0EDFF) : midnight,
    tertiary: dark ? peach : const Color(0xFF994618),
    surface: dark ? midnight : foam,
    surfaceContainerLowest: dark ? const Color(0xFF0D1429) : Colors.white,
    surfaceContainerLow: dark
        ? const Color(0xFF19223F)
        : const Color(0xFFEBF5F6),
    surfaceContainer: dark ? const Color(0xFF202A4A) : const Color(0xFFE5F1F3),
    surfaceContainerHigh: dark
        ? const Color(0xFF273254)
        : const Color(0xFFDCECEF),
    surfaceContainerHighest: dark
        ? const Color(0xFF323D62)
        : const Color(0xFFD2E6E9),
    onSurface: dark ? const Color(0xFFF5F6FF) : const Color(0xFF132C40),
    onSurfaceVariant: dark ? const Color(0xFFC6CCE7) : const Color(0xFF405C6B),
    outline: dark ? const Color(0xFFAAB5D5) : const Color(0xFF506874),
    outlineVariant: dark ? const Color(0xFF414E73) : const Color(0xFFBCD4D9),
  );
}

class FishMark extends StatelessWidget {
  final double size;
  const FishMark(this.size, {super.key});

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: SeaPainter(
        icon: true,
        day: Theme.of(context).brightness == Brightness.light,
      ),
    ),
  );
}

class FishCurrent extends StatelessWidget {
  final double width;
  final bool ripplesOnly;
  const FishCurrent({super.key, this.width = 248, this.ripplesOnly = false});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: SizedBox(
        width: width,
        height: ripplesOnly ? 22 : width * 0.45,
        child: CustomPaint(
          painter: _CurrentPainter(
            day: Theme.of(context).brightness == Brightness.light,
            ripplesOnly: ripplesOnly,
          ),
        ),
      ),
    ),
  );
}

class _CurrentPainter extends CustomPainter {
  final bool day;
  final bool ripplesOnly;
  const _CurrentPainter({required this.day, required this.ripplesOnly});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final paint = Paint();
    final water = day ? lagoon : mint;
    final light = day ? const Color(0xFFDB7534) : peach;
    final width = size.width;
    final height = size.height;
    if (!ripplesOnly) {
      final center = Offset(width * 0.55, height * 0.48);
      canvas.drawCircle(
        center,
        height * 0.4,
        paint..color = day ? const Color(0xFFD4F4F2) : const Color(0xFF303966),
      );
      canvas.drawCircle(
        center,
        height * 0.47,
        paint
          ..style = PaintingStyle.stroke
          ..color = water.withValues(alpha: 0.24),
      );
    }
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    paint.shader = LinearGradient(
      colors: [
        water.withValues(alpha: 0),
        water.withValues(alpha: 0.45),
        water.withValues(alpha: 0.26),
        water.withValues(alpha: 0),
      ],
      stops: const [0, 0.28, 0.78, 1],
    ).createShader(Offset.zero & size);
    for (var index = 0; index < (ripplesOnly ? 3 : 6); index++) {
      final level =
          height * (ripplesOnly ? 0.34 : 0.56) +
          index * (ripplesOnly ? 3 : height * 0.054);
      final swell = ripplesOnly ? 8.0 : height * 0.35;
      canvas.drawPath(
        Path()
          ..moveTo(0, level + swell * 0.45)
          ..cubicTo(
            width * 0.22,
            level + swell,
            width * 0.26,
            level - swell,
            width * 0.5,
            level - swell * 0.26,
          )
          ..cubicTo(
            width * 0.68,
            level + swell * 0.25,
            width * 0.82,
            level + swell,
            width,
            level - swell * 0.45,
          ),
        paint,
      );
    }
    paint
      ..shader = null
      ..style = PaintingStyle.fill
      ..color = light;
    _star(
      canvas,
      paint,
      width * 0.19,
      height * (ripplesOnly ? 0.4 : 0.24),
      ripplesOnly ? 4 : 8,
    );
    _star(
      canvas,
      paint,
      width * 0.85,
      height * (ripplesOnly ? 0.57 : 0.65),
      ripplesOnly ? 3 : 5,
    );
    if (!ripplesOnly) {
      canvas.drawCircle(Offset(width * 0.79, height * 0.25), 3, paint);
      canvas.drawCircle(Offset(width * 0.82, height * 0.17), 1.7, paint);
      final scale = height / 154;
      canvas.translate(width * 0.5 - 80 * scale, height * 0.5 - 47 * scale);
      canvas.scale(scale);
      _fish(canvas, paint, day);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CurrentPainter oldDelegate) =>
      oldDelegate.day != day || oldDelegate.ripplesOnly != ripplesOnly;
}

class SeaBanner extends StatelessWidget {
  const SeaBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final day = Theme.of(context).brightness == Brightness.light;
    return RepaintBoundary(
      child: CustomPaint(
        painter: SeaPainter(day: day),
        child: SizedBox(
          height: 142,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'CAIYU  /  PHOTOS',
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 2.4,
                      fontWeight: FontWeight.w700,
                      color: day ? lagoon : mint,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    appName,
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: day ? midnight : Colors.white,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    '本地相册  ·  端侧识别',
                    style: TextStyle(
                      fontSize: 13,
                      color: day ? lagoon : const Color(0xFFD7DBF6),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SeaPainter extends CustomPainter {
  final bool day;
  final bool icon;
  final bool square;
  const SeaPainter({this.day = false, this.icon = false, this.square = false});

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final paint = Paint();
    final gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: day
          ? const [Color(0xFFECFCF7), Color(0xFFB5E6FA)]
          : const [midnight, indigoSea],
    );
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(
        bounds,
        Radius.circular(icon && !square ? size.width * 0.23 : 0),
      ),
    );
    canvas.drawRect(bounds, paint..shader = gradient.createShader(bounds));
    paint.shader = null;
    final width = icon ? 200.0 : 530.0;
    final height = icon ? 200.0 : 142.0;
    canvas.scale(size.width / width, size.height / height);
    final center = icon ? const Offset(111, 99) : const Offset(412, 70);
    canvas.drawCircle(
      center,
      icon ? 69 : 58,
      paint..color = day ? const Color(0x95FFFFFF) : const Color(0x884F5093),
    );
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = (day ? lagoon : mint).withValues(alpha: 0.27);
    canvas.drawCircle(center, icon ? 81 : 68, paint);
    for (var index = 0; index < 6; index++) {
      final level = height * 0.72 + index * 8;
      canvas.drawPath(
        Path()
          ..moveTo(width * 0.2, level + 60)
          ..cubicTo(
            width * 0.42,
            level + 56,
            width * 0.48,
            level - 94,
            width * 0.7,
            level - 30,
          )
          ..quadraticBezierTo(width * 0.93, level + 38, width + 8, level - 29),
        paint,
      );
    }
    paint
      ..style = PaintingStyle.fill
      ..color = day ? const Color(0xFFE48648) : peach;
    _star(canvas, paint, icon ? 42 : 304, icon ? 43 : 33, 11);
    _star(canvas, paint, width - 31, height * 0.69, 8);
    canvas.drawCircle(Offset(width - 39, height * 0.26), 4, paint);
    canvas.drawCircle(Offset(width - 29, height * 0.16), 2.6, paint);
    canvas.translate(icon ? 15 : 318, icon ? 55 : 24);
    canvas.scale(icon ? 1.05 : 0.99);
    _fish(canvas, paint, day);
    canvas.restore();
  }

  @override
  bool shouldRepaint(SeaPainter oldDelegate) =>
      day != oldDelegate.day ||
      icon != oldDelegate.icon ||
      square != oldDelegate.square;
}

void paintPhotoAppIcon(Canvas canvas, Size size) {
  canvas.save();
  canvas.scale(size.width / 390, size.height / 390);
  final bounds = const Rect.fromLTWH(0, 0, 390, 390);
  final paint = Paint()
    ..shader = const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [midnight, indigoSea],
    ).createShader(bounds);
  canvas.drawRect(bounds, paint);
  paint.shader = null;

  paint
    ..style = PaintingStyle.stroke
    ..strokeWidth = 13
    ..strokeJoin = StrokeJoin.round
    ..color = const Color(0xFFF6F7FF);
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      const Rect.fromLTWH(56, 60, 282, 218),
      const Radius.circular(29),
    ),
    paint,
  );

  paint
    ..style = PaintingStyle.fill
    ..color = const Color(0xFFFFBF8E);
  canvas.drawCircle(const Offset(287, 86), 20, paint);
  canvas.drawPath(
    Path()
      ..moveTo(76, 249)
      ..lineTo(145, 160)
      ..lineTo(187, 205)
      ..lineTo(223, 173)
      ..lineTo(316, 254)
      ..lineTo(76, 254)
      ..close(),
    paint..color = const Color(0xFF83EDDA).withValues(alpha: 0.92),
  );

  paint
    ..style = PaintingStyle.stroke
    ..strokeWidth = 5
    ..strokeCap = StrokeCap.round
    ..color = const Color(0xFF83EDDA).withValues(alpha: 0.42);
  for (var index = 0; index < 3; index++) {
    final y = 315.0 + index * 17;
    canvas.drawPath(
      Path()
        ..moveTo(-12, y + 5)
        ..cubicTo(63, y - 12, 105, y - 12, 165, y + 4)
        ..cubicTo(225, y + 21, 286, y + 21, 402, y - 4),
      paint,
    );
  }

  paint
    ..style = PaintingStyle.fill
    ..color = const Color(0xFFFFBF8E);
  _star(canvas, paint, 37, 46, 15);

  canvas.save();
  canvas.translate(191, 300);
  canvas.rotate(-14 * 3.141592653589793 / 180);
  canvas.scale(0.76);
  paint
    ..style = PaintingStyle.fill
    ..color = const Color(0xFF62BDD9);
  canvas.drawPath(
    Path()
      ..moveTo(-62, 0)
      ..quadraticBezierTo(-95, -34, -130, -43)
      ..quadraticBezierTo(-102, -4, -130, 43)
      ..quadraticBezierTo(-92, 31, -62, 0)
      ..moveTo(-30, -29)
      ..quadraticBezierTo(-31, -62, 17, -63)
      ..lineTo(38, -36)
      ..close(),
    paint,
  );
  final fishBody = Path()
    ..moveTo(-68, 0)
    ..quadraticBezierTo(13, -99, 113, 0)
    ..quadraticBezierTo(13, 99, -68, 0)
    ..close();
  paint.shader = const LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [Color(0xFF62BDD9), Color(0xFF9EF6D7)],
  ).createShader(fishBody.getBounds());
  canvas.drawPath(fishBody, paint);
  paint
    ..shader = null
    ..color = const Color(0x61FFFFFF);
  canvas.drawPath(
    Path()
      ..moveTo(-68, 0)
      ..quadraticBezierTo(13, 99, 113, 0)
      ..quadraticBezierTo(27, 47, -68, 0)
      ..close(),
    paint,
  );
  paint
    ..style = PaintingStyle.stroke
    ..strokeWidth = 5.5
    ..strokeCap = StrokeCap.round
    ..color = const Color(0xFF303866);
  canvas.drawPath(
    Path()
      ..moveTo(36, -48)
      ..quadraticBezierTo(6, 0, 36, 48),
    paint,
  );
  paint
    ..style = PaintingStyle.fill
    ..color = const Color(0xFF151D39);
  canvas.drawCircle(const Offset(70, -7), 7, paint);
  canvas.drawCircle(const Offset(72, -9), 2.2, paint..color = Colors.white);
  canvas.drawCircle(const Offset(134, -18), 6, paint..color = peach);
  canvas.drawCircle(const Offset(156, -39), 4, paint);
  canvas.restore();
  canvas.restore();
}

void _star(Canvas canvas, Paint paint, double left, double top, double radius) {
  canvas.drawPath(
    Path()
      ..moveTo(left, top - radius)
      ..quadraticBezierTo(left, top, left + radius, top)
      ..quadraticBezierTo(left, top, left, top + radius)
      ..quadraticBezierTo(left, top, left - radius, top)
      ..quadraticBezierTo(left, top, left, top - radius),
    paint,
  );
}

void _fish(Canvas canvas, Paint paint, bool day) {
  paint.color = day ? const Color(0xFF2185A9) : const Color(0xFF62BDD9);
  canvas.drawPath(
    Path()
      ..moveTo(49, 54)
      ..quadraticBezierTo(20, 37, 0, 36)
      ..quadraticBezierTo(25, 55, 14, 94)
      ..quadraticBezierTo(38, 78, 49, 54)
      ..moveTo(65, 36)
      ..quadraticBezierTo(62, 10, 92, 1)
      ..lineTo(110, 14)
      ..close(),
    paint,
  );
  final body = Path()
    ..moveTo(46, 55)
    ..quadraticBezierTo(80, -19, 161, 27)
    ..quadraticBezierTo(116, 105, 46, 55)
    ..close();
  canvas.clipPath(body);
  paint.shader = LinearGradient(
    colors: day
        ? const [Color(0xFF2899B8), Color(0xFF37C7A0)]
        : const [Color(0xFF6FC9D5), Color(0xFF9AFBD5)],
  ).createShader(body.getBounds());
  canvas.drawPath(body, paint);
  paint
    ..shader = null
    ..color = const Color(0x8AEEFFFD);
  canvas.drawPath(
    Path()
      ..moveTo(46, 55)
      ..quadraticBezierTo(114, 69, 161, 27)
      ..lineTo(161, 94)
      ..lineTo(46, 94)
      ..close(),
    paint,
  );
  paint
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.6
    ..color = const Color(0xFF27355A);
  canvas.drawPath(
    Path()
      ..moveTo(106, 7)
      ..quadraticBezierTo(94, 47, 123, 73),
    paint,
  );
  canvas.drawCircle(
    const Offset(133, 30),
    5.6,
    paint
      ..style = PaintingStyle.fill
      ..color = midnight,
  );
  canvas.drawCircle(
    const Offset(134.5, 28.4),
    1.5,
    paint..color = Colors.white,
  );
}
