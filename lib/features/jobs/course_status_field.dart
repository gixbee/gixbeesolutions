import 'package:flutter/material.dart';

import 'qualification_marks.dart';

class CourseStatusField extends StatelessWidget {
  const CourseStatusField({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final String? value;
  final ValueChanged<String> onChanged;

  Future<void> _select(BuildContext context) async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text('Select course status',
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            for (final option in qualificationCourseStatuses.entries) ...[
              const Divider(height: 1),
              ListTile(
                title: Text(option.value),
                selected: option.key == value,
                trailing: option.key == value ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(context, option.key),
              ),
            ],
          ],
        ),
      ),
    );
    if (context.mounted && selected != null && selected != value) {
      onChanged(selected);
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: InkWell(
          onTap: () => _select(context),
          child: InputDecorator(
            decoration: const InputDecoration(
              labelText: 'Course status (required)',
              suffixIcon: Icon(Icons.arrow_drop_down),
            ),
            child: Text(
                qualificationCourseStatuses[value] ?? 'Select course status'),
          ),
        ),
      );
}
