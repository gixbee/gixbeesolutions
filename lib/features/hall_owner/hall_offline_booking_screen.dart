import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../business/service_subscription_screen.dart';
import 'hall_access.dart';
import 'hall_owner_availability.dart';

/// One owner/operator form for the calendar and the private bookings inbox.
class HallOfflineBookingScreen extends HallAccessScreen {
  const HallOfflineBookingScreen(
      {super.key,
      required super.business,
      this.hallId,
      this.operatorHallName,
      this.initialDate,
      this.initialSlotId,
      this.booking})
      : assert(operatorHallName == null || hallId != null);

  final String? hallId;
  final String? operatorHallName;
  final DateTime? initialDate;
  final String? initialSlotId;
  final HallRow? booking;

  @override
  String? get operatorHallId => operatorHallName == null ? null : hallId;

  @override
  Widget buildVerified(Business current) {
    final screen = _Booking(business: current, route: this);
    return operatorHallName == null
        ? ServiceCalendarGate(business: current, child: screen)
        : screen;
  }
}

class _Booking extends ConsumerStatefulWidget {
  const _Booking({required this.business, required this.route});
  final Business business;
  final HallOfflineBookingScreen route;

  @override
  ConsumerState<_Booking> createState() => _BookingState();
}

class _BookingState extends ConsumerState<_Booking> {
  final _form = GlobalKey<FormState>();
  final _fields = {
    for (final key in [
      'name',
      'phone',
      'event',
      'guests',
      'amount',
      'advance',
      'notes'
    ])
      key: TextEditingController()
  };
  String _value(String key) => _fields[key]!.text.trim();
  int? _number(String key) => int.tryParse(_value(key));
  String get _business => widget.business.id;
  String? _hallId;
  List<HallRow> _halls = [];
  HallRow? _booking;
  late DateTime _date;
  String? _slot;
  bool? _ac;
  bool _editing = false;
  bool _busy = false;
  bool _loading = true;
  bool _checking = false;
  Object? _error;
  String? _saveError;
  int _generation = 0;
  HallAvailability? _availability;
  Duration get _offset => _availability?.offset ?? hallIndiaOffset;
  DateTime get _today => hallCivilDay(DateTime.now(), _offset);
  String get _dateKey => DateFormat('yyyy-MM-dd').format(_date);
  bool get _showDetails => _booking != null && !_editing;
  bool get _canEdit =>
      _booking?['status'] == 'CONFIRMED' && !_date.isBefore(_today);
  bool get _allowAC =>
      (_availability?.package['facilities'] as List? ?? []).contains('AC') ||
      _booking?['ac'] == true;
  bool get _sameSlot =>
      _booking?['slotId'] == _slot && _booking?['date'] == _dateKey;
  String get _hallName =>
      _booking?['hallName'] ??
      widget.route.operatorHallName ??
      hallLabel(_halls.where((h) => h['id'] == _hallId).firstOrNull ?? {});

