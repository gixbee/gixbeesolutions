import 'package:flutter/material.dart';

import '../../theme.dart';

const _descriptions = {
  'FT': 'Regular, full-day work',
  'PT': 'Work for a few hours daily',
  'INTERN': 'For training and learning',
  'CONTRACT': 'For a fixed period',
  'GIG': 'A single job or short-term task',
};

const _icons = {
  'FT': Icons.work_outline,
  'PT': Icons.schedule,
  'INTERN': Icons.school_outlined,
  'CONTRACT': Icons.description_outlined,
  'GIG': Icons.flash_on_outlined,
};

const _minimumDailyHours = {'FT': 8, 'PT': 4};

/// Employment type cards backed by the hiring catalogue.
class HiringEmploymentCards extends StatelessWidget {
  const HiringEmploymentCards({
    super.key,
    required this.types,
    required this.selectedCode,
    required this.onSelect,
    this.showMinimumHours = false,
    this.includeInactiveSelection = false,
  });

  final List<Map<String, dynamic>> types;
  final String? selectedCode;
  final ValueChanged<String> onSelect;
  final bool showMinimumHours;
  final bool includeInactiveSelection;

  @override
  Widget build(BuildContext context) {
    final active = types
        .where((type) =>
            type['isActive'] != false ||
            (includeInactiveSelection && type['code'] == selectedCode))
        .toList();
    if (active.isEmpty) {
      return Text(
        'No employment types available.',
        style: TextStyle(color: context.gx.ink.withValues(alpha: 0.55)),
      );
    }

    Widget card(Map<String, dynamic> type) {
      final code = '${type['code']}';
      final selected = selectedCode == code;
      final label = '${type['label']}';
      final desc = _descriptions[code];
      final icon = _icons[code] ?? Icons.badge_outlined;
      return _EmploymentCard(
        label: label,
        description: desc,
        minimumDailyHours: showMinimumHours ? _minimumDailyHours[code] : null,
        icon: icon,
        selected: selected,
        onTap: () => onSelect(code),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final minimumWidth =
            88 * MediaQuery.textScalerOf(context).scale(13) / 13;
        final columns = ((constraints.maxWidth + 10) / (minimumWidth + 10))
            .floor()
            .clamp(1, 3)
            .toInt();
        return Column(
          children: [
            for (var start = 0; start < active.length; start += columns) ...[
              if (start > 0) const SizedBox(height: 10),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var offset = 0; offset < columns; offset++)
                      if (start + offset < active.length ||
                          showMinimumHours) ...[
                        if (offset > 0) const SizedBox(width: 10),
                        Expanded(
                          child: start + offset < active.length
                              ? card(active[start + offset])
                              : const SizedBox.shrink(),
                        ),
                      ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _EmploymentCard extends StatelessWidget {
  const _EmploymentCard({
    required this.label,
    required this.description,
    required this.minimumDailyHours,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String? description;
  final int? minimumDailyHours;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final border = selected ? context.gxSuccessInk : context.gx.border;
    return Material(
      color: selected ? context.gxSuccessSurface : context.gx.card,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border, width: selected ? 2 : 1),
          ),
          child: Stack(
            alignment: Alignment.topCenter,
            clipBehavior: Clip.none,
            children: [
              if (selected)
                Positioned(
                  top: -6,
                  right: -4,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: const BoxDecoration(
                      color: GixbeeTheme.greenAction,
                      shape: BoxShape.circle,
                    ),
                    child:
                        const Icon(Icons.check, size: 14, color: Colors.white),
                  ),
                ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.gxSuccessInk.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child:
                            Icon(icon, color: context.gxSuccessInk, size: 22),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                      color: selected ? context.gxSuccessInk : context.gx.ink,
                    ),
                  ),
                  if (description != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      description!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.25,
                        color: context.gxMutedInk,
                      ),
                    ),
                  ],
                  if (minimumDailyHours case final hours?) ...[
                    const SizedBox(height: 8),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.gxSuccessInk.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 5),
                        child: Text(
                          'Minimum $hours hours per day',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: context.gxSuccessInk,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
