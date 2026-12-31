import 'package:flutter/material.dart';
import '../../theme.dart';

class RentalFlowBar extends StatelessWidget {
  const RentalFlowBar({super.key, required this.step});

  final int step;
  static const _labels = ['Locate', 'Category', 'Browse', 'Details', 'Book'];

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, label) in _labels.indexed)
          Expanded(
            child: Semantics(
              label: label,
              selected: i == step,
              excludeSemantics: true,
              child: Column(
                children: [
                  Row(children: [
                    Expanded(
                        child: Divider(
                            color: i == 0
                                ? Colors.transparent
                                : i <= step
                                    ? green
                                    : context.gx.border)),
                    CircleAvatar(
                      radius: 11,
                      backgroundColor: i <= step ? green : context.gx.card2,
                      foregroundColor:
                          i <= step ? context.gx.card : context.gxMutedInk,
                      child: i < step
                          ? const Icon(Icons.check, size: 14)
                          : Text('${i + 1}',
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                    Expanded(
                        child: Divider(
                            color: i == _labels.length - 1
                                ? Colors.transparent
                                : i < step
                                    ? green
                                    : context.gx.border)),
                  ]),
                  const SizedBox(height: 4),
                  Text(label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontWeight:
                            i == step ? FontWeight.w800 : FontWeight.w500,
                        fontSize: 11,
                        color: i <= step ? green : context.gxMutedInk,
                      )),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