  @override
  void initState() {
    super.initState();
    _date = widget.route.initialDate ?? _today;
    _slot = widget.route.initialSlotId;
    _initialize();
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _initialize() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final repo = ref.read(hallRepositoryProvider);
    final route = widget.route;
    try {
      _hallId = route.hallId ?? route.booking?['hallId'];
      if (route.booking != null) {
        // Never expose stale customer details after a grant or booking changes.
        final rows = await repo.listOfflineBookings(_business, hallId: _hallId);
        if (!mounted) return;
        _booking = rows
            .where((row) =>
                row['id'] == route.booking!['id'] && row['hallId'] == _hallId)
            .firstOrNull;
        if (_booking == null) {
          throw StateError('This offline booking is no longer available.');
        }
        _restore();
      } else {
        if (route.operatorHallName == null) {
          final halls = await repo.listHalls(_business);
          if (!mounted) return;
          _halls = halls
              .where((h) =>
                  h['packageSaved'] == true &&
                  (_hallId == null || h['id'] == _hallId))
              .toList();
          _hallId = _halls.firstOrNull?['id'];
        }
        if (_hallId != null) await _check();
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _restore() {
    final row = _booking!;
    _date = DateTime.parse(row['date']);
    _slot = row['slotId'];
    _ac = row['ac'];
    _saveError = null;
    for (final entry in _fields.entries) {
      entry.value.text = row[entry.key]?.toString() ?? '';
    }
  }

  List<HallSlot> get _slots =>
      _availability
          ?.slots(_date, DateTime.now().toUtc(), editing: _booking?['id'])
          .toList() ??
      [];
  bool _offered(HallSlot s) =>
      s.state == HallSlotState.available ||
      (_booking?['slotId'] == s.id && _booking?['date'] == _dateKey);
  bool get _available =>
      _availability != null &&
      (_sameSlot || _slots.any((s) => s.id == _slot && _offered(s)));

  Future<void> _check() async {
    final request = ++_generation;
    setState(() {
      _checking = true;
      _availability = null;
      _saveError = null;
    });
    try {
      final result = await HallAvailability.load(
          ref.read(hallRepositoryProvider), _business, _hallId!, _date);
      if (!mounted || request != _generation) return;
      _availability = result;
      if (!_allowAC && _ac == true) _ac = null;
      // Never silently switch the selected time after a booking conflict.
      if (!_available) {
        _slot = _slot == null ? _slots.where(_offered).firstOrNull?.id : null;
      }
    } catch (error) {
      if (mounted && request == _generation) {
        _saveError = apiErrorMessage(error);
      }
    } finally {
      if (mounted && request == _generation) setState(() => _checking = false);
    }
  }

  Future<void> _pickDate() async {
    final today = _today;
    final last = DateTime(today.year + 3, today.month, today.day);
    final selected = await showDatePicker(
        context: context,
        firstDate: today,
        lastDate: _date.isAfter(last) ? _date : last,
        initialDate: _date.isBefore(today) ? today : _date);
    if (!mounted || selected == null || selected == _date) return;
    _date = selected;
    await _check();
  }

  Future<void> _submit({String? cancellation}) async {
    if (_busy || _hallId == null) return;
    if (cancellation == null &&
        (!_form.currentState!.validate() || !_available)) {
      return;
    }
    setState(() {
      _busy = true;
      _saveError = null;
    });
    final repo = ref.read(hallRepositoryProvider);
    final current = _booking;
    try {
      if (cancellation != null) {
        await repo.cancelOfflineBooking(_business, _hallId!, current!['id'],
            cancellation, current['updatedAt']);
      } else {
        final data = <String, dynamic>{
          'date': _dateKey,
          'slotId': _slot,
          'ac': _ac,
          for (final key in ['name', 'phone', 'event', 'notes'])
            key: _value(key),
          for (final key in ['guests', 'amount', 'advance']) key: _number(key),
          if (current != null) 'updatedAt': current['updatedAt'],
        };
        if (current == null) {
          await repo.createOfflineBooking(_business, _hallId!, data);
        } else {
          await repo.updateOfflineBooking(
              _business, _hallId!, current['id'], data);
        }
      }
      if (!mounted) return;
      showGxSnack(
          context,
          cancellation != null
              ? 'Offline booking cancelled'
              : current == null
                  ? 'Offline booking saved'
                  : 'Offline booking updated');
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      final message = apiErrorMessage(error);
      if (cancellation == null) await _check();
      if (!mounted) return;
      setState(() => _saveError = message);
      showGxSnack(context, message, type: GxSnackType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    var reason = '';
    final result = await showDialog<String>(
        context: context,
        builder: (context) => StatefulBuilder(
            builder: (context, refresh) => AlertDialog(
                    title: const Text('Cancel offline booking'),
                    content: SingleChildScrollView(
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 14,
                            children: [
                          const Text(
                              'This releases the time slot. Handle any refund directly with the customer.'),
                          TextField(
                              decoration: const InputDecoration(
                                  labelText: 'Cancellation reason'),
                              maxLength: 500,
                              maxLines: 3,
                              onChanged: (value) =>
                                  refresh(() => reason = value.trim())),
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Keep booking')),
                      FilledButton(
                          onPressed: reason.isEmpty
                              ? null
                              : () => Navigator.pop(context, reason),
                          child: const Text('Cancel booking')),
                    ])));
    if (mounted && result != null) await _submit(cancellation: result);
  }

  @override
  Widget build(BuildContext context) {
    final row = _booking;
    final ready = !_loading && _error == null && _hallId != null;
    return HallCalendarPage(
      title: _showDetails
          ? 'Booking details'
          : row == null
              ? 'Add offline booking'
              : 'Edit offline booking',
      footer: !ready
          ? null
          : _showDetails
              ? !_canEdit
                  ? null
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                          FilledButton(
                              onPressed: _busy
                                  ? null
                                  : () {
                                      _editing = true;
                                      _check();
                                    },
                              child: const Text('Edit offline booking')),
                          TextButton(
                              onPressed: _busy ? null : _cancel,
                              child: const Text('Cancel offline booking')),
                        ])
              : FilledButton(
                  onPressed: _busy || _checking || !_available
                      ? null
                      : () => _submit(),
                  child: Text(_busy
                      ? 'Saving…'
                      : row == null
                          ? 'Save offline booking'
                          : 'Save changes')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? GxNetworkError(
                  error: _error,
                  title: 'Offline booking unavailable',
                  onRetry: _initialize)
              : _hallId == null
                  ? const Center(
                      child: Padding(
                          padding: EdgeInsets.all(20),
                          child: Text(
                              'Save a hall package before creating offline bookings.')))
                  : AbsorbPointer(
                      absorbing: _busy,
                      child: _showDetails ? _details(row!) : _editor()),
    );
  }

  Widget _title(String name) => Text(name,
      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17));

  Widget _detail(String field, dynamic value) =>
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(field)),
        Expanded(
            child: Text(
                value == null || value == '' ? 'Not recorded' : '$value',
                textAlign: TextAlign.end,
                style: const TextStyle(fontWeight: FontWeight.w600))),
      ]);

  Widget _details(HallRow row) {
    String? time(String key) {
      final dt = DateTime.tryParse('${row[key]}');
      return dt == null ? null : hallClock(dt, _offset);
    }

    final amount = row['amount'] as num?;
    final advance = row['advance'] as num?;
    final cancelled = row['status'] == 'CANCELLED';
    return ListView(padding: const EdgeInsets.all(16), children: [
      HallPanel(tint: true, children: [
        Text(cancelled ? 'Cancelled' : 'Offline booking'),
        _title(_hallName),
        Text(
            '${DateFormat('EEE, d MMM yyyy').format(_date)} · ${row['slotLabel'] ?? _slot}'),
        if (time('startTime') != null)
          Text('${time('startTime')} – ${time('endTime')} IST'),
        if (cancelled) _detail('Cancellation reason', row['cancelReason']),
      ]),
      const SizedBox(height: 12),
      HallPanel(children: [
        _title('Customer details'),
        _detail('Customer', row['name']),
        _detail('Contact', row['phone']),
        _detail('Event type', row['event']),
        _detail('Guests', row['guests']),
        _detail(
            'Package',
            _ac == null
                ? 'Not specified'
                : _ac!
                    ? 'With AC'
                    : 'Without AC'),
        if (_value('notes').isNotEmpty) Text(_value('notes')),
      ]),
      const SizedBox(height: 12),
      HallPanel(children: [
        _title('Payment'),
        _detail('Hall rent', amount == null ? null : hallRupees(amount)),
        _detail(
            'Advance received', advance == null ? null : hallRupees(advance)),
        _detail(
            'Balance',
            amount == null || advance == null
                ? null
                : hallRupees(amount - advance)),
      ]),
    ]);
  }

  String? _validate(String key) {
    final v = _value(key);
    if (v.isEmpty) return null;
    if (key == 'phone') {
      final digits = v.replaceAll(RegExp(r'\D'), '').length;
      if (!RegExp(r'^\+?[\d ()-]+$').hasMatch(v) || digits < 7 || digits > 15) {
        return 'Enter a valid phone number';
      }
    }
    if (['guests', 'amount', 'advance'].contains(key)) {
      final number = _number(key);
      if (number == null || number < 0) {
        return 'Enter a whole number of 0 or more';
      }
      if (key == 'guests') {
        final limit = _availability?.package['capacity']?['seat'] as num?;
        if (number == 0 || (limit != null && number > limit)) {
          return 'Enter 1 to ${limit ?? 'the hall capacity'}';
        }
      } else if (number > 100000000) {
        return 'Enter an amount up to ₹10,00,00,000';
      }
      final rent = _number('amount');
      if (key == 'advance' && rent != null && number > rent) {
        return 'Advance exceeds the agreed rent';
      }
    }
    return null;
  }

  Widget _field(String key, String label, {String? hint}) {
    final numeric = ['guests', 'amount', 'advance'].contains(key);
    return TextFormField(
        controller: _fields[key],
        decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            counterText: '',
            errorMaxLines: 3),
        maxLines: key == 'notes' ? 3 : 1,
        keyboardType: numeric
            ? TextInputType.number
            : key == 'phone'
                ? TextInputType.phone
                : null,
        maxLength: key == 'notes'
            ? 600
            : key == 'phone'
                ? 18
                : numeric
                    ? 10
                    : 100,
        validator: (_) => _validate(key),
        onChanged: key == 'amount' || key == 'advance'
            ? (_) => setState(() {})
            : null);
  }

