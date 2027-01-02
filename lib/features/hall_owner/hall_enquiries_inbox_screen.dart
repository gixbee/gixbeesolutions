import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/hall_enquiry_repository.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../events/event_plan_detail_screen.dart';
import 'hall_access.dart';
import 'hall_booking_filters.dart';
import 'hall_offline_booking_screen.dart';

typedef _Row = Map<String, dynamic>;

const _tabs = {
  'attention': 'To do',
  'awaiting': 'Awaiting payment',
  'confirmed': 'Confirmed',
  'history': 'History',
};
const _offlineTabs = {'confirmed': 'Upcoming', 'history': 'History'};

class HallEnquiriesInboxScreen extends HallAccessScreen {
  const HallEnquiriesInboxScreen({
    super.key,
    required super.business,
    this.hallId,
    this.operatorHallName,
    this.halls = const [],
    this.initialFilter,
    this.focusId,
  }) : assert(operatorHallName == null || hallId != null);

  final String? hallId, operatorHallName, initialFilter, focusId;
  final List<Map<String, dynamic>> halls;

  @override
  String? get operatorHallId => operatorHallName == null ? null : hallId;

  @override
  Widget buildVerified(Business current) => _Inbox(
        key: ValueKey((current.id, hallId, operatorHallName)),
        business: current,
        screen: this,
      );
}

class _Inbox extends ConsumerStatefulWidget {
  const _Inbox(
      {required super.key, required this.business, required this.screen});
  final Business business;
  final HallEnquiriesInboxScreen screen;
  @override
  ConsumerState<_Inbox> createState() => _InboxState();
}

class _InboxState extends ConsumerState<_Inbox> {
  String get _business => widget.business.id;
  String? get _hall => widget.screen.hallId;
  bool get _operator => widget.screen.operatorHallName != null;
  late String? _filter = widget.screen.initialFilter;
  late String? _focus = widget.screen.focusId;
  String? _selected;
  String _channel = 'all';
  bool _loading = true, _busy = false, _offline = true;
  Object? _error;
  int _loadId = 0;
  List<_Row> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<List<_Row>?> _offlineRows() async {
    try {
      return await ref
          .read(hallRepositoryProvider)
          .listOfflineBookings(_business, hallId: _hall);
    } on DioException catch (e) {
      // Calendar access can expire without affecting the online inbox.
      if (e.response?.statusCode == 403) return null;
      rethrow;
    }
  }

  Future<void> _load() async {
    final attempt = ++_loadId;
    final repo = ref.read(hallEnquiryRepositoryProvider);
    try {
      // Owners need unassigned requests for a named hall as well as assigned
      // ones. Operators only get the server's read-only, assigned-hall list.
      final responses = await Future.wait<List<_Row>?>([
        _operator
            ? repo.listForHall(_business, _hall!)
            : repo.listBusiness(_business),
        _offlineRows(),
      ]);
      final online = responses[0]!, offline = responses[1];
      if (!mounted || attempt != _loadId) return;
      final rows = combineHallBookings(
        online
            .where((row) => _operator
                ? row['businessId'] == _business &&
                    row['assignedHallId'] == _hall
                : (row['businessId'] == null ||
                        row['businessId'] == _business) &&
                    (_hall == null || hallBookingHallId(row) == _hall))
            .toList(),
        (offline ?? const <_Row>[])
            .where((row) =>
                (row['businessId'] == null || row['businessId'] == _business) &&
                (_hall == null || row['hallId'] == _hall))
            .toList(),
      );
      setState(() {
        _items = rows;
        _error = null;
        _offline = offline != null;
        if (!_offline) _channel = 'all';
        if (_selected != null && !_choices.containsKey(_selected)) {
          _selected = null;
        }
        _loading = false;
        _selectDefault();
      });
    } catch (error) {
      if (!mounted || attempt != _loadId) return;
      setState(() {
        _items = const [];
        _error = error;
        _loading = false;
      });
    }
  }

