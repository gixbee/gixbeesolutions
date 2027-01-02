import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../business/service_subscription_screen.dart';
import 'hall_access.dart';
import 'hall_booking_settings_screen.dart';
import 'hall_enquiries_inbox_screen.dart';
import 'hall_entry.dart';
import 'hall_manage_screen.dart';
import 'hall_offline_booking_screen.dart';
import 'hall_owner_availability.dart';

class HallCalendarScreen extends HallAccessScreen {
  const HallCalendarScreen({
    super.key,
    required super.business,
    required String this.hallId,
    this.operatorHallName,
    this.hallName,
    this.initialDate,
  });

  const HallCalendarScreen.all({super.key, required super.business})
      : hallId = null,
        operatorHallName = null,
        hallName = null,
        initialDate = null;

  final String? hallId;
  final String? operatorHallName;
  final String? hallName;
  final DateTime? initialDate;

  @override
  String? get operatorHallId => operatorHallName == null ? null : hallId;

  @override
  Widget buildVerified(Business current) {
    final calendar = _HallCalendar(
        business: current,
        hallId: hallId,
        hallName: operatorHallName ?? hallName,
        operatorView: operatorHallName != null,
        initialDate: initialDate);
    return operatorHallName == null
        ? ServiceCalendarGate(business: current, child: calendar)
        : calendar;
  }
}

class _HallCalendar extends ConsumerStatefulWidget {
  const _HallCalendar(
      {required this.business,
      required this.hallId,
      required this.operatorView,
      this.hallName,
      this.initialDate});
  final Business business;
  final String? hallId;
  final String? hallName;
  final bool operatorView;
  final DateTime? initialDate;

  @override
  ConsumerState<_HallCalendar> createState() => _HallCalendarState();
}

class _HallCalendarState extends ConsumerState<_HallCalendar> {
  bool get _all => widget.hallId == null;
  bool get _dayView => widget.initialDate != null;
  String get _businessId => widget.business.id;
  late DateTime _selected;
  List<HallRow> _halls = [];
  Map<String, HallAvailability> _months = {};
  bool _loading = true;
  bool _busy = false;
  Object? _error;
  int _generation = 0;
  Duration get _offset => _months.values.firstOrNull?.offset ?? hallIndiaOffset;
  DateTime get _today => hallCivilDay(DateTime.now(), _offset);
  List<HallRow> get _saved =>
      _halls.where((h) => h['packageSaved'] != false).toList();

  @override
  void initState() {
    super.initState();
    _selected = widget.initialDate ?? _today;
    ref.listenManual(serviceCalendarRevisionProvider(_businessId), (_, __) {
      if (mounted) _load();
    });
    _load();
  }