  Widget _pair(Widget left, Widget right) => LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 340 &&
              MediaQuery.textScalerOf(context).scale(14) <= 16
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [Expanded(child: left), Expanded(child: right)])
          : Column(spacing: 10, children: [left, right]));

  Widget _editor() {
    final slots = _slots;
    final amount = _number('amount');
    final advance = _number('advance') ?? 0;
    return Form(
        key: _form,
        child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  HallPanel(children: [
                    if (widget.route.hallId == null && _booking == null)
                      DropdownButtonFormField<String>(
                          initialValue: _hallId,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Hall'),
                          items: [
                            for (final h in _halls)
                              DropdownMenuItem(
                                  value: h['id'] as String,
                                  child: Text(hallLabel(h)))
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              _hallId = v;
                              _slot = null;
                              _check();
                            }
                          })
                    else
                      _title(_hallName),
                    OutlinedButton.icon(
                        icon: const Icon(Icons.event_outlined),
                        onPressed: _pickDate,
                        label: Text(
                            'Event date · ${DateFormat('d MMM yyyy').format(_date)}')),
                    if (_checking)
                      const LinearProgressIndicator()
                    else if (_availability == null)
                      TextButton(
                          onPressed: _check,
                          child: const Text('Retry availability'))
                    else ...[
                      DropdownButtonFormField<String>(
                          key: ValueKey((_hallId, _dateKey, _slot)),
                          initialValue: _slot,
                          isExpanded: true,
                          decoration:
                              const InputDecoration(labelText: 'Time slot'),
                          hint: const Text('Choose slot'),
                          itemHeight: null,
                          items: [
                            if (_sameSlot && !slots.any((s) => s.id == _slot))
                              DropdownMenuItem(
                                  value: _slot,
                                  child: Text(_booking!['slotLabel'] ?? _slot)),
                            for (final slot in slots)
                              DropdownMenuItem(
                                  value: slot.id,
                                  enabled: _offered(slot),
                                  child: Text(
                                      '${slot.label} · ${slot.times(_offset)}${_offered(slot) ? '' : ' · Unavailable'}')),
                          ],
                          onChanged: (v) => setState(() => _slot = v)),
                      Text(_available
                          ? 'Available · saving reserves the slot immediately.'
                          : 'Select an available slot or choose another date.'),
                    ],
                    if (_saveError != null)
                      Text(_saveError!,
                          style: const TextStyle(color: Colors.red)),
                  ]),
                  const SizedBox(height: 12),
                  HallPanel(children: [
                    _title('Customer details'),
                    const Text('Optional'),
                    _field('name', 'Customer name',
                        hint: 'Walk-in or phone customer'),
                    _field('phone', 'Mobile number'),
                    _pair(_field('event', 'Event type', hint: 'e.g. Wedding'),
                        _field('guests', 'Guests')),
                  ]),
                  const SizedBox(height: 12),
                  HallPanel(children: [
                    _title('Payment details'),
                    const Text('Optional'),
                    DropdownButtonFormField<String>(
                        key: ValueKey((_hallId, _ac)),
                        isExpanded: true,
                        initialValue: _ac == null
                            ? 'none'
                            : _ac!
                                ? 'ac'
                                : 'noac',
                        decoration: const InputDecoration(labelText: 'Package'),
                        items: [
                          const DropdownMenuItem(
                              value: 'none', child: Text('Not specified')),
                          const DropdownMenuItem(
                              value: 'noac', child: Text('Without AC')),
                          DropdownMenuItem(
                              value: 'ac',
                              enabled: _allowAC,
                              child: const Text('With AC')),
                        ],
                        onChanged: (v) => setState(
                            () => _ac = v == 'none' ? null : v == 'ac')),
                    _pair(_field('amount', 'Agreed hall rent (₹)'),
                        _field('advance', 'Advance received (₹)')),
                    Text(amount == null
                        ? 'You can record the agreed rent later.'
                        : advance > amount
                            ? 'Advance exceeds the agreed rent.'
                            : 'Remaining balance · ${hallRupees(amount - advance)}'),
                    _field('notes', 'Notes', hint: 'Any special arrangements'),
                  ]),
                ])));
  }
}