  Map<String, String> get _choices => {
        for (final item in widget.screen.halls)
          if (item['id'] != null && item['packageSaved'] != false)
            item['id']: '${item['name'] ?? 'Hall'}',
        for (final item in _items)
          if (hallBookingHallId(item) != null)
            hallBookingHallId(item)!:
                '${item['hallName'] ?? item['requestedHallName'] ?? 'Hall'}',
      };

  Iterable<_Row> get _scope => _items.where((row) {
        if (_focus != null) {
          return row['id'] == _focus ||
              row['eventPlanId'] == _focus ||
              row['activeQuoteId'] == _focus;
        }
        return (_selected == null || hallBookingHallId(row) == _selected) &&
            (_channel == 'all' ||
                (row['source'] == 'offline') == (_channel == 'offline'));
      });

  void _selectDefault() {
    final tabs = _channel == 'offline' ? _offlineTabs : _tabs;
    if (_focus != null || !tabs.containsKey(_filter)) {
      final available = _scope.map((e) => hallBookingFilter(e)).toSet();
      _filter = tabs.keys
          .firstWhere(available.contains, orElse: () => tabs.keys.first);
    }
  }

  Future<void> _openOffline([_Row? booking]) async {
    await Navigator.push<void>(
        context,
        MaterialPageRoute(
            builder: (_) => HallOfflineBookingScreen(
                  business: widget.business,
                  hallId: booking?['hallId'] ?? _hall ?? _selected,
                  operatorHallName: widget.screen.operatorHallName,
                  booking: booking,
                )));
    if (!mounted) return;
    if (booking == null) {
      _channel = 'offline';
      _focus = null;
      _filter = 'confirmed';
    }
    await _load();
  }

