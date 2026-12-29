import 'package:flutter/material.dart';

import '../../shared/models/business.dart';
import '../../shared/widgets/module_route.dart';
import 'business_subscription_screen.dart';

/// Contextual quota guidance belongs next to the restricted action.
class ShopPlanNotice extends StatelessWidget {
  const ShopPlanNotice(
      {super.key,
      required this.business,
      required this.message,
      this.suggestedPlan});
  final Business business;
  final String message;
  final String? suggestedPlan;

  @override
  Widget build(BuildContext context) => Card(
        color: Theme.of(context).colorScheme.primaryContainer,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(message),
              TextButton.icon(
                  onPressed: () => Navigator.of(context).push(
                      ModuleRoute<void>.business(
                          builder: (_) =>
                              ShopSubscriptionScreen(business: business))),
                  icon: const Icon(Icons.workspace_premium_outlined),
                  label: Text((suggestedPlan ?? '').isEmpty ||
                          business.status != 'VERIFIED'
                      ? 'View shop plans'
                      : 'Upgrade to $suggestedPlan')),
            ])),
      );
}

class ShopSubscriptionScreen extends BusinessSubscriptionScreen {
  const ShopSubscriptionScreen({super.key, required super.business});
}
