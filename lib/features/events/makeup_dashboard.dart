import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import '../business/business_operators_screen.dart';
import '../business/service_subscription_screen.dart';
import '../business/deleted_businesses_screen.dart';
import '../profile/profile_subscreens.dart';
import 'event_service_catalogue_screen.dart';
import 'makeup_calendar_screen.dart';
import 'makeup_hub.dart';
import 'makeup_requests.dart';
import 'service_areas_flow_screen.dart';

typedef _Summary = ({String coverage, int items, int states, Map area});
final _summaryProvider =
    FutureProvider.autoDispose.family<_Summary, String>((ref, id) async {
  final repo = ref.watch(eventsRepositoryProvider);
  final result = await repo.catalogue(id, 'MAKEUP');
  final catalogue = result['catalogue'] as Map;
  final area = result['registeredArea'] as Map? ?? {};
  final ids = Set<String>.from(catalogue['serviceAreaIds'] ?? []);
  final labels = <String>[];
  final states = <String>{};
  if (ids.isNotEmpty) {
    final geo = await repo.serviceGeography();
    for (final place in [...geo['states'], ...geo['districts']]) {
      if (!ids.contains(place['id'])) continue;
      final name = place['name'] as String;
      final state = place['stateName'] as String?;
      labels.add(name);
      states.add(state == null || state.isEmpty ? name : state);
    }
  }
  if (labels.isEmpty && area['districtName'] != null) {
    labels.add(area['districtName']);
    if (area['stateName'] != null) states.add(area['stateName']);
  }
  return (
    coverage: labels.isEmpty ? 'Set your service areas' : labels.join(', '),
    items: (catalogue['items'] as List? ?? []).length,
    states: states.length,
    area: area
  );
});