  Future<void> _openQuote(_Row row) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => HallAccessScreen.guard(
        widget.business,
        EventPlanDetailScreen(
            planId: row['eventPlanId'], business: widget.business),
      ),
    ));
    if (mounted) await _load();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await operation();
    } catch (error) {
      if (mounted) {
        showGxSnack(context,
            apiErrorMessage(error, fallback: 'Could not update this booking.'),
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decide(_Row row, bool accept) async {
    final answer = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
              title: Text(
                  accept ? 'Accept this request?' : 'Decline this request?'),
              content: Text(accept
                  ? 'Next, assign the hall and send a quote. The booking is confirmed when the customer accepts your quote.'
                  : 'The customer will be notified and this request will move to history.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Go back')),
                FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(accept ? 'Accept' : 'Decline')),
              ],
            ));
    if (!mounted || answer != true) return;
    final repo = ref.read(hallEnquiryRepositoryProvider);
    if (accept) {
      await repo.approve(_business, row['id']);
      if (!mounted) return;
      await _load();
      if (mounted && _error == null) {
        final approved = _items
            .where(
                (e) => e['id'] == row['id'] && e['status'] == 'OWNER_APPROVED')
            .firstOrNull;
        if (approved != null) await _assign(approved);
      }
    } else {
      await repo.decline(_business, row['id']);
      if (mounted) await _load();
    }
  }

  Future<void> _assign(_Row row) async {
    final start = DateTime.tryParse('${row['startTime']}');
    final end = DateTime.tryParse('${row['endTime']}');
    if (start == null || end == null || !end.isAfter(start)) {
      showGxSnack(context, 'Refresh to check the requested time.',
          type: GxSnackType.error);
      return;
    }
    final halls = await ref.read(hallRepositoryProvider).listHalls(_business);
    if (!mounted) return;
    final requiredHall = row['requestedHallId'];
    final ready = halls
        .where((h) =>
            h['packageSaved'] == true &&
            (requiredHall == null || requiredHall == h['id']))
        .toList();
    if (ready.isEmpty) {
      showGxSnack(context, 'Save a package on the requested hall first.',
          type: GxSnackType.error);
      return;
    }
    final selected = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        builder: (ctx) => ListView(shrinkWrap: true, children: [
              const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Text('Assign a hall',
                      style: TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 18))),
              for (final h in ready)
                ListTile(
                    title: Text(h['name'] ?? 'Hall'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pop(ctx, h['id'])),
            ]));
    if (!mounted || selected == null) return;
    await ref.read(hallEnquiryRepositoryProvider).assignHall(
          businessId: _business,
          enquiryId: row['id'],
          hallId: selected,
          proposedStart: start,
          proposedEnd: end,
        );
    if (mounted) await _openQuote(row);
  }

  @override
  Widget build(BuildContext context) => BusinessWorkspace(builder: _body);

  Widget _body(BuildContext context) {
    final choices = _choices;
    final source = _channel == 'offline' ? _offlineTabs : _tabs;
    final groups = <String, List<_Row>>{for (final key in source.keys) key: []};
    for (final row in _scope) {
      groups[hallBookingFilter(row)]?.add(row);
    }
    final matches = groups[_filter] ?? const [];
    final title = widget.screen.operatorHallName ??
        choices[_hall] ??
        widget.business.name;
    return Scaffold(
      appBar: AppBar(
        title: Text(_hall == null ? 'All bookings' : 'Bookings'),
        actions: [
          IconButton(
              tooltip: 'Refresh requests',
              onPressed: _busy || _loading ? null : _load,
              icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? GxNetworkError(
                  error: _error,
                  onRetry: _load,
                  title: 'Could not load hall bookings')
              : SafeArea(
                  top: false,
                  child: Center(
                      child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 26),
                          children: [
                            Text(title,
                                style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: context.gxMutedInk)),
                            const SizedBox(height: 12),
                            if (_focus != null)
                              Row(children: [
                                const Expanded(
                                    child: Text('Selected calendar booking')),
                                TextButton(
                                    onPressed: () => setState(() {
                                          _focus = null;
                                          _filter = null;
                                          _selectDefault();
                                        }),
                                    child: const Text('All hall bookings')),
                              ])
                            else ...[
                              if (_hall == null && choices.isNotEmpty) ...[
                                DropdownButtonFormField<String>(
                                  initialValue: _selected ?? '',
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                      labelText: 'Show bookings for',
                                      isDense: true),
                                  items: [
                                    DropdownMenuItem(
                                        value: '',
                                        child: Text(
                                            'All halls (${choices.length})')),
                                    for (final h in choices.entries)
                                      DropdownMenuItem(
                                          value: h.key,
                                          child: Text(h.value,
                                              overflow: TextOverflow.ellipsis)),
                                  ],
                                  onChanged: (value) => setState(() {
                                    _selected = value == '' ? null : value;
                                    _filter = null;
                                    _selectDefault();
                                  }),
                                ),
                                const SizedBox(height: 10),
                              ],
                              if (_offline) ...[
                                FilledButton.icon(
                                    onPressed:
                                        _busy ? null : () => _run(_openOffline),
                                    icon: const Icon(Icons.add),
                                    label: const Text('Offline booking')),
                                const SizedBox(height: 12),
                                _Channels(
                                    selected: _channel,
                                    onChanged: (key) => setState(() {
                                          _channel = key;
                                          _filter = null;
                                          _selectDefault();
                                        })),
                                const SizedBox(height: 10),
                              ],
                              LayoutBuilder(builder: (ctx, box) {
                                final columns =
                                    source.length == 2 || box.maxWidth < 570
                                        ? 2
                                        : 4;
                                return Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final tab in source.entries)
                                        SizedBox(
                                          width: (box.maxWidth -
                                                  8 * (columns - 1)) /
                                              columns,
                                          child: _StatusTab(
                                              label: tab.value,
                                              count: groups[tab.key]!.length,
                                              selected: _filter == tab.key,
                                              onTap: () => setState(
                                                  () => _filter = tab.key)),
                                        ),
                                    ]);
                              }),
                              if (_filter == 'attention' && !_operator)
                                Padding(
                                    padding: const EdgeInsets.only(top: 10),
                                    child: Text(
                                      'New requests, reported advances and changes that need your reply.',
                                      style: TextStyle(
                                          fontSize: 13,
                                          color: context.gxMutedInk),
                                    )),
                            ],
                            const SizedBox(height: 12),
                            if (_busy && ModalRoute.isCurrentOf(context) == true)
                              const LinearProgressIndicator(),
                            if (matches.isEmpty)
                              Card(
                                  child: Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Column(spacing: 10, children: [
                                        Icon(Icons.event_available_outlined,
                                            size: 36,
                                            color: businessAccent(context)),
                                        Text(
                                            _focus != null
                                                ? 'Booking unavailable'
                                                : switch (_filter) {
                                                    'attention' =>
                                                      'You’re all caught up',
                                                    'awaiting' =>
                                                      'No pending payments',
                                                    'confirmed' =>
                                                      'No upcoming bookings',
                                                    _ => 'No past requests',
                                                  },
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium,
                                            textAlign: TextAlign.center),
                                        Text(
                                            _filter == 'attention'
                                                ? 'New enquiries and payment reports will appear here.'
                                                : 'Pull down to refresh.',
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                                color: context.gxMutedInk)),
                                      ]))),
                            for (final row in matches)
                              _BookingCard(
                                row: row,
                                fallbackHall: choices[hallBookingHallId(row)] ??
                                    widget.screen.operatorHallName,
                                readOnly: _operator || row['readOnly'] == true,
                                busy: _busy,
                                onOpen: () => _run(() =>
                                    row['source'] == 'offline'
                                        ? _openOffline(row)
                                        : _openQuote(row)),
                                onDecide: (accept) =>
                                    _run(() => _decide(row, accept)),
                                onAssign: () => _run(() => _assign(row)),
                              ),
                          ],
                        )),
                  ))),
    );
  }
}

