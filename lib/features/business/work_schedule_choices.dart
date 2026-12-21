import 'package:flutter/material.dart';

import '../../shared/models/work_schedule.dart';
import '../../theme.dart';

const defaultWorkSchedule = 'DAY';
const _examples = {
  'DAY': (Icons.wb_sunny_rounded, '(e.g. 8 AM – 5 PM)'),
  'SHIFT': (Icons.sync_rounded, '(Rotational Shifts)'),
  'NIGHT': (Icons.nightlight_outlined, '(e.g. 8 PM – 6 AM)'),
};

String? workScheduleListLabel(Iterable<String> codes) {
  final labels = workScheduleLabels.entries
      .where((e) => codes.contains(e.key))
      .map((e) => e.value);
  return labels.isEmpty ? null : labels.join(', ');
}

String? workSchedulesLabel(Map? fields) =>
    workScheduleListLabel(readWorkSchedules(fields));

class WorkScheduleChoices extends StatelessWidget {
  const WorkScheduleChoices({
    super.key,
    required this.selected,
    required this.onSelect,
    this.employer = false,
  });

  final Set<String> selected;
  final ValueChanged<String> onSelect;
  final bool employer;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    final heading = Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.calendar_today_outlined, color: green, size: 22),
      const SizedBox(width: 8),
      Flexible(
        child: Text('Work Schedule',
            style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: context.gx.ink)),
      ),
    ]);
    final instruction = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: context.gxSuccessSurface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        employer
            ? 'Select one or more shifts available for this job.'
            : 'Select one or more shifts you are willing to work.',
        style:
            TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: green),
      ),
    );
    return LayoutBuilder(builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
      final stacked = constraints.maxWidth < 3 * 98 * scale + 16;
      final cards = [
        for (final option in workScheduleLabels.entries)
          _ScheduleCard(
            code: option.key,
            title: option.value,
            selected: selected.contains(option.key),
            stacked: stacked,
            compact: !stacked && constraints.maxWidth < 3 * 132 * scale + 16,
            onTap: () => onSelect(option.key),
          ),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
              spacing: 16,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [heading, instruction]),
          const SizedBox(height: 10),
          if (stacked)
            Column(spacing: 8, children: cards)
          else
            Table(
              defaultVerticalAlignment:
                  TableCellVerticalAlignment.intrinsicHeight,
              children: [
                TableRow(children: [
                  for (final card in cards)
                    Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: card),
                ]),
              ],
            ),
          if (selected.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Select at least one work schedule.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ],
      );
    });
  }
}

class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({
    required this.code,
    required this.title,
    required this.selected,
    required this.stacked,
    required this.compact,
    required this.onTap,
  });

  final String code;
  final String title;
  final bool selected;
  final bool stacked;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, example) = _examples[code]!;
    final green = context.gxSuccessInk;
    final symbol = Icon(icon, color: green, size: 28);
    final check = Icon(
      selected
          ? Icons.check_box_rounded
          : Icons.check_box_outline_blank_rounded,
      color: selected ? green : context.gxMutedInk,
      size: 21,
    );
    final alignment = stacked ? TextAlign.start : TextAlign.center;
    // Keep the three titles aligned and avoid splitting a time from AM/PM.
    final labels = ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: compact
                ? MediaQuery.textScalerOf(context).scale(82)
                : double.infinity),
        child: Column(
          crossAxisAlignment:
              stacked ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          children: [
            Text(title,
                textAlign: alignment,
                style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: context.gx.ink,
                    height: 1.2)),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: BoxConstraints(
                  maxWidth: compact
                      ? MediaQuery.textScalerOf(context).scale(70)
                      : double.infinity),
              child: Text(example,
                  textAlign: alignment,
                  style: TextStyle(
                      color: context.gxMutedInk,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      height: 1.25)),
            ),
          ],
        ));
    return Semantics(
      checked: selected,
      child: Material(
        color: selected ? context.gxSuccessSurface : context.gx.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
              color:
                  selected ? green : context.gxMutedInk.withValues(alpha: 0.45),
              width: selected ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: stacked ? 12 : 6, vertical: 10),
            child: stacked
                ? Row(
                    spacing: 10,
                    children: [symbol, Expanded(child: labels), check])
                : Column(spacing: 6, children: [
                    Stack(children: [
                      Center(child: symbol),
                      Align(alignment: Alignment.topRight, child: check),
                    ]),
                    labels,
                  ]),
          ),
        ),
      ),
    );
  }
}
