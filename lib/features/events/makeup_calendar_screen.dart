import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/events_repository.dart';
import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import 'calendar_booking_history_screen.dart';
import 'event_plan_detail_screen.dart';
import 'makeup_calendar_forms.dart';
import 'makeup_calendar_model.dart';
import 'makeup_requests.dart';

class MakeupCalendarScreen extends ConsumerStatefulWidget {
  const MakeupCalendarScreen({
    super.key,
    required this.business,
    this.initialTab = 0,
    this.isOperator = false,
  });

  final Business business;
  final int initialTab;
  final bool isOperator;

  @override
  ConsumerState<MakeupCalendarScreen> createState() =>
      _MakeupCalendarScreenState();
}

class _MakeupCalendarScreenState extends ConsumerState<MakeupCalendarScreen> {
  late int _tab =
      widget.isOperator && widget.initialTab == 2 ? 0 : widget.initialTab;
  DateTime _date = makeupToday;
  bool _day = false;
  String? _detail;
  late Future<MakeupMonth> _request = _load();

  String get _id => widget.business.id;
  EventsRepository get _repo => ref.read(eventsRepositoryProvider);
  bool get _nested => _day || _detail != null;

  @override
  void initState() {
    super.initState();
    ref.listenManual(serviceCalendarRevisionProvider(_id), (_, __) {
      if (mounted) _refresh();
    });
  }

  Future<MakeupMonth> _load() async {
    final first = DateTime.utc(_date.year, _date.month);
    return MakeupMonth(
        first, await _repo.makeupCalendar(_id, makeupDate(first)));
  }

  Future<void> _refresh() async {
    setState(() {
      _request = _load();
    });
    try {
      await _request;
    } catch (_) {
      // The FutureBuilder renders an actionable retry for this request.
    }
  }

  void _back() => setState(() {
        if (_detail != null) {
          _detail = null;
        } else {
          _day = false;
        }
      });

  void _move(DateTime target) => setState(() {
        final change = !DateUtils.isSameMonth(target, _date);
        _date = target;
        if (change) _request = _load();
      });

