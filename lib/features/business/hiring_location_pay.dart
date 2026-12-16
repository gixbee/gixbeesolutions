import 'package:flutter/material.dart';

import '../../theme.dart';

/// ₹ label suffix for catalogue salary-period codes.
String hiringSalaryUnitLabel(String code) {
  switch (code) {
    case 'HOURLY':
      return 'hour';
    case 'DAILY':
      return 'day';
    case 'WEEKLY':
      return 'week';
    case 'MONTHLY':
      return 'month';
    case 'PER_JOB':
      return 'job';
    default:
      return code.toLowerCase();
  }
}

const _workModes = {
  'ONSITE': (
    'Work at location',
    Icons.home_outlined,
    Color(0xFF12B76A),
  ),
  'HYBRID': (
    'Office + remote',
    Icons.apartment_outlined,
    GixbeeTheme.accentBlue,
  ),
  'REMOTE': (
    'Work remotely',
    Icons.laptop_mac_outlined,
    Color(0xFF7A5AF8),
  ),
};

const _periodIcons = {
  'HOURLY': Icons.schedule,
  'DAILY': Icons.calendar_today_outlined,
  'WEEKLY': Icons.date_range_outlined,
  'MONTHLY': Icons.calendar_month_outlined,
  'PER_JOB': Icons.work_outline,
};

const defaultWorkSchedule = 'DAY';
const workScheduleLabels = {
  'DAY': 'Day-Time Job',
  'SHIFT': 'Shift-Based Job',
  'NIGHT': 'Night-Time Job',
};

class HiringFieldCaption extends StatelessWidget {
  const HiringFieldCaption(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: context.gx.ink.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}

class WorkScheduleChoices extends StatelessWidget {
  const WorkScheduleChoices({
    super.key,
    required this.selected,
    required this.onSelect,
    this.includeAny = false,
  });

  final String selected;
  final ValueChanged<String> onSelect;
  final bool includeAny;

  @override
  Widget build(BuildContext context) {
    final labels = {
      if (includeAny) '': 'Any schedule',
      ...workScheduleLabels,
    };
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final schedule in labels.entries)
          ChoiceChip(
            label: Text(schedule.value),
            selected: selected == schedule.key,
            onSelected: (value) {
              if (value) onSelect(schedule.key);
            },
          ),
      ],
    );
  }
}

String hiringWorkModeLabel(String code) {
  switch (code) {
    case 'ONSITE':
      return 'Onsite';
    case 'HYBRID':
      return 'Hybrid';
    case 'REMOTE':
      return 'Remote';
    default:
      return code;
  }
}

class HiringWorkModeCards extends StatelessWidget {
  const HiringWorkModeCards({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  final String selected;
  final ValueChanged<String> onSelect;

  static void showInfo(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Work mode'),
        content: const Text(
          'Onsite and hybrid jobs use your chosen location to find nearby matches. '
          'Remote jobs do not require a workplace address.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _HiringFieldTitle(label: 'Work mode', onInfo: () => showInfo(context)),
        const SizedBox(height: 6),
        LayoutBuilder(builder: (context, constraints) {
          // Keep the three equal cards together until a larger font needs
          // more room for a readable title and the selected checkmark.
          final minimumCardWidth =
              88 * MediaQuery.textScalerOf(context).scale(13) / 13;
          final stacked = constraints.maxWidth < 16 + 3 * minimumCardWidth;
          final cards = [
            for (final mode in _workModes.entries)
              _WorkModeCard(
                title: hiringWorkModeLabel(mode.key),
                subtitle: mode.value.$1,
                icon: mode.value.$2,
                tint: mode.value.$3,
                selected: selected == mode.key,
                onTap: () => onSelect(mode.key),
                stacked: stacked,
              ),
          ];
          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: cards,
            );
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [for (final card in cards) Expanded(child: card)],
            ),
          );
        }),
      ],
    );
  }
}

class _HiringFieldTitle extends StatelessWidget {
  const _HiringFieldTitle({required this.label, required this.onInfo});

  final String label;
  final VoidCallback onInfo;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Flexible(
          child: Text(label,
              style: TextStyle(
                  fontWeight: FontWeight.w800, color: context.gx.ink)),
        ),
        IconButton(
          tooltip: 'About ${label.toLowerCase()}',
          onPressed: onInfo,
          icon: Icon(Icons.info_outline, size: 20, color: context.gxMutedInk),
        ),
      ],
    );
  }
}