class _Channels extends StatelessWidget {
  const _Channels({required this.selected, required this.onChanged});
  final String selected;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.primaryContainer,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
          padding: const EdgeInsets.all(4),
          child: Row(children: [
            for (final item in const {
              'all': 'All',
              'online': 'Gixbee',
              'offline': 'Offline'
            }.entries)
              Expanded(
                  child: Semantics(
                      selected: selected == item.key,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              vertical: 8, horizontal: 4),
                          backgroundColor: selected == item.key
                              ? Theme.of(context).colorScheme.surface
                              : Colors.transparent,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => onChanged(item.key),
                        child: Text(item.value, textAlign: TextAlign.center),
                      ))),
          ])),
    );
  }
}

class _StatusTab extends StatelessWidget {
  const _StatusTab(
      {required this.label,
      required this.count,
      required this.selected,
      required this.onTap});
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? businessActionGreen : colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(
                color: selected ? businessActionGreen : colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 5),
                child: Text('$label ($count)',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: selected ? Colors.white : colors.onSurface)),
              )),
        ));
  }
}

DateTime? _local(Object? raw) => DateTime.tryParse('$raw')
    ?.toUtc()
    .add(const Duration(hours: 5, minutes: 30));
String _day(DateTime date) => DateFormat('EEE, d MMM yyyy').format(date);
String _time(DateTime date) => DateFormat('h:mm a').format(date);
String _money(num value) =>
    '₹${NumberFormat.decimalPattern('en_IN').format(value)}';

class _BookingCard extends StatelessWidget {
  const _BookingCard(
      {required this.row,
      required this.fallbackHall,
      required this.readOnly,
      required this.busy,
      required this.onOpen,
      required this.onDecide,
      required this.onAssign});
  final _Row row;
  final String? fallbackHall;
  final bool readOnly, busy;
  final VoidCallback onOpen, onAssign;
  final ValueChanged<bool> onDecide;

  bool get offline => row['source'] == 'offline';
  Map get request => row['serviceRequest'] as Map? ?? const {};
  String get status => row['status'] ?? '';
  String get group => hallBookingFilter(row);

