import 'dart:async';
import '../../shared/widgets/module_route.dart';
import '../../shared/widgets/business_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../theme.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_empty.dart';
import '../../repositories/events_repository.dart';
import '../../repositories/business_repository.dart';
import '../business/service_subscription_screen.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/gx_snackbar.dart';
import 'event_plan_detail_screen.dart';
import 'photography_calendar_math.dart';
import 'event_plans_screen.dart';
import 'event_vendor_calendar_screen.dart';
import 'calendar_booking_history_screen.dart';

part 'photography_studio_calendar.dart';
part 'photography_studio_forms.dart';

/// Owner schedule for photography, catering or decoration. Confirmed Gixbee quotes,
/// outside bookings, and unavailable days all come from the vendor interval
/// calendar. [service] selects which confirmed quotes are shown.
class PhotographyOwnerCalendarScreen extends StatelessWidget {
  const PhotographyOwnerCalendarScreen({
    super.key,
    required this.business,
    this.service = 'PHOTOGRAPHY',
    this.initialDate,
    this.initialView = 'calendar',
    this.existingBooking,
    this.onOpenBooking,
  });
  final Business business;
  final String service;

  final DateTime? initialDate;
  final String initialView;
  final Map<String, dynamic>? existingBooking;
  final Future<void> Function(BuildContext, Map<String, dynamic>)?
      onOpenBooking;
  @override
  Widget build(BuildContext context) => service == 'PHOTOGRAPHY'
      ? BusinessWorkspace(builder: (_) => _StudioCalendar(this))
      : _SharedCalendar(business: business, service: service);
}

class _SharedCalendar extends ConsumerStatefulWidget {
  const _SharedCalendar({required this.business, required this.service});
  final Business business;
  final String service;
  bool get catering => service == 'CATERING';

  @override
  ConsumerState<_SharedCalendar> createState() =>
      _PhotographyOwnerCalendarScreenState();
}

/// Catering owner calendar. Same schedule as photography, filtered to
/// confirmed catering quotes and the catering booking settings.
class CateringOwnerCalendarScreen extends PhotographyOwnerCalendarScreen {
  const CateringOwnerCalendarScreen({super.key, required super.business})
      : super(service: 'CATERING');
}

