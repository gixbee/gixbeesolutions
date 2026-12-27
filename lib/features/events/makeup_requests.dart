import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/events_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import 'event_plan_detail_screen.dart';
import 'event_plans_screen.dart';
import 'makeup_customer_model.dart' show makeupRequestDate, makeupRequirements;

final makeupRequestsProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>(
        (ref, id) => ref.watch(eventsRepositoryProvider).makeupRequests(id));

class MakeupRequests extends ConsumerStatefulWidget {
  const MakeupRequests(
      {super.key, required this.business, this.isOperator = false});
  final Business business;
  final bool isOperator;
  @override
  ConsumerState<MakeupRequests> createState() => _MakeupRequestsState();
}

class _MakeupRequestsState extends ConsumerState<MakeupRequests> {
  bool _busy = false;
  String get _id => widget.business.id;
  Future<void> _respond(Map<String, dynamic> plan,
      {required bool decline}) async {
    if (_busy) return;
    try {
      final repo = ref.read(eventsRepositoryProvider);
      if (decline) {
        final date = makeupRequestDate(plan['serviceRequest'] as Map?) ??
            eventDate(plan['startTime']);
        final yes = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
                    title: const Text('Decline request?'),
                    content: Text(
                        'Decline the request for ${plan["eventType"]} on $date?'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Cancel')),
                      FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Decline')),
                    ]));
        if (!mounted || yes != true) return;
        setState(() => _busy = true);
        await repo.declineMakeupRequest(_id, plan['id']);
      } else {
        final quote = await composeEventQuote(
            context, 'MAKEUP', plan['serviceRequest'] as Map?);
        if (!mounted || quote == null) return;
        setState(() => _busy = true);
        await repo.offer(
            plan['id'], {...quote, 'businessId': _id, 'serviceType': 'MAKEUP'});
      }
      if (!mounted) return;
      ref.invalidate(makeupRequestsProvider(_id));
      showGxSnack(
          context,
          decline
              ? 'Request declined'
              : 'Quote sent. Awaiting customer confirmation.');
    } catch (e) {
      if (mounted) showGxSnack(context, eventError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _card(BuildContext context, Map<String, dynamic> plan) {
    final request = plan['serviceRequest'] as Map?;
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(plan['eventType'] ?? 'Makeup & Beauty',
                      style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 6),
                  Text(makeupRequestDate(request) ??
                      '${eventDate(plan["startTime"])} – ${eventDate(plan["endTime"])}'),
                  if (plan['location'] != null) Text(plan['location']),
                  if (plan['guestCount'] != null)
                    Text(eventGuests(plan["guestCount"])),
                  if (makeupRequirements(request) case final requirements?)
                    Text('Requirements: $requirements'),
                  if ('${plan['notes'] ?? ''}'.trim().isNotEmpty)
                    Text(plan['notes']),
                  for (final line
                      in (request?['items'] as List? ?? []).whereType<Map>())
                    Text('${line["item"]?["name"]} × ${line["quantity"] ?? 1}'),
                  if (request?['estimate'] != null)
                    Text(
                        'Requested estimate ${eventMoney(request?["estimate"])}'),
                  const SizedBox(height: 10),
                  Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
                    OutlinedButton(
                        onPressed:
                            _busy ? null : () => _respond(plan, decline: true),
                        child: const Text('Decline')),
                    FilledButton(
                        onPressed:
                            _busy ? null : () => _respond(plan, decline: false),
                        child: const Text('Send quote')),
                  ]),
                ])));
  }

  @override
  Widget build(BuildContext context) {
    final provider = makeupRequestsProvider(_id);
    final requests = ref.watch(provider);
    return BusinessWorkspace(
        builder: (context) => Scaffold(
              appBar: AppBar(title: const Text('Booking Requests'), actions: [
                IconButton(
                    onPressed: _busy ? null : () => ref.invalidate(provider),
                    icon: const Icon(Icons.refresh),
                    tooltip: 'Reload requests'),
              ]),
              body: SafeArea(
                  child: ListView(padding: const EdgeInsets.all(14), children: [
                if (_busy || requests.isLoading)
                  const LinearProgressIndicator(),
                if (!widget.isOperator)
                  ListTile(
                      leading: const Icon(Icons.receipt_long_outlined),
                      title: const Text('Quotes and bookings'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                          context,
                          ModuleRoute.business(
                              builder: (_) => EventPlansScreen(
                                  business: widget.business)))),
                ...requests.when(
                    loading: () => <Widget>[],
                    error: (error, _) => [
                          GxNetworkError(
                              error: error,
                              onRetry: () => ref.invalidate(provider))
                        ],
                    data: (rows) => [
                          Text('${rows.length} pending',
                              style: Theme.of(context).textTheme.titleLarge),
                          const SizedBox(height: 8),
                          Text(rows.isEmpty
                              ? 'No pending booking requests.'
                              : 'Send a quote to accept a request. The booking is confirmed when the customer accepts your quote.'),
                          const SizedBox(height: 12),
                          for (final plan in rows) _card(context, plan),
                        ]),
              ])),
            ));
  }
}
