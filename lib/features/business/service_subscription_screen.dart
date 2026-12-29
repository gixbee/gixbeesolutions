import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/models/business_subscription.dart';
import '../../shared/models/service_subscription.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import 'business_subscription_screen.dart';

export '../../shared/models/service_subscription.dart';

class ServiceSubscriptionScreen extends BusinessSubscriptionScreen {
  const ServiceSubscriptionScreen({super.key, required super.business});
}

Future<void> _openPlans(BuildContext context, Business business) =>
    Navigator.of(context).push(ModuleRoute<void>.business(
        builder: (_) => ServiceSubscriptionScreen(business: business)));

class ServicePlanNotice extends StatelessWidget {
  const ServicePlanNotice({
    super.key,
    required this.business,
    required this.subscription,
    required this.feature,
  });

  final Business business;
  final ServiceSubscription subscription;
  final ServiceFeature feature;

  @override
  Widget build(BuildContext context) {
    final upgrade = subscription.upgradeFor(feature);
    return Card(
      margin: EdgeInsets.zero,
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline),
            const SizedBox(height: 8),
            Text(subscription.limitMessage(feature)),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: () => _openPlans(context, business),
                child: Text(upgrade == null || business.status != 'VERIFIED'
                    ? 'View service plans'
                    : 'Upgrade to ${upgrade.name}')),
          ],
        ),
      ),
    );
  }
}

/// Use the current business-wide usage before entering an editor or starting
/// an upload. The server checks again atomically when the change is saved.
Future<bool> allowServiceFeature(BuildContext context, WidgetRef ref,
    Business business, ServiceFeature feature,
    {int delta = 0, String? userId}) async {
  if (business.type != 'SERVICE') return true;
  try {
    final sub = await ref
        .read(businessRepositoryProvider)
        .serviceSubscription(business.id);
    if (!context.mounted) return false;
    if (sub.allows(feature, delta: delta, userId: userId)) return true;
    final next = sub.upgradeFor(feature, delta: delta);
    await _explainLimit(
        context, business, sub.limitMessage(feature, delta: delta), next);
  } catch (error) {
    if (context.mounted) {
      showGxSnack(context, apiErrorMessage(error), type: GxSnackType.error);
    }
  }
  return false;
}

/// Handles expiry, plan changes and races with other users after a form opened.
Future<bool> handleServiceRestriction(BuildContext context, WidgetRef ref,
    Business business, Object error) async {
  final message = apiErrorMessage(error);
  if (business.type != 'SERVICE' || !message.startsWith('Service plan:')) {
    return false;
  }
  ref.invalidate(serviceSubscriptionProvider(business.id));
  await _explainLimit(context, business, message, null);
  return true;
}

Future<void> _explainLimit(BuildContext context, Business business,
    String message, ServicePlan? next) async {
  final view = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.lock_outline),
      title: const Text('Service plan limit'),
      content: SingleChildScrollView(child: Text(message)),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('Back')),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(next == null || business.status != 'VERIFIED'
              ? 'View service plans'
              : 'Upgrade to ${next.name} · ${businessPrice(next.amountPaise ?? next.pricePaise)}'),
        ),
      ],
    ),
  );
  if (view == true && context.mounted) await _openPlans(context, business);
}

/// Owner-only entry point. Operators use their assigned workspace, which
/// checks the server's access grant without exposing the owner's billing data.
class ServiceCalendarGate extends ConsumerWidget {
  const ServiceCalendarGate(
      {super.key, required this.business, required this.child});
  final Business business;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (business.type != 'SERVICE') return child;
    final provider = serviceSubscriptionProvider(business.id);
    final snapshot = ref.watch(provider);
    return snapshot.when(
      data: (sub) => sub.current.onlineCalendar
          ? child
          : _locked(ServicePlanNotice(
              business: business,
              subscription: sub,
              feature: ServiceFeature.onlineCalendar)),
      loading: () => _locked(const CircularProgressIndicator()),
      error: (error, _) => _locked(TextButton(
          onPressed: () => ref.invalidate(provider),
          child: Text('${apiErrorMessage(error)}\nTry again'))),
    );
  }

  Widget _locked(Widget body) => BusinessWorkspace(
      builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Calendar')),
          body: SafeArea(
              child: Center(
                  child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 540),
                          child: body))))));
}