  String get label {
    if (offline) return status == 'CANCELLED' ? 'Cancelled' : 'Offline booking';
    if (group == 'history') {
      return switch (row['quoteStatus'] ?? status) {
        'OWNER_DECLINED' || 'DECLINED' || 'QUOTE_DECLINED' => 'Declined',
        'CANCELLED' => 'Cancelled',
        'CONFIRMED' || 'CUSTOMER_ACCEPTED' => 'Past booking',
        'COMPLETED' => 'Completed',
        _ => 'Expired',
      };
    }
    if (hallPendingDate(row) != null) return 'New date requested';
    if (row['quoteStatus'] == 'CANCEL_REQUESTED') {
      return 'Cancellation requested';
    }
    if (row['advanceConfirmedAt'] == null && row['advanceReportedAt'] != null) {
      return 'Confirm advance';
    }
    if (group == 'awaiting' && status == 'CUSTOMER_ACCEPTED') {
      return 'Waiting for advance';
    }
    return switch (status) {
      'PENDING_OWNER' => 'Accept or decline',
      'OWNER_APPROVED' => 'Assign a hall',
      'ASSIGNED' => 'Hall assigned',
      'QUOTE_OFFERED' => 'Quote sent',
      'CUSTOMER_ACCEPTED' => 'Booking accepted',
      _ => 'Hall enquiry',
    };
  }

  num? _advance(num? rent) {
    if (offline) return row['advance'];
    if (row['advanceAmount'] != null) return row['advanceAmount'];
    final payment = request['payment'];
    if (payment is! Map || rent == null) return null;
    if (payment['advanceType'] == 'fixed') return payment['advanceFixed'];
    final percent = payment['advancePct'];
    return percent is num ? (rent * percent / 100).round() : null;
  }