class MakeupDashboard extends ConsumerWidget {
  const MakeupDashboard({super.key, required this.business});
  final Business business;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(myBusinessesProvider).asData?.value;
    final current =
        rows?.where((unit) => unit.id == business.id).firstOrNull ?? business;
    if ((rows != null && !rows.any((b) => b.id == business.id)) ||
        current.status != 'VERIFIED' ||
        !current.eventServices.contains('MAKEUP')) {
      return Scaffold(
          appBar: AppBar(title: const Text('Makeup & Beauty')),
          body: const Center(
              child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                      'A verified Makeup & Beauty business is required to manage this listing.'))));
    }
    final summary = _summaryProvider(current.id);
    final info = ref.watch(summary);
    final pending =
        ref.watch(makeupRequestsProvider(current.id)).asData?.value.length ?? 0;
    final deleted =
        ref.watch(deletedBusinessesProvider).asData?.value.length ?? 0;
    return BusinessWorkspace(builder: (context) {
      final theme = Theme.of(context);
      final green = businessAccent(context);
      Future<void> open(Widget page) async {
        await Navigator.push(
            context, ModuleRoute.business(builder: (_) => page));
        if (!context.mounted) return;
        ref.invalidate(summary);
        ref.invalidate(makeupRequestsProvider(current.id));
      }

      Widget tile(IconData icon, Color tone, String title, Widget page,
              {int count = 0}) =>
          Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                  onTap: () => open(page),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 16),
                      child: Column(children: [
                        Badge.count(
                            count: count,
                            isLabelVisible: count > 0,
                            child: CircleAvatar(
                                radius: 23,
                                backgroundColor: tone.withValues(alpha: .13),
                                child: Icon(icon,
                                    color: theme.brightness == Brightness.dark
                                        ? Color.lerp(tone, Colors.white, .5)
                                        : tone))),
                        const SizedBox(height: 10),
                        Text(title,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700)),
                      ]))));
      final actions = [
        tile(Icons.inventory_2_outlined, Colors.pink.shade700,
            'Packages & Services', MakeupHub(business: current)),
        tile(Icons.calendar_month_outlined, Colors.blue.shade800, 'Calendar',
            ServiceCalendarGate(business: current,
                child: MakeupCalendarScreen(business: current))),
        tile(
            Icons.collections_outlined,
            Colors.indigo,
            'Photos & Gallery',
            EventServiceCatalogueScreen(
                business: current, service: 'MAKEUP', galleryOnly: true)),
        tile(Icons.notifications_none, Colors.deepOrange.shade700,
            'Booking Requests', MakeupRequests(business: current),
            count: pending),
        tile(Icons.groups_outlined, Colors.teal.shade800, 'Operators',
            BusinessOperatorsScreen(business: current)),
        tile(Icons.workspace_premium_outlined, Colors.green.shade800,
            'Service plans', ServiceSubscriptionScreen(business: current)),
        tile(Icons.delete_outline, Colors.blueGrey, 'Deleted business',
            const DeletedBusinessesScreen(),
            count: deleted),
      ];
      Future<void> profile() async {
        final removed = await Navigator.push<bool>(context,
            ModuleRoute<bool>.business(builder: (_) => _Profile(current)));
        if (removed == true && context.mounted) {
          invalidateBusinessAccess(ref);
          ref.invalidate(deletedBusinessesProvider);
          Navigator.pop(context);
        }
      }

      return Scaffold(
          appBar: AppBar(title: const Text('Dashboard'), actions: [
            TextButton(
                onPressed: profile, child: const Text('Business profile')),
          ]),
          body: SafeArea(
              child: RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(myBusinessesProvider);
                    ref.invalidate(makeupRequestsProvider(current.id));
                    ref.invalidate(deletedBusinessesProvider);
                    ref.invalidate(summary);
                    await ref
                        .read(summary.future)
                        .then<void>((_) {}, onError: (_) {});
                  },
                  child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      children: [
                        Card(
                            clipBehavior: Clip.antiAlias,
                            margin: EdgeInsets.zero,
                            child: InkWell(
                                onTap: profile,
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Container(
                                        height: 78,
                                        alignment: Alignment.center,
                                        decoration: const BoxDecoration(
                                            gradient: LinearGradient(
                                                begin: Alignment.topLeft,
                                                end: Alignment.bottomRight,
                                                colors: [
                                              Color(0xFF9D174D),
                                              Color(0xFFDB2777)
                                            ])),
                                        child: const CircleAvatar(
                                            radius: 30,
                                            backgroundColor: Colors.white,
                                            child: Text('🎀',
                                                style:
                                                    TextStyle(fontSize: 30))),
                                      ),
                                      Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Column(children: [
                                            Text(current.name,
                                                textAlign: TextAlign.center,
                                                style: theme
                                                    .textTheme.titleLarge
                                                    ?.copyWith(
                                                        fontWeight:
                                                            FontWeight.w800)),
                                            if (current.address?.isNotEmpty ==
                                                true)
                                              Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          top: 4),
                                                  child: Row(
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      children: [
                                                        Icon(
                                                            Icons
                                                                .place_outlined,
                                                            size: 18,
                                                            color: green),
                                                        const SizedBox(
                                                            width: 4),
                                                        Flexible(
                                                            child: Text(
                                                                current
                                                                    .address!,
                                                                maxLines: 2,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis))
                                                      ]))
                                          ]))
                                    ]))),
                        const SizedBox(height: 12),
                        Card(
                            margin: EdgeInsets.zero,
                            child: ListTile(
                              leading: Icon(Icons.location_on_outlined,
                                  color: green),
                              title: const Text('Service areas'),
                              subtitle: Text(
                                  info.when(
                                      data: (v) => v.coverage,
                                      error: (_, __) => 'Open to retry',
                                      loading: () => 'Loading areas…'),
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => open(ServiceAreasFlowScreen(
                                  business: current, service: 'MAKEUP')),
                            )),
                        const SizedBox(height: 22),
                        Text('Quick actions',
                            style: theme.textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 12),
                        LayoutBuilder(builder: (context, box) {
                          final columns = (box.maxWidth /
                                  (104 *
                                      MediaQuery.textScalerOf(context)
                                          .scale(14) /
                                      14))
                              .floor()
                              .clamp(1, 3);
                          return Column(children: [
                            for (int i = 0; i < actions.length; i += columns)
                              Padding(
                                  padding: const EdgeInsets.only(bottom: 10),
                                  child: IntrinsicHeight(
                                      child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                        for (int j = 0; j < columns; j++) ...[
                                          if (j > 0) const SizedBox(width: 10),
                                          Expanded(child: i + j < actions.length
                                              ? actions[i + j]
                                              : const SizedBox.shrink()),
                                        ]
                                      ])))
                          ]);
                        }),
                      ]))));
    });
  }
}

