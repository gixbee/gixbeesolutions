import 'package:flutter/material.dart';

/// Decorative vector for the hiring introduction. Scales with the available
/// space without loading a bitmap or fetching a remote asset.
class HiringIllustration extends StatelessWidget {
  const HiringIllustration({super.key});

  @override
  Widget build(BuildContext context) => const CustomPaint(
        size: Size(240, 148),
        painter: _HiringPainter(),
      );
}

class _HiringPainter extends CustomPainter {
  const _HiringPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const ink = Color(0xff064427);
    const green = Color(0xff008d3b);
    const mist = Color(0xffe5f8ea);
    const line = Color(0xffaddfc2);
    final brush = Paint()..strokeCap = StrokeCap.round;
    void box(double x, double y, double w, double h, double r, Color color) =>
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
            brush..color = color);
    void dot(double x, double y, double r, Color color) =>
        canvas.drawCircle(Offset(x, y), r, brush..color = color);
    void stroke(
            double x, double y, double u, double v, double width, Color c) =>
        canvas.drawLine(
            Offset(x, y),
            Offset(u, v),
            brush
              ..color = c
              ..strokeWidth = width);
    void portrait(double x, double y, double scale) {
      canvas.save();
      canvas.translate(x, y);
      canvas.scale(scale);
      dot(0, -4, 5.8, ink);
      dot(0, -2.5, 5, const Color(0xff80d9a7));
      canvas.drawArc(const Rect.fromLTWH(-6, -10, 12, 10), 3.14, 3.14, true,
          brush..color = ink);
      canvas.drawArc(const Rect.fromLTWH(-9, 3, 18, 18), 3.14, 3.14, true,
          brush..color = green);
      canvas.restore();
    }

    canvas.drawPath(
      Path()
        ..moveTo(40, 145)
        ..cubicTo(-26, 138, 0, 45, 64, 28)
        ..cubicTo(121, 11, 143, -12, 190, 23)
        ..cubicTo(256, 72, 254, 146, 194, 145)
        ..close(),
      brush..color = mist,
    );
    box(51, 13, 105, 128, 12, ink);
    box(54, 16, 99, 122, 9, Colors.white);
    box(80, 8, 47, 16, 5, green);
    dot(103, 9, 9, green);
    dot(103, 9, 3, Colors.white);
    for (final y in [44.0, 79.0, 114.0]) {
      box(65, y - 13, 26, 27, 4, mist);
      portrait(78, y, .95);
      box(99, y - 9, 43, 4, 2, line);
      box(99, y, 33, 4, 2, mist);
      box(99, y + 9, 23, 4, 2, line);
    }
    dot(86, 51, 6, green);
    stroke(83, 51, 85, 53, 1.6, Colors.white);
    stroke(85, 53, 89, 49, 1.6, Colors.white);

    // Briefcase behind the magnifying glass.
    box(170, 86, 24, 16, 6, ink);
    box(174, 90, 16, 10, 3, mist);
    box(151, 96, 62, 43, 6, ink);
    box(152, 96, 60, 22, 6, const Color(0xff08703a));
    box(177, 114, 10, 9, 2, Colors.white);
    stroke(143, 101, 162, 127, 9, green);
    dot(129, 83, 26, ink);
    dot(129, 83, 21, Colors.white);
    portrait(129, 81, 1.75);
    stroke(175, 42, 179, 33, 3.5, green);
    stroke(183, 47, 194, 39, 3.5, green);
    stroke(189, 55, 196, 54, 3.5, green);
    stroke(39, 87, 33, 79, 3.5, green);
    stroke(35, 94, 24, 91, 3.5, green);
    stroke(32, 102, 27, 104, 3.5, green);
  }

  @override
  bool shouldRepaint(_HiringPainter oldDelegate) => false;
}