  String? _note(num? rent, num? advance) {
    if (offline) {
      if (status == 'CANCELLED') return row['cancelReason'];
      if (rent != null && advance != null) {
        return 'Balance ${_money(rent - advance)}';
      }
      return null;
    }
    if (readOnly || group == 'history') return null;
    final day = DateTime.tryParse('${hallPendingDate(row)?['date']}');
    if (day != null) {
      return 'Requested for ${_day(day)}. The original date remains reserved.';
    }
    if (row['quoteStatus'] == 'CANCEL_REQUESTED') {
      return row['customerRequestedCancel'] == true
          ? 'Review the proposed cancellation and refund with the customer.'
          : 'Waiting for the customer to review your cancellation request.';
    }
    if (status == 'PENDING_OWNER') {
      return 'Accept to assign the hall and send a quote.';
    }
    if (row['advanceReportedAt'] != null && row['advanceConfirmedAt'] == null) {
      return 'The customer reported payment. Check that you received it before confirming.';
    }
    if (status == 'QUOTE_OFFERED' || group == 'awaiting') {
      final expires = _local(status == 'QUOTE_OFFERED'
          ? row['quoteExpiresAt']
          : row['advanceDueAt']);
      if (expires != null) {
        return '${status == 'QUOTE_OFFERED' ? 'Quote expires' : 'Advance due'} ${_day(expires)}, ${_time(expires)} IST';
      }
    }
    if (row['advanceConfirmedAt'] != null && rent != null && advance != null) {
      return 'Advance confirmed · Balance ${_money(rent - advance)}';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), accent = businessAccent(context);
    final muted = context.gxMutedInk;
    final tint = group == 'history'
        ? muted
        : group == 'confirmed'
            ? accent
            : context.gxWarningInk;
    final start = _local(row['proposedStartAt'] ?? row['startTime']);
    final end = _local(row['proposedEndAt'] ?? row['endTime']);
    final slot = row['slotLabel'] ?? request['slot'];
    final hall = row['hallName'] ?? row['requestedHallName'] ?? fallbackHall;
    final guests = offline ? row['guests'] : row['guestCount'];
    final ac = offline ? row['ac'] : request['withAc'];
    final name = offline ? row['name'] : row['customerName'];
    final phone = offline ? row['phone'] : row['customerPhone'];
    final num? rent =
        offline ? row['amount'] : row['quoteAmount'] ?? request['estimate'];
    final advance = _advance(rent);
    final note = _note(rent, advance);
    final summary = [
      if (name != null && '$name'.isNotEmpty) '$name',
      if (guests != null) '$guests guests',
      if (request['spaceType'] == 'outdoor')
        'Outdoor space'
      else if (ac is bool)
        ac ? 'With AC' : 'Without AC',
      if (ac == true && request['acHours'] != null)
        '${request['acHours']} hr AC',
    ];
    return Card(
        margin: const EdgeInsets.only(bottom: 14),
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 9,
              children: [
                Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 5,
                    children: [
                      Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                              color: tint.withValues(alpha: .10),
                              borderRadius: BorderRadius.circular(22)),
                          child: Text(label,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: tint))),
                      Tooltip(
                          message: '${row['id']}',
                          child: Text(
                              '#${'${row['id']}'.split('-').first.toUpperCase()}',
                              style: TextStyle(color: muted, fontSize: 12))),
                    ]),
                Text(row['eventType'] ?? row['event'] ?? 'Event booking',
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800)),
                if (hall != null)
                  Text(hall,
                      style: TextStyle(
                          color: accent, fontWeight: FontWeight.w700)),
                if (start != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12)),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          Text(_day(start),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          Text(
                              '${slot == null ? '' : '$slot · '}${_time(start)}${end == null ? '' : ' – ${_time(end)}'} IST',
                              style: const TextStyle(fontSize: 13)),
                        ]),
                  ),
                if (summary.isNotEmpty)
                  Text(summary.join(' · '), style: TextStyle(color: muted)),
                if (phone != null && '$phone'.isNotEmpty)
                  SelectableText('$phone',
                      style: TextStyle(
                          color: accent, fontWeight: FontWeight.w700)),
                if (rent != null || advance != null)
                  Row(children: [
                    for (final entry
                        in {'Hall rent': rent, 'Advance': advance}.entries)
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Text(entry.key,
                                style: TextStyle(color: muted, fontSize: 12)),
                            Text(
                                entry.value == null
                                    ? 'Not recorded'
                                    : _money(entry.value!),
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700)),
                          ])),
                  ]),
                if (note != null)
                  Text(note,
                      style: TextStyle(
                          color: tint,
                          fontWeight: FontWeight.w600,
                          fontSize: 13)),
                if (offline)
                  OutlinedButton(
                      onPressed: busy ? null : onOpen,
                      child: const Text('Booking details & activity'))
                else if (readOnly)
                  Text(
                      'View-only access · Approval and payment changes require the owner.',
                      style: TextStyle(fontSize: 13, color: muted))
                else ...[
                  if (status == 'PENDING_OWNER' && group != 'history')
                    Row(spacing: 10, children: [
                      Expanded(
                          child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                  foregroundColor: theme.colorScheme.error),
                              onPressed: busy ? null : () => onDecide(false),
                              child: const Text('Decline'))),
                      Expanded(
                          child: FilledButton(
                              onPressed: busy ? null : () => onDecide(true),
                              child: const Text('Accept request',
                                  textAlign: TextAlign.center))),
                    ]),
                  if (group != 'history' &&
                      const ['OWNER_APPROVED', 'ASSIGNED', 'QUOTE_OFFERED']
                          .contains(status))
                    OutlinedButton(
                        onPressed: busy ? null : onAssign,
                        child: Text(row['assignedHallId'] == null
                            ? 'Assign a hall'
                            : 'Reassign hall')),
                  if (row['eventPlanId'] != null &&
                      (row['assignedHallId'] != null ||
                          row['activeQuoteId'] != null))
                    FilledButton(
                        onPressed: busy ? null : onOpen,
                        child: Text(
                            hallPendingDate(row) != null
                                ? 'Review date change'
                                : row['quoteStatus'] == 'CANCEL_REQUESTED'
                                    ? 'Review cancellation'
                                    : row['advanceReportedAt'] != null &&
                                            row['advanceConfirmedAt'] == null
                                        ? 'Review advance'
                                        : 'Open quote / booking details',
                            textAlign: TextAlign.center)),
                ],
              ]),
        ));
  }
}
