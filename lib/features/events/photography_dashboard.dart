import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import '../business/business_operators_screen.dart';
import '../business/service_subscription_screen.dart';
import 'event_plan_detail_screen.dart';
import 'event_service_catalogue_screen.dart';
import 'photography_customer_flow_screen.dart';
import 'photography_owner_calendar_screen.dart';
import 'photography_studio_model.dart';
import 'service_areas_flow_screen.dart';

part 'photography_bookings.dart';
part 'photography_booking_detail.dart';

const _green = Color(0xff11623c);
const _leaf = Color(0xffe9f7ee);
const _amber = Color(0xff925408);
const _cream = Color(0xfffff4dc);
const _title = TextStyle(fontSize: 17, fontWeight: FontWeight.w800);
const _small = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
String _money(num value) =>
    '₹${NumberFormat.decimalPattern('en_IN').format(value)}';
String _date(DateTime date) => DateFormat('d MMM yyyy, h:mm a').format(date);
String _schedule(Shoot s) =>
    '${_date(s.start)} – ${DateUtils.isSameDay(s.start, s.end) ? DateFormat('h:mm a').format(s.end) : _date(s.end)}';

class _Studio {
  _Studio(
    this.business,
    this.catalogue,
    this.bookings,
    this.locked,
    this.calendarError,
  );
  final Business business;
  final StudioRow catalogue;
  final List<StudioBooking> bookings;
  final bool locked;
  final Object? calendarError;
  List<Map> get items => (catalogue['items'] as List? ?? const [])
      .whereType<Map>()
      .where((i) => i['ownerStatus'] != 'archived')
      .toList();
  List<Map> get live => items.where((i) => i['active'] != false).toList();
  List get areas => (catalogue['serviceAreaIds'] as List? ?? const []);
  int count(StudioFilter tab) =>
      bookings.where((row) => row.matches(tab)).length;
  String get status => business.status != 'VERIFIED'
      ? 'Verification pending'
      : catalogue['listingActive'] == false
          ? 'Online listing paused'
          : areas.isEmpty
              ? 'Service areas required'
              : live.isEmpty
                  ? 'Setup required'
                  : 'Accepting inquiries';
}

final _studioProvider = FutureProvider.autoDispose.family<_Studio, Business>((
  ref,
  business,
) async {
  final repo = ref.watch(eventsRepositoryProvider);
  final id = business.id;
  ref.watch(serviceCalendarRevisionProvider(id));
  var locked = false;
  Object? calendarError;
  Future<List<StudioRow>> manual() async {
    try {
      return await repo.studioCalendar(id);
    } catch (e) {
      if (e is DioException && e.response?.statusCode == 403) {
        locked = true;
      } else {
        calendarError = e;
      }
      return [];
    }
  }

  final (response, plans, offline) = await (
    repo.catalogue(id, 'PHOTOGRAPHY'),
    repo.studioPlans(id),
    manual(),
  ).wait;
  final bookings = StudioBooking.collect(id, plans, offline);
  // Reclassify holds and expired quotes while the owner remains on screen.
  final now = studioNow();
  final boundaries = [
    for (final r in bookings) ...[
      if ((r.hold || r.state == 'quoted') && r.until != null) r.until!,
      for (final s in r.sessions) s.end,
    ],
  ]
    ..removeWhere((d) => !d.isAfter(now))
    ..sort();
  if (boundaries.isNotEmpty && ref.mounted) {
    final timer = Timer(
      boundaries.first.difference(now) + const Duration(seconds: 1),
      ref.invalidateSelf,
    );
    ref.onDispose(timer.cancel);
  }
  return _Studio(
    business,
    Map<String, dynamic>.from(response['catalogue'] as Map? ?? const {}),
    bookings,
    locked,
    calendarError,
  );
});

Future<void> _reloadStudio(WidgetRef ref, Business b) async {
  final provider = _studioProvider(b);
  ref.invalidate(provider);
  try {
    await ref.read(provider.future);
  } catch (_) {
    // _StudioView renders the provider error with a retry action.
  }
}

/// Scope the service-area reminder to one signed-in account and venue.
final _prompted = Provider((ref) => <(String, String)>{});

