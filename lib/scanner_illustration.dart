import 'package:flutter/material.dart';

/// A local, static viewfinder illustration. No camera or image decoding needed.
class ScannerIllustration extends StatelessWidget {
  const ScannerIllustration({
    super.key,
    required this.dark,
    required this.monochrome,
  });
  final bool dark;
  final bool monochrome;

  @override
  Widget build(BuildContext context) {
    final scene = CustomPaint(painter: _RoadPainter(dark));
    if (!monochrome) return scene;
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix([
        .213,
        .715,
        .072,
        0,
        0,
        .213,
        .715,
        .072,
        0,
        0,
        .213,
        .715,
        .072,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
      ]),
      child: scene,
    );
  }
}

class _RoadPainter extends CustomPainter {
  const _RoadPainter(this.dark);
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 320, size.height / 224);
    const bounds = Rect.fromLTWH(0, 0, 320, 224);
    canvas.clipRRect(
      RRect.fromRectAndRadius(bounds, const Radius.circular(22)),
    );
    final paint = Paint();
    void fill(int color, Path path) =>
        canvas.drawPath(path, paint..color = Color(color));
    void line(int color, double width, Path path) {
      canvas.drawPath(
        path,
        Paint()
          ..color = Color(color)
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round,
      );
    }

    canvas.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.center,
          colors: dark
              ? const [Color(0xff152952), Color(0xff727bb5)]
              : const [Color(0xff8fc4ff), Color(0xffffebc6)],
        ).createShader(bounds),
    );
    canvas.drawCircle(
      const Offset(220, 69),
      31,
      paint..color = Color(dark ? 0xfffff3cc : 0xffffcb65),
    );
    if (dark) {
      for (final star in const [
        Offset(72, 35),
        Offset(127, 69),
        Offset(187, 23),
        Offset(277, 43),
        Offset(96, 49),
      ]) {
        canvas.drawCircle(star, 1.1, paint..color = Colors.white70);
      }
    } else {
      for (final p in const [Offset(73, 50), Offset(90, 43), Offset(106, 51)]) {
        line(
          0xff315483,
          1.5,
          Path()
            ..moveTo(p.dx - 5, p.dy)
            ..relativeQuadraticBezierTo(3, -.5, 5, 2.5)
            ..relativeQuadraticBezierTo(2, -3, 5, -3),
        );
      }
    }

    // Distant ridge, forest and grassy verge.
    fill(
      dark ? 0xff465793 : 0xff8baed2,
      Path()
        ..moveTo(0, 108)
        ..lineTo(74, 74)
        ..lineTo(90, 80)
        ..lineTo(134, 62)
        ..lineTo(213, 100)
        ..lineTo(270, 75)
        ..lineTo(320, 79)
        ..lineTo(320, 132)
        ..lineTo(0, 132),
    );
    fill(
      dark ? 0xff293f74 : 0xff4c83ad,
      Path()
        ..moveTo(0, 62)
        ..cubicTo(54, 63, 114, 97, 170, 107)
        ..lineTo(224, 109)
        ..quadraticBezierTo(283, 75, 320, 80)
        ..lineTo(320, 150)
        ..lineTo(0, 150),
    );
    fill(
      dark ? 0xff174459 : 0xff227875,
      Path()
        ..moveTo(0, 93)
        ..quadraticBezierTo(85, 108, 164, 115)
        ..quadraticBezierTo(234, 112, 320, 84)
        ..lineTo(320, 224)
        ..lineTo(0, 224),
    );
    fill(
      dark ? 0xff316566 : 0xff89b986,
      Path()
        ..moveTo(0, 128)
        ..quadraticBezierTo(160, 104, 320, 113)
        ..lineTo(320, 224)
        ..lineTo(0, 224),
    );

    // The road sweeps back to the horizon. Shoulders and paint follow its curve.
    fill(
      dark ? 0xff101c30 : 0xff394c67,
      Path()
        ..moveTo(125, 112)
        ..cubicTo(236, 121, 104, 128, -28, 224)
        ..lineTo(343, 224)
        ..cubicTo(202, 159, 275, 120, 141, 112),
    );
    fill(
      0xfff7ecce,
      Path()
        ..moveTo(140, 113)
        ..cubicTo(246, 122, 201, 158, 315, 224)
        ..lineTo(324, 224)
        ..cubicTo(203, 157, 250, 121, 140, 113),
    );
    fill(
      0xfff7ecce,
      Path()
        ..moveTo(125, 113)
        ..cubicTo(225, 123, 118, 125, -14, 224)
        ..lineTo(-2, 224)
        ..cubicTo(123, 125, 226, 122, 125, 113),
    );
    fill(
      0xffffd477,
      Path()
        ..moveTo(137, 112)
        ..quadraticBezierTo(167, 116, 177, 122)
        ..lineTo(179, 122)
        ..quadraticBezierTo(169, 115, 137, 112),
    );
    fill(
      0xffffd477,
      Path()
        ..moveTo(182, 126)
        ..quadraticBezierTo(187, 131, 180, 140)
        ..lineTo(184, 140)
        ..quadraticBezierTo(190, 131, 184, 126),
    );
    fill(
      0xffffd477,
      Path()
        ..moveTo(169, 151)
        ..lineTo(175, 151)
        ..lineTo(153, 177)
        ..lineTo(144, 177),
    );
    fill(
      0xffffd477,
      Path()
        ..moveTo(130, 192)
        ..lineTo(141, 192)
        ..lineTo(117, 224)
        ..lineTo(101, 224),
    );
    for (final post in const [
      (51.0, 168.0, 1.0),
      (110.0, 139.0, .48),
      (282.0, 168.0, 1.0),
      (243.0, 134.0, .46),
    ]) {
      canvas.save();
      canvas.translate(post.$1, post.$2);
      canvas.scale(post.$3);
      canvas.drawRRect(
        RRect.fromLTRBR(-3, -24, 3, 0, const Radius.circular(1.5)),
        paint..color = const Color(0xfff0f3f2),
      );
      canvas.drawRect(
        const Rect.fromLTWH(-3, -19, 6, 6),
        paint..color = const Color(0xff28435a),
      );
      canvas.restore();
    }

    // A single viewfinder target around the damaged patch.
    fill(
      0xff192637,
      Path()
        ..moveTo(177, 180)
        ..lineTo(194, 174)
        ..lineTo(214, 175)
        ..lineTo(222, 180)
        ..lineTo(217, 185)
        ..lineTo(195, 188)
        ..lineTo(182, 185),
    );
    line(
      0xff8494a6,
      1.4,
      Path()
        ..moveTo(183, 185)
        ..lineTo(195, 188)
        ..lineTo(217, 185)
        ..lineTo(222, 180),
    );
    for (final x in [-1, 1]) {
      for (final y in [-1, 1]) {
        canvas.save();
        canvas.translate(200.0 + x * 34, 181.0 + y * 21);
        canvas.scale(-x.toDouble(), -y.toDouble());
        line(
          0xffffffff,
          2.4,
          Path()
            ..moveTo(0, 10)
            ..lineTo(0, 4)
            ..quadraticBezierTo(0, 0, 4, 0)
            ..lineTo(10, 0),
        );
        canvas.restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RoadPainter oldDelegate) => oldDelegate.dark != dark;
}
