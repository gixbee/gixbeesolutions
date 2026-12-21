import 'package:flutter/material.dart';

import '../../theme.dart';

const _options = {
  'local': (
    label: 'Local',
    description: 'Driving within the city and nearby areas.',
  ),
  'long_distance': (
    label: 'Long Distance',
    description:
        'Driving between cities, districts or states, including extended trips.',
  ),
};

Set<String> readDrivingPreferences(Object? value) =>
    value is List ? _options.keys.where(value.contains).toSet() : <String>{};

String drivingPreferencesLabel(Set<String> value) => _options.entries
    .where((entry) => value.contains(entry.key))
    .map((entry) => entry.value.label)
    .join(', ');

/// Controlled by the enclosing form so edits, drafts and position changes
/// always render the same values that will be submitted.
class DrivingPreferences extends StatelessWidget {
  const DrivingPreferences({
    super.key,
    required this.employer,
    required this.value,
    required this.onChanged,
  });

  final bool employer;
  final Set<String> value;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CustomPaint(
              size: const Size.square(29),
              painter: _DrivingIcon(context.gxSuccessInk),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Driving Preferences',
                      style: TextStyle(
                          color: context.gx.ink,
                          fontSize: 18,
                          height: 1.2,
                          fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(
                    employer
                        ? 'Select all types of driving work available for this job.'
                        : 'Select all types of driving work you are willing to accept.',
                    style: TextStyle(
                        color: context.gx.ink, fontSize: 13, height: 1.35),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final width = constraints.maxWidth / scale;
          final stack = width < 324;
          final cards = [
            for (final key in _options.keys)
              _card(context, key, compact: !stack && width < 460),
          ];
          if (stack) {
            return Column(spacing: 8, children: cards);
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 47, child: cards.first),
                const SizedBox(width: 10),
                Expanded(flex: 53, child: cards.last),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _card(BuildContext context, String key, {required bool compact}) {
    final option = _options[key]!;
    final selected = value.contains(key);
    final green = context.gxSuccessInk;
    final icon = CircleAvatar(
      radius: compact ? 13 : 19,
      backgroundColor: green.withValues(alpha: 0.10),
      child: key == 'local'
          ? Icon(Icons.location_on_outlined,
              size: compact ? 21 : 29, color: green)
          : CustomPaint(
              size: Size.square(compact ? 17 : 24),
              painter: _DrivingIcon(green, road: true),
            ),
    );
    final heading = Row(
      children: [
        if (compact) ...[icon, const SizedBox(width: 5)],
        Expanded(
          child: Text(option.label,
              style: TextStyle(
                  color: context.gx.ink,
                  fontSize: compact ? 14 : 16,
                  height: 1.2,
                  fontWeight: FontWeight.w800)),
        ),
        Icon(
          selected
              ? Icons.check_circle_rounded
              : Icons.check_box_outline_blank_rounded,
          color: selected ? green : context.gxMutedInk,
          size: 20,
        ),
      ],
    );
    return Semantics(
      checked: selected,
      child: Material(
        color: selected ? context.gxSuccessSurface : context.gx.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? green : context.gxMutedInk.withValues(alpha: 0.4),
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            final next = {...value};
            selected ? next.remove(key) : next.add(key);
            onChanged(next);
          },
          child: Padding(
            padding: EdgeInsets.all(compact ? 9 : 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!compact) ...[icon, const SizedBox(width: 9)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      heading,
                      const SizedBox(height: 5),
                      Text(option.description,
                          style: TextStyle(
                              color: context.gx.ink,
                              fontSize: 13,
                              height: 1.3)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DrivingIcon extends CustomPainter {
  const _DrivingIcon(this.color, {this.road = false});

  final Color color;
  final bool road;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2.4;
    if (road) {
      canvas.drawLine(const Offset(8, 2), const Offset(2, 22), pen);
      canvas.drawLine(const Offset(16, 2), const Offset(22, 22), pen);
      for (final y in [2.0, 10.0, 18.0]) {
        canvas.drawLine(Offset(12, y), Offset(12, y + 4), pen);
      }
    } else {
      canvas.drawCircle(const Offset(12, 12), 10.5, pen);
      canvas.drawCircle(const Offset(12, 13), 3.1, pen);
      canvas.drawLine(const Offset(2, 11), const Offset(9, 12), pen);
      canvas.drawLine(const Offset(22, 11), const Offset(15, 12), pen);
      canvas.drawLine(const Offset(12, 16), const Offset(12, 22), pen);
    }
  }

  @override
  bool shouldRepaint(_DrivingIcon oldDelegate) =>
      oldDelegate.color != color || oldDelegate.road != road;
}