class _StudioView extends ConsumerWidget {
  const _StudioView(this.business, this.builder);
  final Business business;
  final Widget Function(BuildContext, _Studio) builder;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units = ref.watch(myBusinessesProvider);
    Widget waiting() =>
        const Scaffold(body: Center(child: CircularProgressIndicator()));
    Widget error(Object e, VoidCallback retry) => Scaffold(
          appBar: AppBar(title: const Text('Photography')),
          body: GxNetworkError(
            title: 'Could not open the studio',
            error: e,
            onRetry: retry,
          ),
        );
    return BusinessWorkspace(
      builder: (context) => units.when(
        loading: waiting,
        error: (e, _) => error(e, () => ref.invalidate(myBusinessesProvider)),
        data: (list) {
          final current = list
              .where(
                (b) =>
                    b.id == business.id &&
                    b.type == 'SERVICE' &&
                    (b.serviceType == 'PHOTOGRAPHY' ||
                        b.eventServices.contains('PHOTOGRAPHY')),
              )
              .firstOrNull;
          if (current == null || current.status != 'VERIFIED') {
            return Scaffold(
              appBar: AppBar(title: const Text('Photography')),
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    current == null
                        ? 'This studio is no longer available to your account.'
                        : 'Complete business verification to manage this studio.',
                  ),
                ),
              ),
            );
          }
          final provider = _studioProvider(current);
          return ref.watch(provider).when(
                loading: waiting,
                error: (e, _) => error(e, () => ref.invalidate(provider)),
                data: (studio) => builder(context, studio),
              );
        },
      ),
    );
  }
}

Future<void> _visit(
  BuildContext context,
  WidgetRef ref,
  Business business,
  Widget page,
) async {
  await Navigator.of(
    context,
  ).push(ModuleRoute<void>.business(builder: (_) => page));
  if (context.mounted) ref.invalidate(_studioProvider(business));
}

Widget studioCalendarPage(
  Business business, {
  String initialView = 'calendar',
  StudioRow? booking,
}) =>
    PhotographyOwnerCalendarScreen(
      business: business,
      initialView: initialView,
      existingBooking: booking,
      onOpenBooking: (context, item) async {
        final offline = item['source'] == 'offline';
        final id = offline
            ? (item['details']?['bookingId'] ?? item['id'])
            : (item['planId'] ?? item['id']);
        if (id is! String) return;
        await Navigator.of(context).push(
          ModuleRoute<void>.business(
            builder: (_) => _BookingDetail(business, id, offline),
          ),
        );
      },
    );

Widget _calendar(
  Business b, {
  String initialView = 'calendar',
  StudioRow? booking,
}) =>
    ServiceCalendarGate(
      business: b,
      child: studioCalendarPage(b, initialView: initialView, booking: booking),
    );

Widget _areas(Business business) =>
    ServiceAreasFlowScreen(business: business, service: 'PHOTOGRAPHY');
Widget _catalog(Business business, bool packages) =>
    EventServiceCatalogueScreen(
      business: business,
      service: 'PHOTOGRAPHY',
      photographyPackages: packages,
    );

class PhotographyDashboard extends ConsumerStatefulWidget {
  const PhotographyDashboard({super.key, required this.business});
  final Business business;
  @override
  ConsumerState<PhotographyDashboard> createState() =>
      _PhotographyDashboardState();
}