  Future<void> _load() async {
    final current = ++_generation;
    final repo = ref.read(hallRepositoryProvider);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final halls = _all
          ? await repo.listHalls(_businessId)
          : <HallRow>[
              {
                'id': widget.hallId,
                'name': widget.hallName ?? widget.business.name
              }
            ];
      if (!mounted || current != _generation) return;
      final records = await Future.wait(
          halls.where((h) => h['packageSaved'] != false).map((h) async {
        final id = h['id'] as String;
        return MapEntry(
            id,
            await HallAvailability.load(repo, _businessId, id, _selected,
                month: true));
      }));
      if (!mounted || current != _generation) return;
      setState(() {
        _halls = halls;
        _months = Map.fromEntries(records);
        _loading = false;
      });
    } catch (error) {
      if (!mounted || current != _generation) return;
      setState(() {
        _halls = [];
        _months = {};
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    if (mounted) await _load();
  }

  void _changeDate(DateTime day) {
    final reload = !DateUtils.isSameMonth(_selected, day);
    setState(() => _selected = day);
    if (reload) _load();
  }

  bool _canRelease(HallRow row) =>
      row['offlineBookingId'] == null &&
      (!widget.operatorView || row['hallId'] == widget.hallId);

  Future<void> _write(Future<void> Function(HallRepository repo) action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(ref.read(hallRepositoryProvider));
    } catch (e) {
      if (mounted) {
        showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _load();
      }
    }
  }

  Future<void> _block(DateTime start, DateTime end) async {
    var reason = 'temp';
    var notes = '';
    final ok = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, setDialog) => AlertDialog(
                    title: const Text('Block availability'),
                    content: SingleChildScrollView(
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 14,
                            children: [
                          Text('${_stamp(start)} – ${_stamp(end)}'),
                          DropdownButtonFormField<String>(
                              initialValue: reason,
                              isExpanded: true,
                              decoration:
                                  const InputDecoration(labelText: 'Reason'),
                              items: const [
                                DropdownMenuItem(
                                    value: 'temp',
                                    child: Text('Temporary block')),
                                DropdownMenuItem(
                                    value: 'maintenance',
                                    child: Text('Maintenance')),
                                DropdownMenuItem(
                                    value: 'other', child: Text('Other')),
                              ],
                              onChanged: (v) => setDialog(() => reason = v!)),
                          TextField(
                              maxLength: 300,
                              maxLines: 2,
                              onChanged: (v) => notes = v.trim(),
                              decoration: const InputDecoration(
                                  labelText: 'Notes (optional)')),
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancel')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Block')),
                    ])));
    if (!mounted || ok != true) return;
    await _write((repo) async {
      await repo.createBlock(_businessId, widget.hallId!, {
        'startAt': start.toIso8601String(),
        'endAt': end.toIso8601String(),
        'reason': reason,
        'notes': notes,
      });
    });
  }

  String _stamp(DateTime instant) =>
      DateFormat('d MMM yyyy, h:mm a').format(instant.toUtc().add(_offset));

  Future<void> _range({required bool release}) async {
    final today = _today;
    final last = DateTime(today.year + 3, today.month, today.day);
    final first = _selected.isBefore(today) || _selected.isAfter(last)
        ? today
        : _selected;
    final range = await showDateRangePicker(
        context: context,
        firstDate: today,
        lastDate: last,
        initialDateRange: DateTimeRange(start: first, end: first),
        saveText: 'Apply');
    if (range == null || !mounted) return;
    final start = hallMidnight(range.start, _offset);
    final end = hallMidnight(range.end, _offset).add(const Duration(days: 1));
    if (!release) return _block(start, end);
    final repo = ref.read(hallRepositoryProvider);
    try {
      final data = await repo.getCalendar(_businessId, widget.hallId!,
          from: start, to: end);
      if (!mounted) return;
      final matching =
          HallAvailability(data).blocks.where(_canRelease).toList();
      if (matching.isEmpty) {
        showGxSnack(context, 'No manual blocks in that range.');
        return;
      }
      final ok = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                  title: Text('Release ${matching.length} manual block(s)?'),
                  content: SingleChildScrollView(
                      child: Text(
                          'Each block will be released in full, including any days outside your selection.\n\n${matching.map(_blockText).join('\n\n')}')),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Release')),
                  ]));
      if (!mounted || ok != true) return;
      await _write((repo) async {
        for (final block in matching) {
          await repo.releaseBlock(_businessId, block['id'] as String);
        }
      });
    } catch (e) {
      if (mounted) {
        showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
      }
    }
  }

  String _blockText(HallRow row) {
    final start = DateTime.tryParse('${row['startAt']}');
    final end = DateTime.tryParse('${row['endAt']}');
    if (start == null || end == null) return '${row['reason'] ?? 'Blocked'}';
    return '${_stamp(start)} – ${_stamp(end)}';
  }

  void _requests() => _open(HallEnquiriesInboxScreen(
      business: widget.business,
      hallId: widget.hallId,
      operatorHallName: widget.operatorView ? widget.hallName : null));

  void _offline({String? slotId, String? bookingId}) =>
      _open(HallOfflineBookingScreen(
        business: widget.business,
        hallId: widget.hallId,
        operatorHallName: widget.operatorView ? widget.hallName : null,
        initialDate: _selected,
        initialSlotId: slotId,
        booking: bookingId == null
            ? null
            : {'id': bookingId, 'hallId': widget.hallId},
      ));

  @override
  Widget build(BuildContext context) => HallCalendarPage(
        title: _all
            ? 'All halls calendar'
            : _dayView
                ? 'Manage availability'
                : widget.operatorView
                    ? 'Hall calendar'
                    : 'Calendar & Availability',
        actions: [
          if (!widget.operatorView && (!_all || _saved.length == 1))
            IconButton(
                tooltip: 'Booking settings',
                icon: const Icon(Icons.tune),
                onPressed: _loading || _error != null
                    ? null
                    : () => _open(HallBookingSettingsScreen(
                        business: widget.business,
                        hallId: widget.hallId ?? _saved.single['id'] as String,
                        hallName: widget.hallName ??
                            (_all ? hallLabel(_saved.single) : null)))),
          IconButton(
              tooltip: 'Refresh calendar',
              icon: const Icon(Icons.refresh),
              onPressed: _loading || _busy ? null : _load),
        ],
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? GxNetworkError(
                    error: _error,
                    title: 'Hall calendar unavailable',
                    onRetry: _load)
                : Builder(builder: _body),
      );

  Widget _body(BuildContext context) {
    final saved = _saved;
    final now = DateTime.now().toUtc();
    final selected = _selected;
    int openCount(DateTime day) => _months.values
        .where((m) => m.slots(day, now).any((slot) =>
            slot.state == HallSlotState.available && slot.start.isAfter(now)))
        .length;
    final single = _months[widget.hallId];
    final slots = single?.slots(selected, now).toList() ?? const <HallSlot>[];
    final date = DateFormat('EEE, d MMM yyyy').format(selected);
    final dayStart = hallMidnight(selected, _offset);
    final dayEnd = dayStart.add(const Duration(days: 1));
    final count = saved.length;
    return RefreshIndicator(
        onRefresh: _load,
        child: AbsorbPointer(
            absorbing: _busy,
            child: ListView(
                padding: const EdgeInsets.all(14),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  HallPanel(tint: true, children: [
                    Text(widget.hallName ?? widget.business.name,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.bold)),
                    Text(_all
                        ? '$count ${count == 1 ? 'hall' : 'halls'} · One calendar'
                        : '${widget.hallName == null ? 'Availability and bookings' : widget.business.name} · ${_offset == Duration.zero ? 'UTC' : 'IST'}'),
                  ]),
                  if (widget.operatorView)
                    ListTile(
                        leading: const Icon(Icons.inbox_outlined),
                        title: const Text('Assigned booking requests'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _requests),
                  if (_all && _halls.isEmpty) ...[
                    const SizedBox(height: 14),
                    HallPanel(children: [
                      const Text('Add your first hall to manage availability.'),
                      FilledButton(
                          onPressed: () =>
                              _open(HallEntry(business: widget.business)),
                          child: const Text('Add a hall')),
                    ]),
                  ],
                  if (!_dayView && count > 0) ...[
                    const SizedBox(height: 12),
                    _Month(
                        selected: selected,
                        today: _today,
                        onChange: _changeDate,
                        total: count,
                        openCount: openCount,
                        availability: single,
                        now: now),
                  ],
                  if (count > 0) ...[
                    const SizedBox(height: 10),
                    if (_dayView)
                      _Bar(
                          title: date,
                          day: true,
                          onStep: (n) => _changeDate(DateTime(
                              selected.year, selected.month, selected.day + n)))
                    else
                      Row(children: [
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text(date,
                                  style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.bold)),
                              if (_all)
                                Text(
                                    '${openCount(selected)} of $count halls have an open slot'),
                            ])),
                        OutlinedButton(
                            onPressed: () => _changeDate(_today),
                            child: const Text('Today')),
                      ]),
                  ],
                  if (_all)
                    for (final hall in _halls) ...[
                      const SizedBox(height: 12),
                      _overview(hall, now),
                    ],
                  if (single != null) ...[
                    if (slots.isEmpty)
                      const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                              'No booking slots enabled. Set them under Pricing & packages.')),
                    for (final slot in slots) ...[
                      const SizedBox(height: 10),
                      _slotCard(slot, now),
                    ],
                    // A slot can be disabled or removed after it was booked.
                    for (final b in single.blocks.where((b) =>
                        b['offlineBookingId'] != null &&
                        single.overlaps(b, dayStart, dayEnd) &&
                        !slots.any((s) => s.record == b)))
                      ListTile(
                          leading: const Icon(Icons.event_note),
                          title: const Text('Offline booking'),
                          subtitle: Text(_blockText(b)),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () =>
                              _offline(bookingId: b['offlineBookingId'])),
                    for (final b in single.blocks.where((b) =>
                        b['offlineBookingId'] == null &&
                        (b['startAt'] == null ||
                            single.overlaps(b, dayStart, dayEnd)))) ...[
                      const SizedBox(height: 10),
                      HallPanel(children: [
                        Text(_blockText(b)),
                        Text([b['reason'], b['notes']]
                            .whereType<String>()
                            .where((value) => value.isNotEmpty)
                            .join(' · ')),
                        if (_canRelease(b))
                          OutlinedButton(
                              onPressed: () => _write((repo) =>
                                  repo.releaseBlock(
                                      _businessId, b['id'] as String)),
                              child: const Text('Release'))
                        else
                          const Tooltip(
                              message: 'Venue block managed by the owner',
                              child: Icon(Icons.lock_outline)),
                      ]),
                    ],
                    for (final r in single.reservations
                        .where((r) => single.overlaps(r, dayStart, dayEnd)))
                      ListTile(
                          leading: const Icon(Icons.event_available),
                          title: Text(r['status'] == 'HELD'
                              ? 'Awaiting advance'
                              : 'Confirmed'),
                          subtitle: Text(_blockText(r)),
                          onTap: _requests),
                    if (!selected.isBefore(_today)) ...[
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                          onPressed: () => _block(dayStart, dayEnd),
                          icon: const Icon(Icons.block),
                          label: const Text('Block full day')),
                    ],
                    TextButton(
                        onPressed: () => _range(release: false),
                        child: const Text('Block a date range')),
                    TextButton(
                        onPressed: () => _range(release: true),
                        child: const Text('Release a date range')),
                  ],
                  if (_busy) const LinearProgressIndicator(),
                ])));
  }

  Widget _overview(HallRow hall, DateTime now) {
    final id = hall['id'] as String;
    final data = _months[id];
    return HallPanel(children: [
      Row(children: [
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(hallLabel(hall),
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          Text(data == null
              ? 'Setup required · No booking slots yet'
              : [
                  hall['spaceType'] == 'outdoor' ? 'Outdoor' : 'Indoor',
                  if (hall['listingActive'] == false) 'Listing paused'
                ].join(' · ')),
        ])),
        Flexible(
            child: TextButton(
                onPressed: () => _open(data == null
                    ? HallManageScreen(business: widget.business, hallId: id)
                    : HallCalendarScreen(
                        business: widget.business,
                        hallId: id,
                        hallName: hallLabel(hall),
                        initialDate: _selected)),
                child: Text(data == null ? 'Finish setup ›' : 'Manage day ›'))),
      ]),
      if (data != null)
        for (final s in data.slots(_selected, now, overview: true))
          _slotTitle(s),
    ]);
  }

  Widget _slotTitle(HallSlot slot) => Row(children: [
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(slot.label, style: const TextStyle(fontWeight: FontWeight.bold)),
          Text(slot.times(_offset), style: const TextStyle(fontSize: 13)),
        ])),
        const SizedBox(width: 8),
        Flexible(
            child: DecoratedBox(
                decoration: BoxDecoration(
                    color: slot.state.color.withValues(alpha: 0.11),
                    borderRadius: BorderRadius.circular(18)),
                child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    child: Text(slot.state.label,
                        style: TextStyle(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                    ? null
                                    : slot.state.color,
                            fontWeight: FontWeight.bold,
                            fontSize: 12))))),
      ]);

  Widget _slotCard(HallSlot slot, DateTime now) {
    final enabled = slot.state == HallSlotState.available;
    return HallPanel(children: [
      _slotTitle(slot),
      if (enabled) ...[
        Wrap(spacing: 12, runSpacing: 5, children: [
          for (final type in ['NoAc', 'Ac'])
            if (slot.offer['offer$type'] != false &&
                slot.offer['price$type'] is num &&
                (slot.offer['price$type'] as num) > 0)
              Text(
                  '${type == 'NoAc' ? 'Without AC' : 'With AC'} · ${hallRupees(slot.offer['price$type'] as num)}'),
        ]),
        FilledButton.icon(
            onPressed: () => _offline(slotId: slot.id),
            icon: const Icon(Icons.add),
            label: const Text('Add offline booking')),
        OutlinedButton(
            onPressed: () => _block(slot.start, slot.end),
            child: const Text('Block slot')),
      ] else if (slot.state == HallSlotState.offline)
        OutlinedButton(
            onPressed: () =>
                _offline(bookingId: slot.record!['offlineBookingId']),
            child: const Text('Manage booking'))
      else if (slot.state == HallSlotState.confirmed ||
          slot.state == HallSlotState.held)
        OutlinedButton(
            onPressed: _requests, child: const Text('Manage booking'))
      else if (!slot.end.isAfter(now))
        const Text('Past time · Read only'),
    ]);
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.title, required this.onStep, this.day = false});
  final String title;
  final bool day;
  final ValueChanged<int> onStep;
  @override
  Widget build(BuildContext context) => Row(children: [
        IconButton(
            tooltip: day ? 'Previous day' : 'Previous month',
            onPressed: () => onStep(-1),
            icon: const Icon(Icons.chevron_left)),
        Expanded(
            child: Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 17))),
        IconButton(
            tooltip: day ? 'Next day' : 'Next month',
            onPressed: () => onStep(1),
            icon: const Icon(Icons.chevron_right)),
      ]);
}

