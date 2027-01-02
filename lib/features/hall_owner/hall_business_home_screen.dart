import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/hall_enquiry_repository.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../business/service_subscription_screen.dart';
import '../events/hall_customer_flow_screen.dart' show hallMoney;
import '../events/hall_customer_model.dart';
import 'hall_access.dart';
import 'hall_booking_filters.dart';
import 'hall_calendar_screen.dart';
import 'hall_enquiries_inbox_screen.dart';
import 'hall_manage_screen.dart';
import 'hall_owner_ui.dart';
import 'hall_package_wizard_screen.dart';
import 'hall_venue_settings_screen.dart';

typedef _Row = Map<String, dynamic>;

typedef _Overview = ({_Row venue, List<_Row> halls, List<_Row>? bookings});

class HallBusinessHomeScreen extends HallAccessScreen {
  const HallBusinessHomeScreen(
      {super.key, required super.business, this.initialVenue});
  final Map<String, dynamic>? initialVenue;

  @override
  Widget buildVerified(Business current) =>
      _HallBusinessHome(business: current, initialVenue: initialVenue);
}

class _HallBusinessHome extends ConsumerStatefulWidget {
  const _HallBusinessHome({required this.business, this.initialVenue});
  final Map<String, dynamic>? initialVenue;
  final Business business;

  @override
  ConsumerState<_HallBusinessHome> createState() =>
      _HallBusinessHomeScreenState();
}

class _HallBusinessHomeScreenState extends ConsumerState<_HallBusinessHome> {
  Business get business => widget.business;
  late Future<_Overview> _future;
  bool _adding = false;
  final _updating = <String>{};

  @override
  void initState() {
    super.initState();
    _future = _load(widget.initialVenue);
  }

  Future<List<_Row>?> _bookings(HallRepository repo) async {
    final enquiries = ref.read(hallEnquiryRepositoryProvider);
    final id = business.id;
    Future<List<_Row>> offline() async {
      try {
        return await repo.listOfflineBookings(id);
      } on DioException catch (e) {
        if (e.response?.statusCode == 403) return [];
        rethrow;
      }
    }

    try {
      final (requests, manual) =
          await (enquiries.listBusiness(id), offline()).wait;
      return combineHallBookings(requests, manual);
    } catch (_) {
      // Keep listing management available during a booking service outage.
      return null;
    }
  }

  Future<_Overview> _load([_Row? initial]) async {
    final repo = ref.read(hallRepositoryProvider);
    final (venue, halls, bookings) = await (
      initial == null ? repo.getVenue(business.id) : Future.value(initial),
      repo.listHalls(business.id),
      _bookings(repo)
    ).wait;
    return (venue: venue, halls: halls, bookings: bookings);
  }

