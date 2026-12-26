import 'package:flutter/material.dart';

/// Position context shared by the candidate and employer wizards.
class HiringPositionHeading extends StatelessWidget {
  const HiringPositionHeading(this.title, {super.key, this.pinned = false});

  final String title;
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Text(
      title,
      style: theme.textTheme.titleMedium?.copyWith(
        color: theme.colorScheme.primary,
        fontWeight: FontWeight.w700,
      ),
      maxLines: pinned ? 2 : null,
      overflow: pinned ? TextOverflow.ellipsis : null,
    );
    return Semantics(
      header: true,
      child: pinned
          ? Tooltip(message: title, excludeFromSemantics: true, child: heading)
          : heading,
    );
  }
}
