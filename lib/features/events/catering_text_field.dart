import 'package:flutter/material.dart';

/// The catalogue API counts Unicode scalar values. Use the same units in the
/// counter and validation, including for Malayalam and supplementary symbols.
class CateringTextField extends StatelessWidget {
  const CateringTextField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.maxLines = 1,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final int maxLines;
  final ValueChanged<String>? onChanged;

  static const nameLimit = 150;
  static const descriptionLimit = 3000;

  static String? validate(String name, String description) {
    if (name.trim().isEmpty || name.trim().runes.length > nameLimit) {
      return 'Enter a name of 1–$nameLimit characters.';
    }
    if (description.trim().runes.length > descriptionLimit) {
      return 'Keep the description to $descriptionLimit characters or fewer.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final limit = maxLines == 1 ? nameLimit : descriptionLimit;
    return TextField(
      controller: controller,
      maxLines: maxLines,
      maxLength: limit,
      onChanged: onChanged,
      buildCounter: (context,
          {required currentLength, required isFocused, required maxLength}) {
        final count = controller.text.runes.length;
        return Text(
          '$count/$limit',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color:
                    count > limit ? Theme.of(context).colorScheme.error : null,
              ),
        );
      },
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border: const OutlineInputBorder(),
      ),
    );
  }
}