  Future<void> _pickMonth() async {
    final target = await showModalBottomSheet<DateTime>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (dialog) => SafeArea(
          child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text('Jump to month', style: Theme.of(dialog).textTheme.titleLarge),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final month in List.generate(
                18, (i) => DateTime.utc(_date.year, _date.month + i - 5)))
              ChoiceChip(
                  label: Text(DateFormat.yMMMM('en_US').format(month)),
                  selected: DateUtils.isSameMonth(month, _date),
                  onSelected: (_) => Navigator.pop(dialog, month)),
          ]),
        ],
      )),
    );
    if (mounted && target != null) {
      _move(DateTime.utc(target.year, target.month));
    }
  }

  Future<void> _form(BuildContext context, Widget form) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      isDismissible: false,
      builder: (_) => form,
    );
    if (mounted && saved == true) {
      // Keep confirmation below any new sheet opened immediately afterwards.
      ScaffoldMessenger.of(this.context)
        ..clearSnackBars()
        ..showSnackBar(
            gxSnackBar('Calendar updated', type: GxSnackType.success));
      await _refresh();
    }
  }

  void _edit(BuildContext context, MakeupMonth month, DateTime date,
      [MakeupBooking? booking]) {
    final repo = _repo;
    _form(
        context,
        MakeupBookingForm(
          date: date,
          month: month,
          booking: booking,
          onSave: (data) =>
              repo.saveMakeupBooking(_id, data, entryId: booking?.id),
        ));
  }

  Future<void> _cancel(BuildContext context, MakeupBooking booking) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Cancel this booking?'),
        content: Text('Remove ${booking.client} from the active day schedule?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Keep booking')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Cancel booking')),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await _repo.cancelCalendarBooking(_id, booking.id);
      if (!mounted) return;
      if (_detail == booking.id) _detail = null;
      showGxSnack(this.context, 'Booking cancelled');
      await _refresh();
    } catch (error) {
      if (mounted) {
        showGxSnack(this.context, eventError(error), type: GxSnackType.error);
      }
    }
  }

  Future<void> _saveSettings(Map<String, int> changes) async {
    // Keep salon rates, packages and media intact. The server checks the
    // revision so simultaneous catalogue changes cannot be silently lost.
    final repo = _repo;
    final current = await repo.catalogue(_id, 'MAKEUP');
    await repo.saveCatalogue(_id, 'MAKEUP', current['revision'] ?? 0, {
      ...?current['catalogue'] as Map<String, dynamic>?,
      ...changes,
    });
    if (!mounted) return;
    showGxSnack(context, 'Booking settings saved', type: GxSnackType.success);
    _tab = 0;
    await _refresh();
  }

  @override
  Widget build(BuildContext context) => BusinessWorkspace(builder: (context) {
        final heading = _detail != null
            ? 'Booking'
            : _day
                ? 'Day schedule'
                : _tab == 2
                    ? 'Booking Settings'
                    : 'Calendar & Bookings';
        return PopScope(
          canPop: !_nested,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && _nested) _back();
          },
          child: Scaffold(
            appBar: AppBar(
              leading: _nested ? BackButton(onPressed: _back) : null,
              title: FittedBox(fit: BoxFit.scaleDown, child: Text(heading)),
              actions: [
                if (!_nested && _tab != 2)
                  const Padding(
                      padding: EdgeInsets.only(right: 14),
                      child: _Badge('ERP')),
              ],
            ),
            body: SafeArea(
              child: FutureBuilder<MakeupMonth>(
                future: _request,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return SingleChildScrollView(
                        child: GxNetworkError(
                      title: 'Could not load the calendar',
                      error: snapshot.error,
                      onRetry: _refresh,
                    ));
                  }
                  final month = snapshot.requireData;
                  return RefreshIndicator(
                    onRefresh: _refresh,
                    notificationPredicate: (n) => _tab != 2 && n.depth == 0,
                    child: ListView(
                      key: PageStorageKey('makeup-$_tab-$_day-$_detail'),
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
                      children: _content(context, month),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      });

  List<Widget> _content(BuildContext context, MakeupMonth month) {
    if (_detail != null) {
      final booking = month.bookings.where((b) => b.id == _detail).firstOrNull;
      return [
        if (booking == null)
          const Text('This booking is no longer active.')
        else ...[
          Text(DateFormat.yMMMMEEEEd('en_US').format(booking.start),
              style: Theme.of(context).textTheme.titleMedium),
          _card(context, month, booking, detail: true),
        ],
      ];
    }
    if (_day) {
      final day = month.days[_date.day - 1];
      return [
        _nav(),
        Align(
            alignment: Alignment.centerLeft,
            child: _Badge(day.label, color: _color(day))),
        if (day.note.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 10), child: Text(day.note)),
        const SizedBox(height: 12),
        if (day.bookings.isEmpty) const Text('No bookings on this date yet.'),
        for (final booking in day.bookings) _card(context, month, booking),
        const SizedBox(height: 14),
        FilledButton.icon(
          onPressed: day.canAdd ? () => _edit(context, month, day.date) : null,
          icon: const Icon(Icons.add),
          label: const Text('Add booking'),
        ),
        const SizedBox(height: 8),
        if (day.sharedClosure)
          const Text('This date is closed in the shared business calendar.')
        else
          OutlinedButton(
            onPressed: () => _form(
                context,
                MakeupAvailabilityForm(
                    day: day,
                    onSave: (status, note) => _repo.saveMakeupDay(
                        _id, makeupDate(day.date), status, note))),
            child: const Text('Day availability'),
          ),
      ];
    }
    return [
      Row(children: [
        for (final (i, label)
            in const ['Calendar', 'Bookings', 'Settings'].indexed)
          if (!widget.isOperator || i != 2)
            Expanded(
                child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: TextButton(
                style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  backgroundColor: _tab == i
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.surface,
                  foregroundColor: _tab == i
                      ? Theme.of(context).colorScheme.onPrimary
                      : businessAccent(context),
                ),
                onPressed: () => setState(() => _tab = i),
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
              ),
            )),
      ]),
      if (_tab == 2)
        MakeupSettingsForm(settings: month.settings, onSave: _saveSettings)
      else ...[
        _nav(),
        if (_tab == 0)
          _CalendarGrid(
              month,
              (day) => setState(() {
                    _date = day;
                    _day = true;
                  }))
        else ...[
          Row(children: [
            _stat(context, month.bookings.length, 'Bookings this month'),
            _stat(
                context,
                month.days.where((d) => d.bookings.isNotEmpty).length,
                'Days with bookings'),
          ]),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            icon: const Icon(Icons.inbox_outlined),
            label: const Text('Booking requests'),
            onPressed: () async {
              await Navigator.push<void>(
                  context,
                  ModuleRoute.business(
                      builder: (_) => MakeupRequests(
                          business: widget.business,
                          isOperator: widget.isOperator)));
              if (mounted) await _refresh();
            },
          ),
          const SizedBox(height: 10),
          if (month.bookings.isEmpty)
            const Center(child: Text('No bookings for this month yet.')),
          for (final row in month.bookings)
            Card(
                child: ListTile(
              title: Text(row.client),
              subtitle: Text([
                DateFormat.MMMEd('en_US').format(row.start),
                row.time,
                if (row.event.isNotEmpty) row.event,
                row.gixbee ? 'Gixbee' : 'Offline'
              ].join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => setState(() => _detail = row.id),
            )),
        ],
      ],
    ];
  }

  Widget _nav() {
    final unit = _day ? 'day' : 'month';
    void step(int delta) => _move(_day
        ? _date.add(Duration(days: delta))
        : DateTime.utc(_date.year, _date.month + delta));
    return Row(children: [
      IconButton(
          tooltip: 'Previous $unit',
          onPressed: () => step(-1),
          icon: const Icon(Icons.chevron_left)),
      Expanded(
          child: _day
              ? Text(DateFormat.yMMMEd('en_US').format(_date),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.bold))
              : TextButton.icon(
                  onPressed: _pickMonth,
                  icon: const Icon(Icons.calendar_month_outlined),
                  label: Text(DateFormat.yMMMM('en_US').format(_date),
                      textAlign: TextAlign.center))),
      IconButton(
          tooltip: 'Next $unit',
          onPressed: () => step(1),
          icon: const Icon(Icons.chevron_right)),
    ]);
  }

  Widget _stat(BuildContext context, int count, String label) => Expanded(
        child: Card(
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(children: [
                  Text('$count',
                      style: Theme.of(context)
                          .textTheme
                          .headlineSmall
                          ?.copyWith(color: businessAccent(context))),
                  Text(label, textAlign: TextAlign.center),
                ]))),
      );

  Widget _card(BuildContext context, MakeupMonth month, MakeupBooking row,
      {bool detail = false}) {
    final notes = row.details['notes'] ?? '';
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Badge(row.gixbee ? 'Gixbee' : 'Offline',
                    color: row.gixbee
                        ? const Color(0xff1064ba)
                        : const Color(0xffb66c00)),
                const SizedBox(height: 8),
                Text(row.client, style: Theme.of(context).textTheme.titleLarge),
                Text([if (row.event.isNotEmpty) row.event, row.time]
                    .join(' · ')),
                if (row.manual)
                  Text('Operator · ${row.details['operatorName']}'),
                if ((row.details['phone'] ?? '') != '')
                  Text(row.details['phone']),
                if (row.row['location'] != null) Text('${row.row['location']}'),
                if (notes != '')
                  Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(notes)),
                const SizedBox(height: 10),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  if (!detail)
                    OutlinedButton(
                        onPressed: () => setState(() => _detail = row.id),
                        child: const Text('Details')),
                  if (detail && !row.online)
                    OutlinedButton(
                        onPressed: () => Navigator.push<void>(
                            context,
                            ModuleRoute.business(
                              builder: (_) => CalendarBookingHistoryScreen(
                                  businessId: _id,
                                  entryId: row.id,
                                  title: row.client),
                            )),
                        child: const Text('Change history')),
                  if (row.manual) ...[
                    OutlinedButton(
                        onPressed: () => _edit(context, month, row.start, row),
                        child: Text(detail ? 'Edit booking' : 'Edit')),
                    TextButton(
                        onPressed: () => _cancel(context, row),
                        style: TextButton.styleFrom(
                            foregroundColor:
                                Theme.of(context).colorScheme.error),
                        child: Text(detail ? 'Cancel booking' : 'Cancel')),
                  ],
                  if (row.online && detail && !widget.isOperator)
                    FilledButton(
                        onPressed: () async {
                          await Navigator.push<void>(
                              context,
                              ModuleRoute.business(
                                  builder: (_) => EventPlanDetailScreen(
                                      planId: row.row['planId'],
                                      business: widget.business)));
                          if (mounted) await _refresh();
                        },
                        child: const Text('Open event plan')),
                ]),
              ],
            )));
  }
}