class _PhotographyOwnerCalendarScreenState
    extends ConsumerState<_SharedCalendar> {
  static const _green = Color(0xFF12B76A);
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  late DateTime _selected = DateUtils.dateOnly(DateTime.now());
  late Future<List<Map<String, dynamic>>> _bookings = _loadBookings();
  final _blocked = <String>{};
  String _tab = 'calendar';
  bool _busy = false;
  bool _settingsLoaded = false;
  String? _settingsError;
  int _revision = 0;
  Map<String, dynamic> _catalogue = {};
  int _dailyLimit = 1;
  int _advanceDays = 365;
  int _noticeDays = 0;

  bool get _catering => widget.catering;
  bool get _decoration => widget.service == 'DECORATION';
  String get _noun => _decoration
      ? 'bookings'
      : _catering
          ? 'events'
          : 'shoots';
  String get _addLabel => _decoration
      ? 'Add booking'
      : _catering
          ? 'Add event'
          : 'Add shoot';
  String get _fallbackTitle => _decoration
      ? 'Decoration booking'
      : _catering
          ? 'Catering event'
          : 'Photography shoot';
  String get _legend =>
      'Green: open · Orange: $_noun · Red: full · Grey: unavailable';

  String _key(DateTime date) => DateFormat('yyyy-MM-dd').format(date);

  @override
  void initState() {
    super.initState();
    _blocked.addAll(widget.business.offlineDays.map(_key));
    ref.listenManual(
      serviceCalendarRevisionProvider(widget.business.id),
      (_, __) => _reconcileAvailability(),
    );
    _loadSettings();
  }

  Future<void> _reconcileAvailability() async {
    if (!mounted) return;
    setState(() {
      _bookings = _loadBookings();
    });
    try {
      final units = await ref.read(myBusinessesProvider.future);
      if (!mounted) return;
      final unit = units.where((b) => b.id == widget.business.id).firstOrNull;
      if (unit != null) {
        setState(
          () => _blocked
            ..clear()
            ..addAll(unit.offlineDays.map(_key)),
        );
      }
    } catch (_) {
      // Retain the last known blocks while dashboard access is unavailable.
    }
  }

  Future<List<Map<String, dynamic>>> _loadBookings() => ref
      .read(eventsRepositoryProvider)
      .vendorCalendarOverview(widget.business.id, service: widget.service);

  Future<void> _loadSettings() async {
    if (mounted) {
      setState(() {
        _settingsLoaded = false;
        _settingsError = null;
      });
    }
    try {
      final result = await ref
          .read(eventsRepositoryProvider)
          .catalogue(widget.business.id, widget.service);
      if (!mounted) return;
      final c = Map<String, dynamic>.from(result['catalogue'] as Map? ?? {});
      setState(() {
        _revision = (result['revision'] as num?)?.toInt() ?? 0;
        _catalogue = c;
        _dailyLimit = (c['maxBookingsPerDay'] as num?)?.toInt() ?? 1;
        _advanceDays = (c['maxAdvanceDays'] as num?)?.toInt() ?? 365;
        _noticeDays = (c['minNoticeDays'] as num?)?.toInt() ?? 0;
        _settingsLoaded = true;
        _settingsError = null;
      });
    } catch (error) {
      if (mounted) setState(() => _settingsError = eventError(error));
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _bookings = _loadBookings();
    });
    await _loadSettings();
  }

  DateTime? _begin(Map<String, dynamic> item) =>
      PhotographyCalendarMath.inIndia(item['startAt']);

  DateTime? _finish(Map<String, dynamic> item) =>
      PhotographyCalendarMath.inIndia(item['endAt']);

  bool _same(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  List<Map<String, dynamic>> _forDay(
    List<Map<String, dynamic>> items,
    DateTime date,
  ) =>
      PhotographyCalendarMath.onDay(items, date);

  Future<void> _markOffline(bool blocked) async {
    if (_busy) return;
    final day = _selected;
    setState(() => _busy = true);
    try {
      await ref
          .read(eventsRepositoryProvider)
          .setUnavailable(widget.business.id, day, blocked: blocked);
      if (!mounted) return;
      setState(() {
        if (blocked) {
          _blocked.add(_key(day));
        } else {
          _blocked.remove(_key(day));
        }
      });
    } catch (error) {
      if (mounted &&
          await handleServiceRestriction(
            context,
            ref,
            widget.business,
            error,
          )) {
        return;
      }
      if (mounted) showGxSnack(context, eventError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveSettings() async {
    if (_busy || !_settingsLoaded || _noticeDays > _advanceDays) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(eventsRepositoryProvider)
          .saveCatalogue(widget.business.id, widget.service, _revision, {
        ..._catalogue,
        'maxBookingsPerDay': _dailyLimit,
        'maxAdvanceDays': _advanceDays,
        'minNoticeDays': _noticeDays,
      });
      if (!mounted) return;
      setState(() {
        _revision = (result['revision'] as num).toInt();
        _catalogue = Map<String, dynamic>.from(result['catalogue'] as Map);
      });
      showGxSnack(context, 'Booking settings saved');
    } catch (error) {
      if (mounted &&
          await handleServiceRestriction(
            context,
            ref,
            widget.business,
            error,
          )) {
        return;
      }
      if (mounted) showGxSnack(context, eventError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addDecorationBooking() async {
    final added = await EventVendorCalendarScreen.addForDay(
      context,
      ref,
      widget.business.id,
      _selected,
    );
    if (mounted && added) await _refresh();
  }

  Future<void> _openOutsideBookings() async {
    await Navigator.of(context).push<void>(
      ModuleRoute.business(
        builder: (_) =>
            EventVendorCalendarScreen(businessId: widget.business.id),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openPlan(Map<String, dynamic> item) async {
    final id = item['planId'];
    if (id is! String || id.isEmpty) return;
    await Navigator.of(context).push<void>(
      ModuleRoute.business(builder: (_) => EventPlanDetailScreen(planId: id)),
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Calendar & Bookings'),
          actions: [
            IconButton(
              tooltip: 'Refresh calendar',
              onPressed: _busy ? null : _refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final (tab, label) in const [
                      ('calendar', 'Calendar'),
                      ('register', 'Bookings'),
                      ('settings', 'Settings'),
                    ])
                      ChoiceChip(
                        label: Text(
                          label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight:
                                _tab == tab ? FontWeight.w700 : FontWeight.w500,
                            color: _tab == tab
                                ? businessAccent(context)
                                : context.gx.ink,
                          ),
                        ),
                        selected: _tab == tab,
                        showCheckmark: false,
                        selectedColor:
                            context.gx.accent.withValues(alpha: 0.12),
                        backgroundColor: context.gx.card,
                        side: BorderSide(
                          color: _tab == tab
                              ? businessAccent(context)
                              : context.gx.border,
                        ),
                        onSelected: (_) => setState(() => _tab = tab),
                      ),
                  ],
                ),
              ),
              if (_tab == 'settings')
                Expanded(child: _settingsBody())
              else if (_tab == 'calendar' && !_settingsLoaded)
                Expanded(
                  child: _settingsError == null
                      ? const Center(child: CircularProgressIndicator())
                      : GxNetworkError(
                          error: _settingsError!,
                          title: 'Availability unavailable',
                          onRetry: _loadSettings,
                        ),
                )
              else
                Expanded(
                  child: FutureBuilder<List<Map<String, dynamic>>>(
                    future: _bookings,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return GxNetworkError(
                          error: snapshot.error,
                          title: 'Bookings unavailable',
                          onRetry: _refresh,
                        );
                      }
                      final entries = snapshot.data ?? [];
                      return _tab == 'register'
                          ? _registerBody(entries)
                          : _calendarBody(entries);
                    },
                  ),
                ),
            ],
          ),
        ),
      );

  Widget _monthBar() => Row(
        children: [
          IconButton(
            tooltip: 'Previous month',
            icon: const Icon(Icons.chevron_left),
            onPressed: () => setState(
                () => _month = DateTime(_month.year, _month.month - 1)),
          ),
          Expanded(
            child: Text(
              DateFormat('MMMM yyyy').format(_month),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: context.gx.ink,
                fontSize: 17,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Next month',
            icon: const Icon(Icons.chevron_right),
            onPressed: () => setState(
                () => _month = DateTime(_month.year, _month.month + 1)),
          ),
        ],
      );

  Widget _calendarBody(List<Map<String, dynamic>> entries) {
    final first = DateTime(_month.year, _month.month, 1);
    final pad = first.weekday % 7;
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final selectedRows = _forDay(entries, _selected);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        _monthBar(),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final label in const ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
              Expanded(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: context.gx.ink.withValues(alpha: 0.60),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: pad + days,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            childAspectRatio: 0.8,
          ),
          itemBuilder: (context, index) {
            if (index < pad) return const SizedBox.shrink();
            final date = DateTime(_month.year, _month.month, index - pad + 1);
            final booked = _forDay(entries, date).length;
            final blocked = _blocked.contains(_key(date));
            final full = booked >= _dailyLimit;
            final selected = _same(date, _selected);
            final color = blocked
                ? Colors.grey
                : full
                    ? Colors.redAccent
                    : booked > 0
                        ? Colors.orange
                        : _green;
            return InkWell(
              key: ValueKey(
                '${widget.service == 'PHOTOGRAPHY' ? 'photo' : widget.service.toLowerCase()}-day-${_key(date)}',
              ),
              onTap: () => setState(() => _selected = date),
              child: Container(
                decoration: BoxDecoration(
                  color: selected
                      ? context.gx.accent.withValues(alpha: 0.10)
                      : context.gx.card,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: selected ? context.gx.accent : context.gx.border,
                    width: selected ? 2 : 1,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '${date.day}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                    if (booked > 0)
                      Text(
                        '$booked/$_dailyLimit',
                        style: const TextStyle(fontSize: 9),
                      ),
                    Container(
                      height: 5,
                      width: 5,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 9),
        Text(
          _legend,
          style: TextStyle(
            color: context.gx.ink.withValues(alpha: 0.60),
            fontSize: 11,
          ),
        ),
        const Divider(height: 30),
        Text(
          DateFormat('EEE, d MMM yyyy').format(_selected),
          style: TextStyle(
            color: context.gx.ink,
            fontWeight: FontWeight.w900,
            fontSize: 17,
          ),
        ),
        if (_blocked.contains(_key(_selected)))
          const Chip(label: Text('Marked unavailable')),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 4,
          children: [
            TextButton.icon(
              onPressed: _busy
                  ? null
                  : () => _markOffline(!_blocked.contains(_key(_selected))),
              icon: Icon(
                _blocked.contains(_key(_selected))
                    ? Icons.event_available
                    : Icons.event_busy,
              ),
              label: Text(
                _blocked.contains(_key(_selected))
                    ? 'Mark available'
                    : 'Mark unavailable',
              ),
            ),
            TextButton.icon(
              onPressed: _decoration
                  ? _busy ||
                          _selected.isBefore(
                            DateUtils.dateOnly(DateTime.now()),
                          )
                      ? null
                      : _addDecorationBooking
                  : _openOutsideBookings,
              icon: const Icon(Icons.add_circle_outline),
              label: Text(_addLabel),
            ),
          ],
        ),
        if (selectedRows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: GxEmptyState(
              icon: Icons.event_available_outlined,
              title: 'No $_noun scheduled',
              message: 'No bookings are scheduled for this date.',
            ),
          ),
        for (final row in selectedRows) _bookingCard(row),
      ],
    );
  }

  Widget _registerBody(List<Map<String, dynamic>> items) {
    final monthEntries = items
        .where(
          (item) => PhotographyCalendarMath.overlapsMonth(item, _month),
        )
        .toList()
      ..sort(
        (a, b) => (_begin(a) ?? DateTime.utc(1900)).compareTo(
          _begin(b) ?? DateTime.utc(1900),
        ),
      );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        _monthBar(),
        Card(
          color: context.gx.card2,
          child: ListTile(
            title: Text(
              '${monthEntries.length} $_noun in this month',
              style: TextStyle(
                color: context.gx.ink,
                fontWeight: FontWeight.w900,
              ),
            ),
            subtitle: Text(
              '${monthEntries.where((x) => x['source'] == 'gixbee').length} Gixbee · '
              '${monthEntries.where((x) => x['source'] == 'offline').length} outside',
            ),
          ),
        ),
        OutlinedButton.icon(
          onPressed: _openOutsideBookings,
          icon: const Icon(Icons.add),
          label: const Text('Manage outside bookings'),
        ),
        if (monthEntries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: GxEmptyState(
              icon: Icons.event_note_outlined,
              title: 'No $_noun this month',
              message: 'Confirmed and outside bookings appear here.',
            ),
          ),
        for (final row in monthEntries) _bookingCard(row),
        const SizedBox(height: 9),
        OutlinedButton(
          onPressed: () => Navigator.of(context).push<void>(
            ModuleRoute.business(
              builder: (_) => EventPlansScreen(
                business: widget.business,
                bookingsOnly: true,
              ),
            ),
          ),
          child: const Text('Open Gixbee booking register'),
        ),
      ],
    );
  }

  Widget _bookingCard(Map<String, dynamic> item) {
    final start = _begin(item), end = _finish(item);
    final platform = item['source'] == 'gixbee';
    final title = item['title']?.toString() ?? _fallbackTitle;
    return Card(
      child: ListTile(
        leading: Icon(
          platform
              ? Icons.verified_user_outlined
              : switch (widget.service) {
                  'CATERING' => Icons.restaurant_outlined,
                  'DECORATION' => Icons.celebration_outlined,
                  _ => Icons.photo_camera_outlined,
                },
          color: context.gx.accent,
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text(
          [
            if (start != null)
              '${DateFormat('EEE d MMM · hh:mm a').format(start)} IST',
            if (end != null) 'Until ${DateFormat('hh:mm a').format(end)} IST',
            platform
                ? 'Gixbee · ${item['status'] ?? 'Confirmed'}'
                : 'Outside booking',
            if ((item['location']?.toString() ?? '').isNotEmpty)
              item['location'].toString(),
          ].join('\n'),
        ),
        trailing: platform
            ? const Icon(Icons.chevron_right)
            : IconButton(
                icon: const Icon(Icons.history),
                tooltip: 'Change history',
                onPressed: () => Navigator.push<void>(
                  context,
                  ModuleRoute.business(
                    builder: (_) => CalendarBookingHistoryScreen(
                      businessId: widget.business.id,
                      entryId: item['id'] as String,
                      title: title,
                    ),
                  ),
                ),
              ),
        onTap: platform ? () => _openPlan(item) : _openOutsideBookings,
      ),
    );
  }

  Widget _settingsBody() {
    if (!_settingsLoaded) {
      return _settingsError == null
          ? const Center(child: CircularProgressIndicator())
          : GxNetworkError(
              error: _settingsError!,
              title: 'Booking settings unavailable',
              onRetry: _loadSettings,
            );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Booking settings',
          style: TextStyle(
            color: context.gx.ink,
            fontWeight: FontWeight.w900,
            fontSize: 20,
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Maximum bookings per day',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 7,
          children: [
            for (final n in const [1, 2, 3, 4, 5, 6])
              ChoiceChip(
                label: Text('$n'),
                selected: _dailyLimit == n,
                onSelected:
                    _busy ? null : (_) => setState(() => _dailyLimit = n),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'You can confirm up to $_dailyLimit $_noun per day.',
          style: TextStyle(color: context.gx.ink.withValues(alpha: 0.60)),
        ),
        const SizedBox(height: 18),
        const Text(
          'Customer booking window',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        Wrap(
          spacing: 7,
          children: [
            for (final (days, name) in const [
              (90, '3 mo'),
              (180, '6 mo'),
              (270, '9 mo'),
              (365, '12 mo'),
            ])
              ChoiceChip(
                label: Text(name),
                selected: _advanceDays == days,
                onSelected: _busy
                    ? null
                    : (_) => setState(() {
                          _advanceDays = days;
                          if (_noticeDays > _advanceDays) _noticeDays = 0;
                        }),
              ),
          ],
        ),
        const SizedBox(height: 18),
        const Text(
          'Minimum notice before an event',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        Wrap(
          spacing: 7,
          children: [
            for (final n in const [0, 1, 2, 3, 7])
              ChoiceChip(
                label: Text(n == 0 ? 'Same day' : '$n days'),
                selected: _noticeDays == n,
                onSelected:
                    _busy ? null : (_) => setState(() => _noticeDays = n),
              ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          'These settings also apply to your catalogue and determine '
          'when customers can request a booking.',
          style: TextStyle(color: context.gx.ink.withValues(alpha: 0.60)),
        ),
        const SizedBox(height: 10),
        GxButton(
          label: 'Save booking settings',
          onTap: _busy ? null : _saveSettings,
          loading: _busy,
        ),
      ],
    );
  }
}