  Future<void> _reload() async {
    if (!mounted) return;
    setState(() {
      _future = _load();
    });
    try {
      await _future;
    } catch (_) {/* FutureBuilder displays retry. */}
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => page));
    await _reload();
  }

  void _inbox(_Overview data,
      {String? hallId, String? initialFilter, String? focusId}) {
    _open(HallEnquiriesInboxScreen(
        business: business,
        halls: data.halls,
        hallId: hallId,
        initialFilter: initialFilter,
        focusId: focusId));
  }

  Future<void> _addHall(List<_Row> halls) async {
    if (_adding) return;
    setState(() => _adding = true);
    try {
      if (!await allowServiceFeature(
              context, ref, business, ServiceFeature.packages) ||
          !mounted) {
        return;
      }
      final result = await Navigator.push<_Row>(
          context,
          MaterialPageRoute(
              builder: (_) => _AddHall(business: business, halls: halls)));
      if (result == null || !mounted) return;
      await _open(HallPackageWizardScreen(
          business: business, hallId: result['id'] as String));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _toggle(_Row hall, bool on) async {
    final id = hall['id'] as String;
    if (_updating.contains(id)) return;
    setState(() => _updating.add(id));
    try {
      if (on &&
          !await allowServiceFeature(
              context, ref, business, ServiceFeature.packages)) {
        return;
      }
      if (!mounted) return;
      await ref
          .read(hallRepositoryProvider)
          .patchHall(business.id, id, {'listingActive': on});
      if (!mounted) return;
      ref.invalidate(serviceSubscriptionProvider(business.id));
      await _reload();
    } catch (e) {
      if (!mounted ||
          await handleServiceRestriction(context, ref, business, e) ||
          !mounted) {
        return;
      }
      showGxSnack(context, 'Could not update listing. Please try again.',
          type: GxSnackType.error);
    } finally {
      if (mounted) setState(() => _updating.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
      builder: (context) => Scaffold(
            appBar: AppBar(title: const Text('Hall dashboard'), actions: [
              IconButton(
                  tooltip: 'Refresh',
                  icon: const Icon(Icons.refresh),
                  onPressed: _reload)
            ]),
            body: SafeArea(
                child: FutureBuilder<_Overview>(
                    future: _future,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return GxNetworkError(
                            title: 'Could not load halls',
                            error: snapshot.error!,
                            onRetry: _reload);
                      }
                      if (!snapshot.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      return _dashboard(context, snapshot.requireData);
                    })),
          ));

  Widget _dashboard(BuildContext context, _Overview data) {
    final halls = data.halls;
    final planned = data.venue['plannedHallCount'] as int? ?? 1;
    final multi = planned > 1 || halls.length > 1;
    final drafts = halls.where((h) => h['packageSaved'] != true).length;
    final parking = data.venue['commonParking'] as Map? ?? const {};
    final accent = businessAccent(context);
    final canAdd = halls.length < 20 || halls.length < planned;
    return RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              HallIdentity(business.name, business.address ?? ''),
              const SizedBox(height: 14),
              _bookingPanel(context, data),
              const SizedBox(height: 12),
              HallMenu([
                if (halls.length > 1 &&
                    halls.any((h) => h['packageSaved'] == true))
                  HallMenuRow(
                      Icons.calendar_month_outlined,
                      'All halls calendar',
                      'Availability across your venue',
                      () => _open(HallCalendarScreen.all(business: business))),
                HallMenuRow(
                    Icons.settings_outlined,
                    'Business settings',
                    'Parking, halls and activity',
                    () => _open(_VenueSettings(business))),
              ]),
              const SizedBox(height: 20),
              OwnerHeading(multi ? 'Your halls' : 'Your hall',
                  trailing: canAdd
                      ? TextButton.icon(
                          icon: const Icon(Icons.add),
                          label: const Text('Add hall'),
                          onPressed: _adding ? null : () => _addHall(halls))
                      : null),
              Text([
                '${halls.length} of $planned added',
                if (drafts > 0) '$drafts in setup'
              ].join(' · ')),
              if (halls.isEmpty) ...[
                const SizedBox(height: 12),
                const OwnerPanel([
                  Center(child: HallGlyph(Icons.account_balance_outlined)),
                  Text('No halls added yet',
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                  Text('Set up a hall, its prices and booking times.',
                      textAlign: TextAlign.center)
                ]),
              ],
              for (final hall in halls) ...[
                const SizedBox(height: 12),
                _card(context, data, hall, multi)
              ],
              const SizedBox(height: 20),
              OwnerPanel([
                OwnerHeading(multi ? 'Shared parking' : 'Parking',
                    trailing: TextButton.icon(
                        onPressed: () =>
                            _open(HallVenueSettingsScreen(business: business)),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Edit'))),
                Wrap(spacing: 24, runSpacing: 10, children: [
                  for (final (icon, key, name) in [
                    (Icons.directions_car_outlined, 'car', 'cars'),
                    (Icons.two_wheeler_outlined, 'bike', 'bikes')
                  ])
                    Row(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
                      Icon(icon, color: accent),
                      Text('${parking[key] ?? 0} $name',
                          style: const TextStyle(fontWeight: FontWeight.w700))
                    ]),
                ]),
              ]),
            ]));
  }

  Widget _bookingPanel(BuildContext context, _Overview data) {
    final rows = data.bookings;
    final ready = data.halls.any((h) => h['packageSaved'] == true);
    final live = data.halls
        .any((h) => h['packageSaved'] == true && h['listingActive'] != false);
    final byStatus = <String, List<_Row>>{};
    final now = DateTime.now();
    for (final row in rows ?? const <_Row>[]) {
      (byStatus[hallBookingFilter(row, now: now)] ??= []).add(row);
    }
    final todo = byStatus['attention']?.length ?? 0;
    final awaiting = byStatus['awaiting']?.length ?? 0;
    final upcoming = byStatus['confirmed'] ?? [];
    final next = upcoming.firstOrNull;
    final accent = businessAccent(context);
    final history = rows?.isNotEmpty == true;
    final idleMessage = switch ((history, live, ready, data.halls.isEmpty)) {
      (true, _, _, _) => 'No requests, advances or upcoming bookings.',
      (_, true, _, _) => 'New online booking requests will appear here.',
      (_, _, true, _) => 'Activate a hall listing to receive new requests.',
      (_, _, _, true) => 'Add your first hall to start receiving requests.',
      _ => 'Complete a hall setup to start receiving requests.',
    };
    return OwnerPanel([
      OwnerHeading('Bookings',
          trailing: ready || history
              ? TextButton(
                  onPressed: () => _inbox(data),
                  child: const Text('View bookings'))
              : null),
      if (rows == null)
        TextButton.icon(
            onPressed: _reload,
            icon: const Icon(Icons.refresh),
            label: const Text('Could not load bookings. Retry'))
      else if (todo + awaiting + upcoming.length == 0)
        Row(spacing: 12, children: [
          HallGlyph(history
              ? Icons.check_circle_outline
              : Icons.calendar_today_outlined),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                Text(history ? 'You’re all caught up' : 'No bookings yet',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(idleMessage),
              ])),
        ])
      else ...[
        Container(
            decoration: BoxDecoration(
                color: todo > 0
                    ? const Color(0xfffff4dc)
                    : accent.withValues(alpha: .07),
                borderRadius: BorderRadius.circular(14)),
            padding: const EdgeInsets.all(10),
            child: Row(spacing: 10, children: [
              if (todo == 0)
                Icon(Icons.check_circle_outline, color: accent)
              else
                Text('$todo',
                    style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 23,
                        color: Color(0xff86500c))),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(
                        todo == 0
                            ? 'You’re all caught up'
                            : todo == 1
                                ? 'Item needs attention'
                                : 'Items need attention',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(
                        todo == 0
                            ? 'No requests need review'
                            : 'New requests or updates',
                        style: Theme.of(context).textTheme.bodySmall),
                  ])),
              if (todo > 0)
                TextButton(
                    onPressed: () => _inbox(data, initialFilter: 'attention'),
                    child: const Text('Review')),
            ])),
        Row(spacing: 8, children: [
          for (final (key, count, title, icon) in [
            ('awaiting', awaiting, 'Awaiting advance', Icons.schedule),
            (
              'confirmed',
              upcoming.length,
              'Upcoming',
              Icons.event_available_outlined
            )
          ])
            Expanded(
                child: OutlinedButton(
                    onPressed: () => _inbox(data, initialFilter: key),
                    style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 10)),
                    child: Column(spacing: 3, children: [
                      Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: 6,
                          children: [
                            Icon(icon, size: 20),
                            Text('$count',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 18))
                          ]),
                      Text(title, textAlign: TextAlign.center),
                    ]))),
        ]),
        if (next != null) _nextBooking(context, data, next),
      ]
    ]);
  }

  Widget _nextBooking(BuildContext context, _Overview data, _Row row) {
    final date = DateTime.tryParse('${row['startTime']}')
        ?.toUtc()
        .add(const Duration(hours: 5, minutes: 30));
    final hall =
        data.halls.where((h) => h['id'] == hallBookingHallId(row)).firstOrNull;
    return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const HallGlyph(Icons.event_outlined),
        title: Text(
            date == null
                ? 'Next booking'
                : 'Next booking · ${DateFormat('d MMM, h:mm a').format(date)}',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        subtitle: Text([
          row['eventType'] ?? row['event'] ?? 'Event',
          hall?['name']
        ].whereType<String>().join(' · ')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _inbox(data,
            initialFilter: 'confirmed', focusId: row['id'] as String?));
  }

  Widget _card(BuildContext context, _Overview data, _Row hall, bool multi) {
    final name = hall['name'] as String? ?? 'Hall';
    final id = hall['id'] as String;
    final draft = hall['packageSaved'] != true;
    final live = hall['listingActive'] != false;
    final outside = hall['spaceType'] == 'outdoor';
    final seat = (hall['capacity'] as Map?)?['seat'];
    final offers = HallCustomerModel.summary(hall);
    final filtered = data.bookings
        ?.where((row) => hallBookingHallId(row) == id)
        .map((r) => hallBookingFilter(r))
        .toList();
    final todo = filtered?.where((s) => s == 'attention').length ?? 0;
    final next = filtered?.where((s) => s == 'confirmed').length ?? 0;
    void manage() => _open(HallManageScreen(business: business, hallId: id));
    final accent = businessAccent(context);
    return OwnerPanel([
      Row(spacing: 10, children: [
        HallGlyph(
            outside ? Icons.park_outlined : Icons.account_balance_outlined),
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
              Text(name,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w800)),
              Text([
                if (!draft && seat != null) '$seat guests',
                outside ? 'Outdoor' : 'Indoor',
                if (!draft && offers.hasAc) 'AC'
              ].join(' · ')),
              if (!draft && offers.price != null)
                Text('From ${hallMoney(offers.price!)}',
                    style:
                        TextStyle(fontWeight: FontWeight.w700, color: accent)),
            ])),
        if (draft)
          const Text('Draft',
              style: TextStyle(
                  color: Color(0xff956209), fontWeight: FontWeight.bold))
        else
          Column(children: [
            Semantics(
                label: '$name listing',
                child: Switch(
                    value: live,
                    onChanged: _updating.contains(id)
                        ? null
                        : (on) => _toggle(hall, on))),
            Text(live ? 'Active' : 'Paused',
                style: Theme.of(context).textTheme.labelMedium),
          ]),
      ]),
      if (draft) ...[
        const Text('Finish setup to accept bookings.'),
        Row(spacing: 8, children: [
          Expanded(
              child: OutlinedButton(
                  onPressed: manage,
                  child: const Text('Manage', textAlign: TextAlign.center))),
          Expanded(
              flex: 2,
              child: FilledButton(
                  onPressed: () async {
                    if (hall['listingActive'] != false &&
                        !await allowServiceFeature(this.context, ref, business,
                            ServiceFeature.packages)) {
                      return;
                    }
                    if (mounted) {
                      await _open(HallPackageWizardScreen(
                          business: business, hallId: id));
                    }
                  },
                  child: const Text('Continue setup',
                      textAlign: TextAlign.center))),
        ]),
      ] else ...[
        if (!live)
          const Text('Hidden from customers. Existing bookings are unchanged.'),
        if (multi && filtered != null)
          Text('$todo to review  ·  $next upcoming',
              style: Theme.of(context).textTheme.bodySmall),
        const Divider(height: 1),
        Row(spacing: 6, children: [
          for (final (label, icon, action)
              in <(String, IconData, VoidCallback)>[
            (
              'Calendar',
              Icons.calendar_month_outlined,
              () => _open(HallCalendarScreen(business: business, hallId: id))
            ),
            (
              'Bookings',
              Icons.event_note_outlined,
              () => _inbox(data, hallId: id)
            ),
            ('Manage', Icons.tune, manage),
          ])
            Expanded(
                child: TextButton(
                    style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 2, vertical: 8)),
                    onPressed: action,
                    child: Column(spacing: 4, children: [
                      Icon(icon, size: 21),
                      Text(label, textAlign: TextAlign.center)
                    ]))),
        ]),
      ]
    ]);
  }
}