class _Profile extends ConsumerStatefulWidget {
  const _Profile(this.business);
  final Business business;
  @override
  ConsumerState<_Profile> createState() => _ProfileState();
}

class _ProfileState extends ConsumerState<_Profile> {
  bool _busy = false;
  Future<void> _archive() async {
    if (_busy) return;
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Delete business?'),
                content: Text(
                    '${widget.business.name} will disappear from customer searches. You can restore it from Deleted businesses for 30 days.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Delete business')),
                ]));
    if (!mounted || yes != true) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(businessRepositoryProvider)
          .archiveBusiness(widget.business.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        showGxSnack(context,
            apiErrorMessage(e, fallback: 'Could not delete this business.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.business;
    final details = ref.watch(_summaryProvider(b.id));
    final info = details.asData?.value;
    return BusinessWorkspace(builder: (context) {
      final theme = Theme.of(context);
      Widget group(String title, Map<String, dynamic> values) {
        final entries = values.entries.where(
            (e) => e.value != null && e.value.toString().trim().isNotEmpty);
        if (entries.isEmpty) return const SizedBox.shrink();
        return Card(
            child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(title,
                          style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: businessAccent(context))),
                      for (final e in entries)
                        Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(e.key,
                                      style: theme.textTheme.labelMedium),
                                  Text(e.value.toString(),
                                      style: theme.textTheme.bodyLarge)
                                ]))
                    ])));
      }

      return PopScope(
          canPop: !_busy,
          child: Scaffold(
              appBar: AppBar(title: const Text('Business profile')),
              body: SafeArea(
                  child: ListView(padding: const EdgeInsets.all(14), children: [
                Text(b.name, style: theme.textTheme.headlineSmall),
                const Text('Makeup & Beauty Service • Verified'),
                if (details.isLoading || _busy) const LinearProgressIndicator(),
                if (details.hasError)
                  TextButton(
                      onPressed: () => ref.invalidate(_summaryProvider(b.id)),
                      child: const Text('Retry loading business details')),
                group('Contact',
                    {'Phone': b.phone, 'Email': b.hiringProfile?['email']}),
                group('Location', {
                  'Address / area': b.address,
                  'Service areas': info?.coverage
                }),
                group('Registration', {
                  'Registered state': info?.area['stateName'],
                  'Registered district': info?.area['districtName'],
                  'Business type': 'Makeup & Beauty Service',
                  if (b.createdAt != null)
                    'Member since': DateFormat.yMMM().format(b.createdAt!),
                  'Packages & services': info?.items,
                  'States': info?.states,
                }),
                group('Tax & billing', {'GSTIN': b.hiringProfile?['gstin']}),
                const SizedBox(height: 10),
                const Text(
                    'Contact support to update your registered business details.'),
                TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => Navigator.push(
                            context,
                            ModuleRoute.business(
                                builder: (_) => const HelpSupportScreen())),
                    icon: const Icon(Icons.help_outline),
                    label: const Text('Help & support')),
                TextButton.icon(
                    onPressed: _busy ? null : _archive,
                    style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.error),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete business'))
              ]))));
    });
  }
}
