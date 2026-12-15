import 'package:flutter/material.dart';

/// Small groups of equal-width actions. A row grows to fit its tallest
/// label and switches to fewer columns as the user's font size increases.
class GxActionGrid extends StatelessWidget {
  const GxActionGrid({
    super.key,
    required this.children,
    this.maxColumns = 2,
    this.minTileWidth = 130,
    this.gap = 10,
  });

  final List<Widget> children;
  final int maxColumns;
  final double minTileWidth;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(builder: (context, constraints) {
      final columns =
          ((constraints.maxWidth + gap) / (minTileWidth * scale + gap))
              .floor()
              .clamp(1, maxColumns)
              .toInt();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < children.length; i += columns) ...[
            if (i > 0) SizedBox(height: gap),
            if (columns == 1)
              children[i]
            else
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (int j = 0; j < columns; j++) ...[
                      if (j > 0) SizedBox(width: gap),
                      Expanded(
                        child: i + j < children.length
                            ? children[i + j]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ],
      );
    });
  }
}
