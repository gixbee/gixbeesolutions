import 'package:flutter/material.dart';

import '../../theme.dart';

/// Green selected / themed unselected chip used across Hire Employee steps.
class HiringWizardChip extends StatelessWidget {
  const HiringWizardChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) {
    final gx = context.gx;
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: onSelected,
      shape: const StadiumBorder(),
      side: BorderSide(color: selected ? GixbeeTheme.greenAction : gx.border),
      backgroundColor: gx.card,
      selectedColor: GixbeeTheme.greenAction,
      showCheckmark: true,
      checkmarkColor: gx.onAccent,
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w700,
        color: selected ? gx.onAccent : gx.ink.withValues(alpha: 0.85),
      ),
    );
  }
}

/// Outlined add action — one [Icons.add], no “+” in the label string.
class HiringAddButton extends StatelessWidget {
  const HiringAddButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 42),
        foregroundColor: context.gxSuccessInk,
        side: BorderSide(color: context.gxSuccessInk),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.add, size: 18),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
