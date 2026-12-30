import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/rentals_repository.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'rental_schedule.dart';
import '../../shared/widgets/business_workspace.dart';
import 'package:intl/intl.dart';
import 'rental_offline_booking.dart';
import 'rental_requests.dart';

class RentalCalendarScreen extends ConsumerStatefulWidget {
  const RentalCalendarScreen(
      {super.key, required this.businessId, this.initialItemId});
  final String businessId;
  final String? initialItemId;
  @override
  ConsumerState<RentalCalendarScreen> createState() =>
      _RentalCalendarScreenState();
}

const _colors = {
  RentalAvailability.open: Color(0xffd6f5e6),
  RentalAvailability.partial: Color(0xffffedbb),
  RentalAvailability.full: Color(0xffffd8d7),
  RentalAvailability.disabled: Color(0xffe4e6ea),
};

class _RentalCalendarScreenState extends ConsumerState<RentalCalendarScreen> {
  late String? _itemId = widget.initialItemId;
  late DateTime _month;
  late Future<RentalSchedule> _future;
  int _tab = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final today = rentalClock(DateTime.now());
    _month = DateTime.utc(today.year, today.month);
    _future = _fetch();
  }

  Future<RentalSchedule> _fetch() async => RentalSchedule(await ref
      .read(rentalsRepositoryProvider)
      .calendar(widget.businessId, DateFormat('yyyy-MM').format(_month)));

  Future<void> _reload([int delta = 0]) async {
    setState(() {
      _month = DateTime.utc(_month.year, _month.month + delta);
      _future = _fetch();
    });
    try {
      await _future;
    } catch (_) {/* FutureBuilder shows a retry button. */}
  }

  Future<void> _jumpToMonth() async {
    var year = _month.year;
    final selected = await showModalBottomSheet<DateTime>(
      context: context,
      useSafeArea: true,
      builder: (sheet) => StatefulBuilder(
        builder: (context, update) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Jump to month',
                style: Theme.of(context).textTheme.titleLarge),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              IconButton(
                  tooltip: 'Previous year',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: year > 1 ? () => update(() => year--) : null),
              Text('$year', style: Theme.of(context).textTheme.titleMedium),
              IconButton(
                  tooltip: 'Next year',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: year < 9999 ? () => update(() => year++) : null),
            ]),
            Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.center,
                children: [
                  for (var m = 1; m <= 12; m++)
                    ChoiceChip(
                      label:
                          Text(DateFormat.MMM().format(DateTime.utc(year, m))),
                      showCheckmark: false,
                      selected: year == _month.year && m == _month.month,
                      onSelected: (_) =>
                          Navigator.pop(sheet, DateTime.utc(year, m)),
                    ),
                ]),
          ]),
        ),
      ),
    );
    if (!mounted || selected == null || selected == _month) return;
    await _reload(
        (selected.year - _month.year) * 12 + selected.month - _month.month);
  }

  Future<void> _modify(String path, RentalRow data) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(rentalsRepositoryProvider)
          .changeCalendar(widget.businessId, path, data);
      if (mounted) await _reload();
    } catch (e) {
      if (mounted) {
        showGxSnack(context,
            apiErrorMessage(e, fallback: 'Could not update this calendar.'),
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _offline(RentalSchedule schedule, DateTime day) async {
    if (schedule.operators.isEmpty || schedule.items.isEmpty) return;
    final saved = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
            builder: (_) => RentalOfflineBooking(
                businessId: widget.businessId,
                schedule: schedule,
                day: day,
                itemId: _itemId)));
    if (saved != true || !mounted) return;
    showGxSnack(context, 'Offline booking confirmed.');
    await _reload();
  }

  Future<void> _assign(RentalSchedule schedule, RentalRow row) async {
    final id = await showDialog<String>(
        context: context,
        builder: (ctx) =>
            SimpleDialog(title: const Text('Assign booking'), children: [
              for (final op in schedule.operators)
                SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, op['id']),
                    child: Text(op['name'])),
            ]));
    if (!mounted || id == null || id == row['operatorId']) return;
    final offline = row['offline'] == true;
    await _modify('${offline ? 'offline' : 'assign'}/${row['id']}',
        {'operatorId': id, if (offline) 'action': 'assign'});
  }

  Future<void> _override(
      RentalRow item, DateTime day, RentalRow? current) async {
    String state = current?['state'] ?? 'disabled',
        note = current?['note'] ?? '';
    final applied = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                scrollable: true,
                title: const Text('Day availability'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(
                      '${item['name']} · ${DateFormat('d MMM yyyy').format(day)}'),
                  DropdownButtonFormField<String>(
                      initialValue: state,
                      isExpanded: true,
                      items: const [
                        DropdownMenuItem(
                            value: 'disabled',
                            child: Text('Closed for the day')),
                        DropdownMenuItem(
                            value: 'full', child: Text('Mark full')),
                        DropdownMenuItem(
                            value: 'open', child: Text('Reopen date')),
                        DropdownMenuItem(
                            value: 'clear', child: Text('Clear override')),
                      ],
                      onChanged: (v) => state = v!),
                  TextFormField(
                      initialValue: note,
                      decoration:
                          const InputDecoration(labelText: 'Note (optional)'),
                      onChanged: (v) => note = v),
                  const Text(
                      'Existing bookings stay in place. Reopening follows your listing hours and availability.'),
                ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Save')),
                ]));
    if (!mounted || applied != true) return;
    await _modify('override', {
      'itemId': item['id'],
      'date': rentalDateKey(day),
      'state': state,
      'note': note
    });
  }

  Widget _slot(RentalSchedule data, RentalRow row, {BuildContext? sheet}) {
    final operator =
        data.operators.where((o) => o['id'] == row['operatorId']).firstOrNull;
    final item = data.items.firstWhere((i) => i['id'] == row['itemId']);
    final buffer = item['bufferMinutes'] as int? ?? 0;
    final until = rentalTime(row['busyUntil']) ?? rentalTime(row['endTime']);
    final offline = row['offline'] == true;
    final manage = row['canManage'] == true;
    void close() {
      if (sheet != null) Navigator.pop(sheet);
    }

    return Card(
        color: context.gx.card,
        child: Padding(
            padding: const EdgeInsets.all(12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${row['name']} × ${row['quantity']} · ${rentalStage(row)}',
                  style: Theme.of(context).textTheme.titleMedium),
              Text([
                offline ? 'Offline' : 'Gixbee',
                if (row['clientName'] != null) row['clientName'],
                if (operator != null) operator['name']
              ].join(' · ')),
              Text(rentalSlot(row)),
              if (until != null && until.year >= 9999)
                const Text('Overdue · awaiting return')
              else if (until != null && buffer > 0)
                Text(
                    'Ready after ${DateFormat('d MMM, h:mm a').format(until.add(Duration(minutes: buffer)))} · $buffer min buffer'),
              if ('${row['notes'] ?? ''}'.isNotEmpty) Text(row['notes']),
              Wrap(children: [
                if (data.isOwner)
                  TextButton(
                      onPressed: () {
                        close();
                        Navigator.pop(context, row['id']);
                      },
                      child: const Text('View request')),
                if (data.isOwner && manage && data.operators.length > 1)
                  TextButton(
                      onPressed: () {
                        close();
                        _assign(data, row);
                      },
                      child: const Text('Assign operator')),
                if (!data.isOwner && manage && offline)
                  TextButton(
                      onPressed: () async {
                        close();
                        await Navigator.push<void>(
                            context,
                            MaterialPageRoute(
                                builder: (_) => _OperatorBooking(
                                    businessId: widget.businessId,
                                    id: row['id'])));
                        if (mounted) await _reload();
                      },
                      child: const Text('Manage booking')),
              ]),
            ])));
  }

  void _openDay(RentalSchedule data, List<RentalRow> items, DateTime day) {
    showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => SafeArea(
            child: ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * .8),
                child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    children: [
                      Text(
                          'Day schedule · ${DateFormat('d MMM yyyy').format(day)}',
                          style: Theme.of(context).textTheme.titleLarge),
                      for (final item in items)
                        Builder(builder: (_) {
                          final value = data.day(item, day);
                          return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Divider(),
                                Text(item['name'],
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium),
                                Text(
                                    '${value.state.name.toUpperCase()} · ${value.free} of ${item['quantity']} free all day'),
                                if (value.override != null)
                                  Text(
                                      'Override · ${value.override!['state']} ${value.override!['note'] ?? ''}'),
                                if (value.slots.isEmpty)
                                  const Text('No bookings on this day.'),
                                for (final row in value.slots)
                                  _slot(data, row, sheet: ctx),
                                if (!day.isBefore(rentalDay(
                                    rentalClock(DateTime.now())))) ...[
                                  if (value.state == RentalAvailability.open ||
                                      value.state ==
                                          RentalAvailability.partial ||
                                      (item['quantity'] > 1 &&
                                          value.override == null &&
                                          value.state ==
                                              RentalAvailability.full))
                                    FilledButton.icon(
                                        onPressed: () {
                                          Navigator.pop(ctx);
                                          setState(() => _itemId = item['id']);
                                          _offline(data, day);
                                        },
                                        icon: const Icon(Icons.add),
                                        label:
                                            const Text('Add offline booking')),
                                  OutlinedButton(
                                      onPressed: () {
                                        Navigator.pop(ctx);
                                        _override(item, day, value.override);
                                      },
                                      child: const Text(
                                          'Day availability override')),
                                ],
                              ]);
                        }),
                    ]))));
  }

  Widget _grid(RentalSchedule data, List<RentalRow> items) {
    final offset = _month.weekday % 7;
    final days = DateTime.utc(_month.year, _month.month + 1, 0).day;
    final today = rentalDay(rentalClock(DateTime.now()));
    return Column(children: [
      Row(children: [
        for (final d in ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'])
          Expanded(child: Center(child: Text(d)))
      ]),
      const SizedBox(height: 8),
      GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          shrinkWrap: true,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
              mainAxisExtent: 46),
          itemCount: days + offset,
          itemBuilder: (context, index) {
            if (index < offset) return const SizedBox.shrink();
            final date =
                DateTime.utc(_month.year, _month.month, index - offset + 1);
            final states = items.map((item) => data.day(item, date)).toList();
            final kinds = states.map((s) => s.state).toSet();
            final state = kinds.length == 1
                ? kinds.first
                : kinds.any((s) =>
                        s == RentalAvailability.open ||
                        s == RentalAvailability.partial)
                    ? RentalAvailability.partial
                    : RentalAvailability.full;
            final count = states.fold(0, (n, s) => n + s.slots.length);
            return Semantics(
                label: '${rentalDateKey(date)} ${state.name}, $count bookings',
                button: true,
                child: Material(
                    color: _colors[state],
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                        side: date == today
                            ? BorderSide(
                                color: businessAccent(context), width: 2)
                            : BorderSide.none),
                    child: InkWell(
                        onTap: () => _openDay(data, items, date),
                        child: Center(
                            child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text('${date.day}',
                                          style: const TextStyle(
                                              color: Color(0xff19352b),
                                              fontWeight: FontWeight.bold)),
                                      if (count > 0)
                                        Text('• $count',
                                            style: const TextStyle(
                                                color: Color(0xff19352b),
                                                fontSize: 11)),
                                    ]))))));
          }),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 6, children: [
        for (final entry in _colors.entries)
          Row(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(radius: 6, backgroundColor: entry.value),
            const SizedBox(width: 4),
            Text(entry.key.name),
          ])
      ]),
      const SizedBox(height: 12),
      const Text(
          'Tap a date to see bookings or change availability. All times are in IST.'),
    ]);
  }

  Widget _settings(RentalRow item) {
    final key = GlobalKey<FormState>();
    var minutes = item['bufferMinutes'] as int;
    return Form(
        key: key,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(item['name'], style: Theme.of(context).textTheme.titleLarge),
          const Text(
              'Allow time after each return for transport, cleaning or servicing. This applies to all bookings for this item.'),
          const SizedBox(height: 14),
          TextFormField(
              initialValue: '$minutes',
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Buffer (minutes)'),
              validator: (v) {
                minutes = int.tryParse(v ?? '') ?? -1;
                return minutes < 0 || minutes > 10080
                    ? 'Enter 0 to 10080 minutes'
                    : null;
              }),
          FilledButton(
              onPressed: _saving
                  ? null
                  : () {
                      if (key.currentState!.validate()) {
                        _modify('buffer',
                            {'itemId': item['id'], 'bufferMinutes': minutes});
                      }
                    },
              child: const Text('Save buffer')),
        ]));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Calendar & Bookings'), actions: [
        IconButton(
            tooltip: 'Refresh',
            onPressed: _saving ? null : _reload,
            icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(
          child: FutureBuilder<RentalSchedule>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return Center(
                      child: Padding(
                          padding: const EdgeInsets.all(16),
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            Text(apiErrorMessage(snap.error!,
                                fallback: 'Could not load the calendar.')),
                            TextButton(
                                onPressed: _reload,
                                child: const Text('Try again')),
                          ])));
                }
                final data = snap.data!;
                if (data.items.isEmpty) {
                  return const Center(
                      child: Text('List an item first to manage bookings.'));
                }
                final id = data.items.any((item) => item['id'] == _itemId)
                    ? _itemId
                    : null;
                final items = data.items
                    .where((i) => id == null || i['id'] == id)
                    .toList();
                final bookings = data.bookings
                    .where((r) => id == null || r['itemId'] == id)
                    .toList();
                return Center(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: RefreshIndicator(
                            onRefresh: _reload,
                            child: ListView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: const EdgeInsets.all(14),
                                children: [
                                  RentalItemSelector(
                                      items: data.items,
                                      selected: id,
                                      onChanged: (id) =>
                                          setState(() => _itemId = id)),
                                  const SizedBox(height: 8),
                                  Wrap(spacing: 6, children: [
                                    for (final entry in [
                                      'Calendar',
                                      'Bookings',
                                      if (data.isOwner) 'Settings'
                                    ].asMap().entries)
                                      ChoiceChip(
                                          label: Text(entry.value),
                                          selected: entry.key == _tab,
                                          showCheckmark: false,
                                          onSelected: (_) =>
                                              setState(() => _tab = entry.key))
                                  ]),
                                  if (_saving) const LinearProgressIndicator(),
                                  if (_tab != 2) ...[
                                    Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          IconButton(
                                              tooltip: 'Previous month',
                                              onPressed: () => _reload(-1),
                                              icon: const Icon(
                                                  Icons.chevron_left)),
                                          Flexible(
                                              child: Tooltip(
                                            message: 'Jump to month',
                                            child: TextButton.icon(
                                              iconAlignment: IconAlignment.end,
                                              icon: const Icon(
                                                  Icons.arrow_drop_down),
                                              label: Text(
                                                  DateFormat('MMMM yyyy')
                                                      .format(_month)),
                                              onPressed:
                                                  _saving ? null : _jumpToMonth,
                                            ),
                                          )),
                                          IconButton(
                                              tooltip: 'Next month',
                                              onPressed: () => _reload(1),
                                              icon: const Icon(
                                                  Icons.chevron_right)),
                                        ]),
                                    if (_tab == 0) _grid(data, items),
                                    const SizedBox(height: 14),
                                    FilledButton.icon(
                                        onPressed: _saving
                                            ? null
                                            : () => _offline(data,
                                                rentalClock(DateTime.now())),
                                        icon: const Icon(Icons.add),
                                        label:
                                            const Text('Add offline booking')),
                                    if (_tab == 1) ...[
                                      if (bookings.isEmpty)
                                        const Text(
                                            'No active bookings this month.'),
                                      for (final booking in bookings)
                                        _slot(data, booking),
                                    ],
                                  ] else if (data.isOwner) ...[
                                    const SizedBox(height: 16),
                                    if (id == null)
                                      const Text(
                                          'Select an item above to edit its buffer time.')
                                    else
                                      _settings(items.first),
                                  ],
                                ]))));
              })));
}

class _OperatorBooking extends ConsumerStatefulWidget {
  const _OperatorBooking({required this.businessId, required this.id});
  final String businessId, id;
  @override
  ConsumerState<_OperatorBooking> createState() => _OperatorBookingState();
}

class _OperatorBookingState extends ConsumerState<_OperatorBooking> {
  late Future<List<RentalRow>> _data =
      ref.read(rentalsRepositoryProvider).offlineBookings(widget.businessId);
  Future<void> _reload() async {
    setState(() => _data =
        ref.read(rentalsRepositoryProvider).offlineBookings(widget.businessId));
    await _data;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Offline booking')),
      body: FutureBuilder<List<RentalRow>>(
          future: _data,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final row =
                snap.data?.where((r) => r['id'] == widget.id).firstOrNull;
            if (row == null) {
              return Center(
                  child: TextButton(
                      onPressed: _reload,
                      child: const Text('Booking unavailable · Retry')));
            }
            return ListView(padding: const EdgeInsets.all(16), children: [
              RentalRequestCard(
                  row: row, businessId: widget.businessId, onChanged: _reload),
            ]);
          }));
}