class _PhotographyDashboardState extends ConsumerState<PhotographyDashboard> {
  void _areaReminder(_Studio data) {
    final b = data.business;
    if (data.areas.isNotEmpty || !ref.read(_prompted).add((b.ownerId, b.id))) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      final setup = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.location_on_outlined, color: _green, size: 36),
          title: const Text('Set your service areas'),
          content: const Text(
            'Choose where you offer photography services so customers can find your studio. You can still manage your bookings.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Set up later'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Select service areas'),
            ),
          ],
        ),
      );
      if (mounted && setup == true) await _visit(context, ref, b, _areas(b));
    });
  }

  @override
  Widget build(BuildContext context) => _StudioView(widget.business, (
        context,
        data,
      ) {
        _areaReminder(data);
        final b = data.business;
        Future<void> open(Widget page) => _visit(context, ref, b, page);
        void bookings(StudioFilter filter) =>
            open(PhotographyBookingsScreen(business: b, initialFilter: filter));
        void calendar([String view = 'calendar']) =>
            open(_calendar(b, initialView: view));
        final upcoming = [
          for (final r in data.bookings.where(
            (r) => r.matches(StudioFilter.upcoming),
          ))
            for (final s in r.sessions)
              if (s.end.isAfter(studioNow())) (r, s),
        ]..sort((a, b) => a.$2.start.compareTo(b.$2.start));
        final attention = data.bookings.where((r) => r.task != null);
        final delivery = data.count(StudioFilter.production);
        final due = data.bookings
            .where((r) => r.matches(StudioFilter.balance))
            .fold(0, (sum, r) => sum + r.due);
        final ready = data.status == 'Accepting inquiries';
        final active = data.live;
        final district = b.address ?? b.pinLocality ?? b.pinState;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Photography'),
            actions: [
              IconButton(
                tooltip: 'Refresh',
                icon: const Icon(Icons.refresh),
                onPressed: () => ref.invalidate(_studioProvider(b)),
              ),
            ],
          ),
          body: SafeArea(
            child: RefreshIndicator(
              onRefresh: () => _reloadStudio(ref, b),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  _Panel([
                    Row(
                      spacing: 12,
                      children: [
                        const _Glyph(Icons.photo_camera_outlined, size: 28),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              Text(
                                b.name,
                                style: const TextStyle(
                                  fontSize: 21,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              if (district != null && district.isNotEmpty)
                                Text(district),
                              _Pill(data.status, alert: !ready),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 1),
                    const Row(
                      spacing: 6,
                      children: [
                        Icon(Icons.person_outline, color: _green, size: 18),
                        Expanded(
                            child: Text('Signed in as Owner', style: _small)),
                      ],
                    ),
                  ]),
                  if (data.areas.isEmpty)
                    _Menu([
                      _Row(
                        Icons.location_on_outlined,
                        'Set service areas',
                        'Set up',
                        () => open(_areas(b)),
                      ),
                    ]),
                  const SizedBox(height: 12),
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        Expanded(
                          flex: 6,
                          child: FilledButton.icon(
                            icon: Icon(
                              data.locked ? Icons.lock_outline : Icons.add,
                              size: 19,
                            ),
                            onPressed: () => calendar('offline'),
                            label: const Text(
                              'Offline booking',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 5,
                          child: OutlinedButton.icon(
                            icon: const Icon(
                              Icons.calendar_today_outlined,
                              size: 18,
                            ),
                            onPressed: calendar,
                            label: const Text(
                              'Calendar',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (active.isEmpty) ...[
                    const SizedBox(height: 14),
                    _Panel([
                      _Heading(
                        'Complete studio setup',
                        caption: '${data.areas.isEmpty ? 1 : 2} of 3 ready',
                      ),
                      for (final packages in [true, false])
                        _Row(
                          packages
                              ? Icons.camera_alt_outlined
                              : Icons.image_outlined,
                          packages
                              ? 'Add wedding package'
                              : 'Add individual service',
                          '',
                          () => open(_catalog(b, packages)),
                        ),
                    ]),
                  ],
                  if (data.calendarError != null)
                    _CalendarWarning(() => ref.invalidate(_studioProvider(b))),
                  const SizedBox(height: 14),
                  _Panel([
                    _Heading(
                      'Bookings',
                      caption: 'View all',
                      onTap: () => bookings(StudioFilter.all),
                    ),
                    IntrinsicHeight(
                      child: Row(
                        spacing: 6,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final tab in [
                            StudioFilter.requests,
                            StudioFilter.upcoming,
                            StudioFilter.waiting,
                          ])
                            Expanded(
                              child: _Metric(
                                tab.label,
                                '${data.count(tab)}',
                                () => bookings(tab),
                                alert: tab == StudioFilter.requests &&
                                    data.count(tab) > 0,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (attention.isNotEmpty)
                      _Row(
                        Icons.notifications_none,
                        'Needs attention · ${attention.length}',
                        '',
                        () => bookings(StudioFilter.attention),
                        subtitle:
                            attention.map((r) => r.task!).toSet().join(' · '),
                      ),
                  ]),
                  const SizedBox(height: 14),
                  _Panel([
                    _Heading(
                      'Upcoming shoots',
                      caption: 'View calendar',
                      onTap: calendar,
                    ),
                    if (upcoming.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          spacing: 12,
                          children: [
                            _Glyph(Icons.event_outlined),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'No upcoming shoots',
                                    style:
                                        TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                  Text(
                                    'Confirmed online and offline bookings will appear here.',
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    for (final (r, s) in upcoming.take(2))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Container(
                          width: 48,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          decoration: BoxDecoration(
                            color: _leaf,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            DateFormat('d\nMMM').format(s.start),
                            style: const TextStyle(
                              color: _green,
                              fontWeight: FontWeight.w800,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        title: Text(
                          s.title == r.title || s.title == 'Shoot'
                              ? r.title
                              : '${s.title} · ${r.title}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          '${DateFormat('h:mm a').format(s.start)} · ${r.client}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => open(_BookingDetail(b, r.id, r.offline)),
                      ),
                  ]),
                  if (delivery > 0 || due > 0) ...[
                    const _Section('Follow up'),
                    IntrinsicHeight(
                      child: Row(
                        spacing: 10,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (delivery > 0)
                            Expanded(
                              child: _Metric(
                                'Pending deliveries',
                                '$delivery',
                                () => bookings(StudioFilter.production),
                              ),
                            ),
                          if (due > 0)
                            Expanded(
                              child: _Metric(
                                'Outstanding balance',
                                _money(due),
                                () => bookings(StudioFilter.balance),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const _Section('Your studio'),
                  _Menu([
                    for (final (packages, title, icon) in [
                      (true, 'Wedding packages', Icons.camera_alt_outlined),
                      (false, 'Individual services', Icons.photo_outlined),
                    ])
                      _Row(
                        icon,
                        title,
                        '${active.where((x) => x['kind'] == (packages ? 'PACKAGE' : 'ITEM')).length} active',
                        () => open(_catalog(b, packages)),
                      ),
                    _Row(
                      Icons.pin_drop_outlined,
                      'Service areas',
                      data.areas.isEmpty
                          ? 'Set up'
                          : '${data.areas.length} selected',
                      () => open(_areas(b)),
                    ),
                    _Row(
                      Icons.event_available_outlined,
                      'Daily booking limit',
                      '${data.catalogue['maxBookingsPerDay'] ?? 1} per day',
                      () => calendar('settings'),
                    ),
                    _Row(
                      Icons.groups_outlined,
                      'Operators',
                      '',
                      () => open(BusinessOperatorsScreen(business: b)),
                    ),
                    _Row(
                      Icons.history,
                      'Activity log',
                      '',
                      () => open(_StudioLog(b)),
                    ),
                    _Row(
                      Icons.settings_outlined,
                      'Business settings',
                      '',
                      () => open(_StudioSettings(b)),
                    ),
                    _Row(
                      Icons.visibility_outlined,
                      'View customer listing',
                      '',
                      () => open(_Preview(data)),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        );
      });
}

class _Panel extends StatelessWidget {
  const _Panel(this.children);
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: children,
          ),
        ),
      );
}

class _Menu extends StatelessWidget {
  const _Menu(this.children);
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        margin: const EdgeInsets.only(top: 10),
        child: Column(
          children: [
            for (final (i, row) in children.indexed) ...[
              if (i > 0) const Divider(height: 1, indent: 56),
              row,
            ],
          ],
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row(this.icon, this.title, this.value, this.onTap, {this.subtitle});
  final IconData icon;
  final String title, value;
  final String? subtitle;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 10),
          child: Row(
            spacing: 9,
            children: [
              _Glyph(icon),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    if (subtitle != null)
                      Text(subtitle!,
                          style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
              if (value.isNotEmpty)
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 12,
                    color: businessAccent(context),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              Icon(Icons.chevron_right,
                  color: businessAccent(context), size: 18),
            ],
          ),
        ),
      );
}

class _Glyph extends StatelessWidget {
  const _Glyph(this.icon, {this.size = 20});
  final IconData icon;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: _leaf,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, size: size, color: _green),
      );
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {this.alert = false});
  final String text;
  final bool alert;
  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: alert ? _cream : _leaf,
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          text,
          style: TextStyle(
            color: alert ? _amber : _green,
            fontWeight: FontWeight.bold,
            fontSize: 12,
          ),
        ),
      );
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, {this.caption, this.onTap});
  final String title;
  final String? caption;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Row(
        spacing: 6,
        children: [
          Expanded(child: Text(title, style: _title)),
          if (caption != null)
            onTap == null
                ? _Pill(caption!)
                : TextButton(onPressed: onTap, child: Text(caption!)),
        ],
      );
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 5),
        child: Text(title, style: _title),
      );
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value, this.onTap, {this.alert = false});
  final String label, value;
  final VoidCallback onTap;
  final bool alert;
  @override
  Widget build(BuildContext context) => Material(
        color: alert ? _cream : _leaf,
        borderRadius: BorderRadius.circular(13),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 12),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: 5,
              children: [
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: _small.copyWith(
                    fontSize: 12,
                    color: alert ? _amber : _green,
                  ),
                ),
                Text(
                  value,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: alert ? _amber : _green,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class _CalendarWarning extends StatelessWidget {
  const _CalendarWarning(this.retry);
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => TextButton.icon(
        icon: const Icon(Icons.refresh),
        label: const Text('Offline bookings unavailable. Retry'),
        onPressed: retry,
      );
}

class _StudioSettings extends StatelessWidget {
  const _StudioSettings(this.b);
  final Business b;
  @override
  Widget build(BuildContext context) {
    void open(Widget screen) => Navigator.push(
          context,
          ModuleRoute<void>.business(builder: (_) => screen),
        );
    return BusinessWorkspace(
      builder: (context) => Scaffold(
        appBar: AppBar(title: const Text('Business settings')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(b.name, style: _title),
              _Menu([
                _Row(
                  Icons.storefront_outlined,
                  'Studio profile',
                  '',
                  () => open(
                    EventServiceCatalogueScreen(
                      business: b,
                      service: 'PHOTOGRAPHY',
                      photographySettings: true,
                    ),
                  ),
                  subtitle: 'About your studio and listing visibility',
                ),
                _Row(
                  Icons.collections_outlined,
                  'Portfolio',
                  '',
                  () => open(
                    EventServiceCatalogueScreen(
                      business: b,
                      service: 'PHOTOGRAPHY',
                      galleryOnly: true,
                    ),
                  ),
                  subtitle: 'Photos shown to customers',
                ),
                _Row(
                  Icons.location_on_outlined,
                  'Service areas',
                  '',
                  () => open(_areas(b)),
                ),
                _Row(
                  Icons.tune,
                  'Booking settings',
                  '',
                  () => open(_calendar(b, initialView: 'settings')),
                  subtitle: 'Booking window, minimum notice and daily limit',
                ),
                _Row(
                  Icons.workspace_premium_outlined,
                  'Service plans',
                  '',
                  () => open(ServiceSubscriptionScreen(business: b)),
                ),
                _Row(
                  Icons.groups_outlined,
                  'Operators',
                  '',
                  () => open(BusinessOperatorsScreen(business: b)),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview(this.data);
  final _Studio data;
  @override
  Widget build(BuildContext context) {
    final b = data.business;
    final photos =
        (data.catalogue['photos'] as List? ?? const []).whereType<String>();
    return BusinessWorkspace(
      builder: (context) => Scaffold(
        appBar: AppBar(title: const Text('View customer listing')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _Panel([
                if (photos.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: photographyImage(photos.first, height: 190),
                  ),
                Text(b.name, style: _title),
                if (b.address != null) Text(b.address!),
                if (data.status != 'Accepting inquiries')
                  Text('Preview only · ${data.status}'),
                if ((data.catalogue['about'] ?? '')
                    .toString()
                    .trim()
                    .isNotEmpty)
                  Text(data.catalogue['about']),
              ]),
              for (final packages in [true, false])
                if (data.live.any(
                  (row) => (row['kind'] == 'PACKAGE') == packages,
                )) ...[
                  _Section(
                    packages ? 'Wedding packages' : 'Individual services',
                  ),
                  for (final item in data.live.where(
                    (row) => (row['kind'] == 'PACKAGE') == packages,
                  ))
                    Card(
                      child: ListTile(
                        title: Text(item['name'] ?? 'Photography'),
                        subtitle: PhotographyCustomerOfferPrice(
                          item: Map<String, dynamic>.from(item),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => PhotographyCustomerDetailScreen(
                              vendor: {
                                'businessId': b.id,
                                'name': b.name,
                                'catalogue': data.catalogue,
                              },
                              item: Map<String, dynamic>.from(item),
                              cityId: b.cityId ?? '',
                              eventType: '',
                              date: studioNow(),
                              guests: 1,
                              location: b.address ?? '',
                              need: packages ? 'wedding' : 'event',
                              preview: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              if (data.live.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text('No active packages or services yet.'),
                ),
              if (photos.length > 1) ...[
                const _Section('Portfolio'),
                for (final photo in photos.skip(1))
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: photographyImage(photo, height: 180),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
