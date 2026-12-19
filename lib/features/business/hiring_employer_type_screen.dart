import 'package:flutter/material.dart';

import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/module_route.dart';
import 'business_listing_page.dart';
import 'hiring_business_details_screen.dart';
import 'hiring_illustration.dart';
import 'hiring_listing.dart';

/// Step between List My Business and Business Details for hiring units.
class HiringEmployerTypeScreen extends StatefulWidget {
  const HiringEmployerTypeScreen({super.key});

  @override
  State<HiringEmployerTypeScreen> createState() =>
      _HiringEmployerTypeScreenState();
}

class _HiringEmployerTypeScreenState extends State<HiringEmployerTypeScreen> {
  static final _kinds =
      HiringEmployerKind.values.where((kind) => kind.enabled).toList();
  HiringEmployerKind? _kind = _kinds.length == 1 ? _kinds.single : null;

  void _proceed() {
    final kind = _kind;
    if (kind == null || !kind.enabled) return;
    Navigator.push(
      context,
      ModuleRoute.business(
        builder: (_) => HiringBusinessDetailsScreen(employerKind: kind),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => BusinessListingPage(
        title: 'Hiring Business',
        step: 'Step 1 of 2',
        useSurfaceBackground: true,
        actionLabel: 'Continue',
        onContinue: _kind == null ? null : _proceed,
        content: _kinds.length == 1
            ? _EmployerIntro(kind: _kinds.single)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  const Text(
                      'Choose the option that best describes your business.'),
                  for (final kind in _kinds)
                    BusinessChoiceCard(
                      icon: kind == HiringEmployerKind.direct
                          ? Icons.apartment_rounded
                          : Icons.groups_outlined,
                      title: kind.cardTitle,
                      subtitle: kind.cardSubtitle,
                      isSelected: _kind == kind,
                      onTap: () => setState(() => _kind = kind),
                    ),
                ],
              ),
      );
}

class _EmployerIntro extends StatelessWidget {
  const _EmployerIntro({required this.kind});
  final HiringEmployerKind kind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final height = MediaQuery.sizeOf(context).height;
    final gap = ((height - 450) / 9).clamp(12.0, 44.0);
    final description = theme.textTheme.bodyLarge?.copyWith(
      color: cs.onSurfaceVariant,
      height: 1.35,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: height < 590 ? 0 : gap * 2),
        SizedBox(
          height: (height * .22).clamp(105.0, 178.0),
          child: const FittedBox(child: HiringIllustration()),
        ),
        SizedBox(height: gap),
        Text(
          'Hire employees for your business',
          textAlign: TextAlign.center,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -.4,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'Find suitable candidates for your hiring requirements through Gixbee.',
            textAlign: TextAlign.center,
            style: description,
          ),
        ),
        SizedBox(height: gap * 1.35),
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: Color.lerp(cs.surface, cs.primaryContainer, .55),
            border: Border.all(color: cs.primary),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.apartment_rounded,
                    size: 40, color: businessAccent(context)),
                SizedBox(
                  height: 52,
                  child: VerticalDivider(width: 30, color: cs.outlineVariant),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(kind.cardTitle,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: cs.primary,
                          )),
                      const SizedBox(height: 4),
                      Text(kind.cardSubtitle, style: description),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