const _open = Color(0xff11874b);
const _busy = Color(0xffbc7400);
const _full = Color(0xffc33434);
const _closed = Color(0xff737a81);

Color _color(MakeupDay day) => day.unavailable
    ? _closed
    : day.full
        ? _full
        : day.bookings.isNotEmpty
            ? _busy
            : _open;

class _CalendarGrid extends StatelessWidget {
  const _CalendarGrid(this.month, this.onSelect);
  final MakeupMonth month;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final offset = month.days.first.date.weekday % 7;
    final today = makeupToday;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        for (final label in 'SMTWTFS'.split(''))
          Expanded(child: Center(child: Text(label)))
      ]),
      const SizedBox(height: 8),
      GridView.builder(
        primary: false,
        physics: const NeverScrollableScrollPhysics(),
        shrinkWrap: true,
        itemCount: offset + month.days.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisExtent: 48,
            crossAxisSpacing: 3,
            mainAxisSpacing: 4),
        itemBuilder: (context, i) {
          if (i < offset) return const SizedBox.shrink();
          final day = month.days[i - offset];
          final color = _color(day);
          final current = DateUtils.isSameDay(today, day.date);
          return Semantics(
            button: true,
            label:
                '${DateFormat.yMMMMd('en_US').format(day.date)}, ${day.label}',
            child: Material(
              color: color.withValues(alpha: .12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                  side: BorderSide(
                      color: color.withValues(alpha: current ? 1 : .35),
                      width: current ? 2 : 1)),
              child: InkWell(
                key: ValueKey('makeup-day-${makeupDate(day.date)}'),
                borderRadius: BorderRadius.circular(9),
                onTap: () => onSelect(day.date),
                child: Center(
                    child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(children: [
                          Text('${day.date.day}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                          if (day.bookings.isNotEmpty)
                            Text('${day.bookings.length}/${day.limit}',
                                style: const TextStyle(fontSize: 11))
                          else
                            Icon(
                                day.unavailable
                                    ? Icons.block
                                    : day.full
                                        ? Icons.close
                                        : Icons.circle,
                                color: color,
                                size: day.unavailable || day.full ? 12 : 6),
                        ]))),
              ),
            ),
          );
        },
      ),
      const SizedBox(height: 14),
      Wrap(spacing: 12, runSpacing: 8, children: [
        for (final (color, label) in const [
          (_open, 'Open'),
          (_busy, 'Has bookings'),
          (_full, 'Full'),
          (_closed, 'Unavailable')
        ])
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.circle, color: color, size: 10),
            const SizedBox(width: 5),
            Text(label),
          ]),
      ]),
      const SizedBox(height: 14),
      const Text(
          'Tap a date to see the day schedule, add bookings or change availability.'),
    ]);
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.label, {this.color = _open});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
            color: color.withValues(alpha: .13),
            borderRadius: BorderRadius.circular(20)),
        child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Text(label,
                style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: Theme.of(context).brightness == Brightness.light
                        ? Color.lerp(color, Colors.black, .3)
                        : Color.lerp(color, Colors.white, .4)))),
      );
}
