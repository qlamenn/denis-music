import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

const playerCanvas = Color(0xff0e0b16);
const playerSurface = Color(0xff171223);
const playerRaised = Color(0xff211932);
const playerBorder = Color(0xff372b4c);
const playerSelected = Color(0xff392956);
const playerText = Color(0xfff0eafa);
const playerMuted = Color(0xffbaafcc);
const playerAccent = Color(0xffcbb0ff);
const playerOnAccent = Color(0xff24153a);

ThemeData playerTheme({required bool mobile}) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: playerAccent,
        brightness: Brightness.dark,
      ).copyWith(
        primary: playerAccent,
        onPrimary: playerOnAccent,
        surface: playerSurface,
        onSurface: playerText,
        onSurfaceVariant: playerMuted,
        outline: playerBorder,
      );
  return ThemeData(
    colorScheme: scheme,
    fontFamily: 'Manrope',
    scaffoldBackgroundColor: playerCanvas,
    visualDensity: VisualDensity.standard,
    sliderTheme: SliderThemeData(
      trackHeight: 3,
      inactiveTrackColor: playerBorder,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: mobile ? 7 : 5),
      overlayShape: RoundSliderOverlayShape(overlayRadius: mobile ? 18 : 13),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: playerSurface,
    ),
    tooltipTheme: TooltipThemeData(
      textStyle: const TextStyle(
        color: playerText,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: playerRaised,
        border: Border.all(color: playerBorder),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      textColor: playerText,
      selectedColor: playerAccent,
      iconColor: playerMuted,
    ),
  );
}

class SpaceBackdrop extends StatelessWidget {
  const SpaceBackdrop({super.key, required this.child, this.featured = false});

  final Widget child;
  final bool featured;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: featured
          ? const Border(bottom: BorderSide(color: playerBorder))
          : null,
      gradient: RadialGradient(
        center: featured
            ? const Alignment(-.7, -1.35)
            : const Alignment(-.62, -.92),
        radius: featured ? 1.65 : 1.27,
        colors: featured
            ? const [Color(0xff493467), Color(0xff2b2042), playerSurface]
            : const [Color(0xff2c1c47), Color(0xff191229), playerCanvas],
        stops: const [0, .56, 1],
      ),
    ),
    child: CustomPaint(painter: const _Starfield(), child: child),
  );
}

class _Starfield extends CustomPainter {
  const _Starfield();

  @override
  void paint(Canvas canvas, Size size) {
    final random = math.Random(93);
    final paint = Paint();
    final count = (size.width * size.height / 8000).round().clamp(16, 85);
    for (var index = 0; index < count; index++) {
      final position = Offset(
        random.nextDouble() * size.width,
        random.nextDouble() * size.height,
      );
      final bright = index % 8 == 0;
      paint.color = playerAccent.withValues(
        alpha: bright ? .24 : .095 + random.nextDouble() * .07,
      );
      canvas.drawCircle(position, bright ? 1.1 : .65, paint);
    }
  }

  @override
  bool shouldRepaint(_Starfield oldDelegate) => false;
}
