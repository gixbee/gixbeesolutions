import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';

import 'business_listing_page.dart';
import 'hiring_business_details_screen.dart';
import 'hiring_listing.dart';

/// Step between List My Business and Business Details for hiring units.
class HiringEmployerTypeScreen extends StatefulWidget {
  const HiringEmployerTypeScreen({super.key});

  @override
  State<HiringEmployerTypeScreen> createState() =>
      _HiringEmployerTypeScreenState();
}

class _HiringEmployerTypeScreenState extends State<HiringEmployerTypeScreen> {
  HiringEmployerKind? _kind;

  void _proceed() {
    final kind = _kind;
    if (kind == null) return;
    Navigator.push(
      context,
      ModuleRoute.business(
        builder: (_) => HiringBusinessDetailsScreen(employerKind: kind),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => BusinessListingPage(
        title: 'How do you hire?',
        step: 'Step 1 of 3',
        actionLabel: 'Continue',
        onContinue: _kind == null ? null : _proceed,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            const Text('Choose the option that best describes your business.'),
            for (final kind in HiringEmployerKind.values)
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
