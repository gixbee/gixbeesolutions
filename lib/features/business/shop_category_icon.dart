import 'dart:math' show pi;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

/// Presentation only. The registration picker uses the outlined variant.
class ShopCategoryIcon extends StatelessWidget {
  const ShopCategoryIcon(
      {super.key, required this.category, required this.color})
      : _outlined = false;

  const ShopCategoryIcon.outlined(
      {super.key, required this.category, required this.color})
      : _outlined = true;

  final String category;
  final Color color;
  final bool _outlined;

  static const _outlineIcons = {
    'Labs': Icons.science_outlined,
    'Opticals': CupertinoIcons.eyeglasses,
    'Jewellery': Icons.diamond_outlined,
    'Study Abroad': Icons.school_outlined,
    'Tailoring': Icons.content_cut_rounded,
    'Medical': Icons.medical_services_outlined,
    'Hardware': Icons.construction_outlined,
    'Furniture': Icons.chair_outlined,
    'Paint': Icons.format_paint_outlined,
    'Auto': Icons.directions_car_outlined,
  };

  static final _outlineShapes = {
    'Hospitals': Path()
      ..addRRect(RRect.fromRectAndRadius(
          const Rect.fromLTWH(2, 2, 20, 20), const Radius.circular(2)))
      ..addRect(const Rect.fromLTWH(6, 6, 3, 4))
      ..addRect(const Rect.fromLTWH(15, 6, 3, 4))
      ..addRect(const Rect.fromLTWH(10, 17, 4, 5))
      ..moveTo(6, 13)
      ..lineTo(9, 13)
      ..moveTo(15, 13)
      ..lineTo(18, 13),
    'Fitness': Path()
      ..moveTo(1, 10)
      ..lineTo(1, 14)
      ..moveTo(5, 6)
      ..lineTo(5, 18)
      ..moveTo(5, 12)
      ..lineTo(19, 12)
      ..moveTo(19, 6)
      ..lineTo(19, 18)
      ..moveTo(23, 10)
      ..lineTo(23, 14),
  };

  static const _icons = {
    'Electronics': Icons.phone_android_rounded,
    'Furniture': Icons.weekend_rounded,
    'Opticals': CupertinoIcons.eyeglasses,
    'Medical': Icons.medical_services_rounded,
    'Hospitals': Icons.local_hospital_outlined,
    'Paint': Icons.palette_rounded,
    'Hardware': Icons.construction_rounded,
    'Study Abroad': Icons.school_rounded,
    'Auto': Icons.directions_car_rounded,
    'Tailoring': Icons.content_cut_rounded,
    'Labs': Icons.science_rounded,
  };

  // The four silhouettes missing from the bundled icon fonts, on a 24px grid.
  static final _shapes = {
    'Jewellery': Path()
      ..addOval(Rect.fromCircle(center: const Offset(12, 14.5), radius: 7.5))
      ..moveTo(10, 7)
      ..lineTo(7.5, 4)
      ..lineTo(9.5, 1.7)
      ..lineTo(14.5, 1.7)
      ..lineTo(16.5, 4)
      ..lineTo(14, 7)
      ..moveTo(10.5, 3)
      ..lineTo(12, 6)
      ..lineTo(13.5, 3),
    'Textiles': Path()
      ..moveTo(8.5, 2.5)
      ..cubicTo(9, 7, 15, 7, 15.5, 2.5)
      ..lineTo(20, 4)
      ..lineTo(24, 10)
      ..lineTo(20, 12.5)
      ..lineTo(18.5, 10)
      ..lineTo(18.5, 21.5)
      ..lineTo(5.5, 21.5)
      ..lineTo(5.5, 10)
      ..lineTo(4, 12.5)
      ..lineTo(0, 10)
      ..lineTo(4, 4)
      ..close(),
    'Bridal': Path()
      ..moveTo(7, 1.5)
      ..lineTo(9, 1.5)
      ..cubicTo(9, 5, 15, 5, 15, 1.5)
      ..lineTo(17, 1.5)
      ..lineTo(18, 5)
      ..lineTo(15, 10)
      ..lineTo(9, 10)
      ..lineTo(6, 5)
      ..close()
      ..moveTo(9, 11)
      ..lineTo(15, 11)
      ..lineTo(21, 21)
      ..quadraticBezierTo(12, 24.5, 3, 21)
      ..close(),
    'Dental': Path()
      ..moveTo(12, 3)
      ..cubicTo(5, -.5, 0, 4, 4, 12)
      ..cubicTo(5.5, 15, 5, 22, 8.5, 22)
      ..cubicTo(11, 22, 9, 14, 12, 14)
      ..cubicTo(15, 14, 13, 22, 15.5, 22)
      ..cubicTo(19, 22, 18.5, 15, 20, 12)
      ..cubicTo(24, 4, 19, -.5, 12, 3)
      ..lineTo(14.5, 4.5),
  };

  @override
  Widget build(BuildContext context) {
    if (_outlined) {
      final icon = _outlineIcons[category];
      if (icon != null) return Icon(icon, color: color, size: 26);
    }
    if (category == 'Beauty') {
      return Center(
        child: SizedBox(
          width: 36,
          height: 32,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Icon(Icons.face_3_rounded, color: color, size: 29),
              Positioned(
                top: 0,
                right: 0,
                child: Icon(Icons.auto_awesome_rounded, color: color, size: 12),
              ),
            ],
          ),
        ),
      );
    }
    if (category == 'Fitness' && !_outlined) {
      return Transform.rotate(
        angle: -pi / 4,
        child: Icon(Icons.fitness_center_rounded, color: color, size: 32),
      );
    }
    final shape = _outlined
        ? _outlineShapes[category] ?? _shapes[category]
        : _shapes[category];
    if (shape == null) {
      return Icon(_icons[category] ?? Icons.storefront_rounded,
          color: color, size: 30);
    }
    return Center(
      child: CustomPaint(
        size: Size.square(_outlined ? 24 : 30),
        painter: _ShopSymbol(shape, color,
            outline:
                _outlined || category == 'Jewellery' || category == 'Dental'),
      ),
    );
  }
}

class _ShopSymbol extends CustomPainter {
  const _ShopSymbol(this.shape, this.color, {required this.outline});
  final Path shape;
  final Color color;
  final bool outline;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24);
    canvas.drawPath(
      shape,
      Paint()
        ..color = color
        ..style = outline ? PaintingStyle.stroke : PaintingStyle.fill
        ..strokeWidth = 1.8
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShopSymbol oldDelegate) =>
      oldDelegate.shape != shape ||
      oldDelegate.color != color ||
      oldDelegate.outline != outline;
}