class _Month extends StatelessWidget {
  const _Month(
      {required this.selected,
      required this.today,
      required this.onChange,
      required this.total,
      required this.openCount,
      required this.availability,
      required this.now});
  final DateTime selected, today, now;
  final ValueChanged<DateTime> onChange;
  final int total;
  final int Function(DateTime) openCount;
  final HallAvailability? availability;

  @override
  Widget build(BuildContext context) {
    final first = DateTime(selected.year, selected.month);
    final offset = first.weekday % 7;
    final days = DateUtils.getDaysInMonth(first.year, first.month);
    final all = availability == null;
    const free = Color(0xff117747),
        some = Color(0xffb97819),
        none = Color(0xffb42b35);
    Widget dot(Color color) => Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color));
    Widget cell(int day) {
      if (day < 1 || day > days) return const SizedBox.shrink();
      final date = DateTime(first.year, first.month, day);
      final past = date.isBefore(today);
      final active = DateUtils.isSameDay(date, selected);
      final count = openCount(date);
      final states = availability?.slots(date, now).map((s) => s.state).toSet();
      final colors = all
          ? [
              count == 0
                  ? none
                  : count == total
                      ? free
                      : some
            ]
          : states!.isEmpty
              ? [HallSlotState.past.color]
              : states.map((s) => s.color);
      return Semantics(
          button: true,
          selected: active,
          label:
              '${DateFormat.yMMMMd().format(date)}, $count halls with open slots',
          child: InkWell(
              onTap: () => onChange(date),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color:
                          active ? Theme.of(context).colorScheme.primary : null,
                      border: DateUtils.isSameDay(date, today)
                          ? Border.all(
                              color: Theme.of(context).colorScheme.primary)
                          : null),
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        FittedBox(
                            child: Text('$day',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: active
                                        ? Theme.of(context)
                                            .colorScheme
                                            .onPrimary
                                        : past
                                            ? Colors.grey
                                            : null))),
                        Wrap(
                            spacing: 2,
                            runSpacing: 2,
                            alignment: WrapAlignment.center,
                            children: [
                              if (past)
                                dot(Colors.grey)
                              else
                                for (final c in colors)
                                  dot(active ? Colors.white : c),
                            ]),
                      ]))));
    }

    final legend = all
        ? {'All halls have space': free, 'Some have space': some, 'None': none}
        : {for (final s in HallSlotState.values) s.label: s.color};
    return HallPanel(children: [
      _Bar(
          title: DateFormat('MMMM yyyy').format(first),
          onStep: (n) => onChange(DateTime(first.year, first.month + n))),
      Row(children: [
        for (final name in 'SMTWTFS'.split(''))
          Expanded(
              child: Center(
                  child: Text(name,
                      style: const TextStyle(fontWeight: FontWeight.bold))))
      ]),
      for (int i = 1 - offset; i <= days; i += 7)
        Row(children: [
          for (int j = 0; j < 7; j++) Expanded(child: cell(i + j))
        ]),
      Wrap(spacing: 12, runSpacing: 6, children: [
        for (final entry in legend.entries)
          Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
            dot(entry.value),
            Flexible(
                child: Text(entry.key, style: const TextStyle(fontSize: 12)))
          ]),
      ]),
    ]);
  }
}