class _VenueSettings extends StatelessWidget {
  const _VenueSettings(this.business);
  final Business business;
  @override
  Widget build(BuildContext context) => BusinessWorkspace(
      builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Business settings')),
          body: SafeArea(
              child: ListView(padding: const EdgeInsets.all(16), children: [
            HallIdentity(business.name, 'Venue-wide settings'),
            const SizedBox(height: 18),
            const OwnerHeading('Venue management'),
            const SizedBox(height: 10),
            HallMenu([
              HallMenuRow(
                  Icons.local_parking_outlined,
                  'Shared parking',
                  'Car and bike capacity for all halls',
                  () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                          builder: (_) =>
                              HallVenueSettingsScreen(business: business)))),
              HallMenuRow(
                  Icons.account_balance_outlined,
                  'Manage halls',
                  'Add halls and edit individual listings',
                  () => Navigator.pop(context)),
              HallMenuRow(
                  Icons.workspace_premium_outlined,
                  'Service plans',
                  'Package, photo and operator limits',
                  () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                          builder: (_) =>
                              ServiceSubscriptionScreen(business: business)))),
            ]),
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Text(
                    'For event types, payments, photos and staff access, open Manage on an individual hall.')),
            HallHistory(business.id),
          ]))));
}

class _AddHall extends ConsumerStatefulWidget {
  const _AddHall({required this.business, required this.halls});
  final Business business;
  final List<Map<String, dynamic>> halls;
  @override
  ConsumerState<_AddHall> createState() => _AddHallState();
}