class _WorkModeCard extends StatelessWidget {
  const _WorkModeCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tint,
    required this.selected,
    required this.onTap,
    required this.stacked,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color tint;
  final bool selected;
  final VoidCallback onTap;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final alignment = stacked ? TextAlign.start : TextAlign.center;
    final symbol = CircleAvatar(
      radius: 17,
      backgroundColor: tint.withValues(alpha: 0.12),
      child: Icon(icon, color: tint, size: 19),
    );
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          stacked ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        Text(
          title,
          textAlign: alignment,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 13,
            color: selected ? context.gxSuccessInk : context.gx.ink,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          subtitle,
          textAlign: alignment,
          style: TextStyle(
            fontSize: 11.5,
            height: 1.25,
            color: context.gxMutedInk,
          ),
        ),
      ],
    );
    const check = CircleAvatar(
      radius: 9,
      backgroundColor: GixbeeTheme.greenAction,
      child: Icon(Icons.check, size: 13, color: Colors.white),
    );
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: selected ? context.gxSuccessSurface : context.gx.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
              color: selected ? context.gxSuccessInk : context.gx.border,
              width: selected ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: stacked
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    spacing: 10,
                    children: [
                      symbol,
                      Expanded(child: label),
                      selected ? check : const SizedBox(width: 18),
                    ],
                  ),
                )
              : Stack(
                  fit: StackFit.passthrough,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 12, 6, 10),
                      child: Column(
                        children: [symbol, const SizedBox(height: 8), label],
                      ),
                    ),
                    if (selected)
                      const PositionedDirectional(top: 6, end: 6, child: check),
                  ],
                ),
        ),
      ),
    );
  }
}

class HiringSalaryPeriodChips extends StatelessWidget {
  const HiringSalaryPeriodChips({
    super.key,
    required this.periods,
    required this.selectedCode,
    required this.onSelect,
  });

  final List<Map<String, dynamic>> periods;
  final String selectedCode;
  final ValueChanged<String> onSelect;

  static void showInfo(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pay frequency'),
        content: const Text(
          'Choose how you quote salary. Changing frequency updates the ₹ labels only — '
          'amounts are not converted automatically. Enter values in the selected period.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = periods.where((p) => p['isActive'] != false).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _HiringFieldTitle(
            label: 'Pay frequency', onInfo: () => showInfo(context)),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.start,
            children: [
              for (final p in active)
                _PeriodChip(
                  code: '${p['code']}',
                  label: '${p['label']}',
                  selected: selectedCode == '${p['code']}',
                  onTap: () => onSelect('${p['code']}'),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PeriodChip extends StatelessWidget {
  const _PeriodChip({
    required this.code,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String code;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = _periodIcons[code] ?? Icons.payments_outlined;
    return Material(
      color: selected ? GixbeeTheme.greenAction : context.gx.card,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: selected ? context.gxSuccessInk : context.gx.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? Colors.white : context.gxMutedInk,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : context.gx.ink,
                  ),
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 4),
                const Icon(Icons.check, size: 14, color: Colors.white),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class HiringMatchEstimateCard extends StatelessWidget {
  const HiringMatchEstimateCard({
    super.key,
    required this.estimating,
    required this.error,
    required this.estimated,
    required this.onRetry,
  });

  final bool estimating;
  final String? error;
  final int? estimated;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: context.gxSuccessSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.gxSuccessInk.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          CircleAvatar(
            radius: 24,
            backgroundColor: GixbeeTheme.accentBlue.withValues(alpha: 0.12),
            child: estimating
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(Icons.people_alt_outlined, color: context.gxInfoInk),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (estimating)
                  Text(
                    'Updating estimate…',
                    style: TextStyle(
                        fontWeight: FontWeight.w700, color: context.gx.ink),
                  )
                else if (error != null) ...[
                  Text(
                    error!,
                    style: TextStyle(
                        fontWeight: FontWeight.w700, color: context.gx.ink),
                  ),
                  TextButton(onPressed: onRetry, child: const Text('Retry')),
                ] else if (estimated == null)
                  Text(
                    'Set location and salary to see an estimate',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: context.gxMutedInk,
                    ),
                  )
                else ...[
                  Text(
                    '$estimated',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w900,
                      height: 1,
                      color: context.gxSuccessInk,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    estimated == 0
                        ? 'No candidates match these requirements yet'
                        : 'candidates match your requirement',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: context.gx.ink.withValues(alpha: 0.72),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
