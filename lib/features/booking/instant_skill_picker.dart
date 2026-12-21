import 'package:flutter/material.dart';
import '../../shared/widgets/gx_action_grid.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../theme.dart';
import '../jobs/pro_skill_taxonomy.dart';

const driverRequirementLabel = 'Other Vehicle / Special Requirement';

class InstantSkillPicker extends StatelessWidget {
  const InstantSkillPicker({
    super.key,
    required this.trade,
    required this.skills,
    required this.selectedIds,
    required this.other,
    required this.onToggle,
    required this.onOther,
    this.driverRequirement,
  });

  final String trade;
  final List<ProSkill> skills;
  final Set<String> selectedIds;
  final bool other;
  final ValueChanged<ProSkill> onToggle;
  final VoidCallback onOther;
  final Widget? driverRequirement;

  @override
  Widget build(BuildContext context) {
    final tradeKey = trade.trim().toLowerCase();
    final isDriver = tradeKey == 'driver';
    final hint = switch (tradeKey) {
      'driver' =>
        'You provide the vehicle. We provide the professional driver.',
      'nurse' => 'Not a replacement for ambulance or hospital emergency.',
      _ => null,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Select skill(s)',
            style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: context.gx.ink)),
        const SizedBox(height: 6),
        Text(
          skills.isNotEmpty
              ? 'Choose one or more. Only professionals with every selected '
                  'skill will be notified.'
              : isDriver
                  ? 'Enter your vehicle type or special driving requirement.'
                  : 'Choose Other and describe what you need.',
          style:
              TextStyle(color: context.gxMutedInk, fontSize: 13, height: 1.4),
        ),
        if (hint != null) ...[
          const SizedBox(height: 8),
          Text(hint,
              style: TextStyle(
                  color: context.gx.ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w700)),
        ],
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.gxSuccessSurface,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('LABOUR ONLY · HOURLY',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.9,
                      color: context.gxSuccessInk)),
              const SizedBox(height: 5),
              Text(
                'Gixbee Instant Help = hourly labour only. Extra materials / '
                'spare parts / equipment / chemicals / gas / groceries / kit: '
                'you can give them, or professional brings them and you pay '
                'that cost. Finalize on call after a professional is assigned.',
                style:
                    TextStyle(color: context.gx.ink, fontSize: 13, height: 1.4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (skills.isNotEmpty) ...[
          GxActionGrid(
            children: [
              for (final skill in skills)
                _choice(
                  context,
                  title: skill.label,
                  subtitle: skill.description,
                  checked: selectedIds.contains(skill.id),
                  onTap: () => onToggle(skill),
                ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        _choice(
          context,
          title: isDriver ? driverRequirementLabel : 'Other',
          subtitle: isDriver
              ? 'Your request will be shared with all nearby Driver professionals.'
              : 'Type your issue · goes to all nearby '
                  '${tradeDisplayName(trade)} professionals. '
                  'Selecting this clears other skills.',
          input: driverRequirement,
          checked: other,
          isOther: true,
          onTap: onOther,
        ),
      ],
    );
  }

  Widget _choice(
    BuildContext context, {
    required String title,
    required String subtitle,
    required bool checked,
    required VoidCallback onTap,
    bool isOther = false,
    Widget? input,
  }) {
    final accent = isOther ? context.gxWarningInk : context.gxSuccessInk;
    return Semantics(
      checked: checked,
      child: GxPressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
                accent.withValues(alpha: checked ? 0.16 : 0.04),
                context.gx.card),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: checked ? accent : accent.withValues(alpha: 0.48),
              width: 1.5,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (input != null) ...[
                    Icon(Icons.directions_car_rounded, size: 22, color: accent),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: isOther ? accent : context.gx.ink)),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(subtitle,
                              style: TextStyle(
                                  color: context.gxMutedInk,
                                  fontSize: 12,
                                  height: 1.35)),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    checked
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: 19,
                    color: accent,
                  ),
                ],
              ),
              if (input != null) ...[
                const SizedBox(height: 10),
                input,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