class _AddHallState extends ConsumerState<_AddHall> {
  final _form = GlobalKey<FormState>();
  String _name = '', _type = 'indoor';
  bool _saving = false;

  Future<void> _create() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final created = await ref
          .read(hallRepositoryProvider)
          .createHall(widget.business.id, {
        'name': _name.trim(),
        'spaceType': _type,
        'useHallName': true,
        'expandVenue': true,
      });
      if (mounted) Navigator.pop(context, created);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      if (await handleServiceRestriction(context, ref, widget.business, e) ||
          !mounted) {
        return;
      }
      showGxSnack(
          context,
          e is DioException && e.response?.statusCode == 409
              ? 'This name or hall count is no longer available. Refresh your halls and try again.'
              : 'Could not add this hall. Try again.',
          type: GxSnackType.error);
    }
  }

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
      builder: (context) => PopScope(
          canPop: !_saving,
          child: Scaffold(
              appBar: AppBar(title: const Text('Add a hall')),
              body: SafeArea(
                  child: Form(
                      key: _form,
                      child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            OwnerPanel([
                              const OwnerHeading('Hall details'),
                              TextFormField(
                                  enabled: !_saving,
                                  autofocus: true,
                                  maxLength: 80,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: const InputDecoration(
                                      labelText: 'Hall name',
                                      hintText: 'Grand Hall'),
                                  onChanged: (s) => _name = s,
                                  validator: (raw) {
                                    final value =
                                        (raw ?? '').trim().toLowerCase();
                                    if (value.length < 2) {
                                      return 'Enter at least 2 characters';
                                    }
                                    if (widget.halls.any((h) =>
                                        h['name']
                                            ?.toString()
                                            .trim()
                                            .toLowerCase() ==
                                        value)) {
                                      return 'This hall name is already in use';
                                    }
                                    return null;
                                  }),
                              const Text('Space type',
                                  style:
                                      TextStyle(fontWeight: FontWeight.bold)),
                              SegmentedButton<String>(
                                  showSelectedIcon: false,
                                  segments: const [
                                    ButtonSegment(
                                        value: 'indoor',
                                        label: Text('Indoor'),
                                        icon: Icon(
                                            Icons.account_balance_outlined)),
                                    ButtonSegment(
                                        value: 'outdoor',
                                        label: Text('Outdoor'),
                                        icon: Icon(Icons.park_outlined)),
                                  ],
                                  selected: {_type},
                                  onSelectionChanged: _saving
                                      ? null
                                      : (values) => setState(
                                          () => _type = values.single)),
                              const Text(
                                  'The hall stays private until you complete setup and save its package.'),
                            ]),
                            const SizedBox(height: 20),
                            FilledButton(
                                onPressed: _saving ? null : _create,
                                child: Text(
                                    _saving ? 'Adding…' : 'Continue to setup')),
                            TextButton(
                                onPressed: _saving
                                    ? null
                                    : () => Navigator.pop(context),
                                child: const Text('Cancel')),
                          ]))))));
}
