import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/rentals_repository.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'rental_packages.dart';
import 'rental_schedule.dart';
import 'package:intl/intl.dart';

class RentalOfflineBooking extends ConsumerStatefulWidget {
  const RentalOfflineBooking(
      {super.key,
      required this.businessId,
      required this.schedule,
      required this.day,
      this.itemId});
  final String businessId;
  final RentalSchedule schedule;
  final DateTime day;
  final String? itemId;

  @override
  ConsumerState<RentalOfflineBooking> createState() =>
      _RentalOfflineBookingState();
}

class _RentalOfflineBookingState extends ConsumerState<RentalOfflineBooking> {
  final _form = GlobalKey<FormState>();
  late RentalRow _item;
  late RentalPackages _packages;
  late DateTime _start, _end;
  late String _operator;
  String _name = '', _phone = '', _notes = '';
  String? _mode;
  bool _night = false, _saving = false;
  int _qty = 1;
  @override
  void initState() {
    super.initState();
    final now = rentalClock(DateTime.now());
    final soon = DateTime.utc(now.year, now.month, now.day, now.hour + 1);
    final preferred = rentalDay(widget.day).add(const Duration(hours: 9));
    _start = preferred.isAfter(soon) ? preferred : soon;
    _operator = widget.schedule.operators.first['id'];
    _select(widget.schedule.items.firstWhere((i) => i['id'] == widget.itemId,
        orElse: () => widget.schedule.items.first));
  }

  void _select(RentalRow item) {
    _item = item;
    _packages = RentalPackages.fromItem(item);
    _night = false;
    _qty = 1;
    _duration(_packages.rates.keys.firstOrNull);
  }

  void _duration(String? mode) {
    _mode = mode;
    final hours = _packages.vehicleHours(mode ?? '') ??
        switch (mode) {
          'half_day' => 4,
          'full_day' => _packages.amount('fullDayHours').toInt(),
          'per_unit_per_day' => 24,
          _ => _item['minHoursToRent'] as int? ?? 1,
        };
    _end = _start.add(Duration(hours: hours));
  }

  Future<void> _pick(bool start) async {
    final initial = start ? _start : _end;
    final first = rentalDay(start ? rentalClock(DateTime.now()) : _start);
    final last = first.add(const Duration(days: 366));
    final date = await showDatePicker(
        context: context,
        firstDate: first,
        lastDate: last,
        initialDate: initial.isBefore(first)
            ? first
            : initial.isAfter(last)
                ? last
                : initial);
    if (date == null || !mounted) return;
    final time = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (time == null || !mounted) return;
    final next =
        DateTime.utc(date.year, date.month, date.day, time.hour, time.minute);
    setState(() {
      if (start) {
        final duration = _end.difference(_start);
        _start = next;
        _end = next.add(duration);
      } else {
        _end = next;
      }
    });
  }

  double _value(String key) => double.tryParse('${_item[key]}') ?? 0;

  double get _rent {
    final duration = _end.difference(_start);
    if (duration <= Duration.zero) return 0;
    if (_mode != null) {
      return _packages.quote(_mode!, duration, nightHalt: _night) * _qty;
    }
    final hours = duration.inMinutes / 60;
    final unit = hours >= 24 && _value('dailyRate') > 0
        ? _value('dailyRate') * (hours / 24).ceil()
        : _value('hourlyRate') * hours;
    return (unit * 100).round() / 100 * _qty;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (!_end.isAfter(_start) ||
        _start.isBefore(
            rentalClock(DateTime.now()).subtract(const Duration(minutes: 1)))) {
      showGxSnack(context, 'Choose a future start and a later return time.');
      return;
    }
    _form.currentState!.save();
    setState(() => _saving = true);
    try {
      await ref.read(rentalsRepositoryProvider).addOfflineBooking({
        'businessId': widget.businessId,
        'itemId': _item['id'],
        'operatorId': _operator,
        'quantity': _qty,
        'clientName': _name,
        'phone': _phone,
        'notes': _notes,
        'source': 'offline',
        'startTime': _start.subtract(rentalOffset).toIso8601String(),
        'endTime': _end.subtract(rentalOffset).toIso8601String(),
        if (_mode != null) 'pricingMode': _mode,
        'nightHalt': _night,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        showGxSnack(
            context, apiErrorMessage(e, fallback: 'Could not book this slot.'),
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final format = DateFormat('d MMM yyyy, h:mm a');
    final deposit = _value('depositPerUnit') * _qty;
    return Scaffold(
        appBar: AppBar(title: const Text('Add offline booking')),
        bottomNavigationBar: SafeArea(
            minimum: const EdgeInsets.all(16),
            child: FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Confirm offline booking'))),
        body: SafeArea(
            child: Form(
                key: _form,
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _item['id'],
                      decoration:
                          const InputDecoration(labelText: 'Item or vehicle'),
                      items: [
                        for (final item in widget.schedule.items)
                          DropdownMenuItem<String>(
                              value: item['id'],
                              child: Text(item['name'],
                                  overflow: TextOverflow.ellipsis))
                      ],
                      onChanged: (id) => setState(() => _select(widget
                          .schedule.items
                          .firstWhere((i) => i['id'] == id)))),
                  TextFormField(
                      decoration:
                          const InputDecoration(labelText: 'Customer name'),
                      maxLength: 120,
                      validator: (v) => (v ?? '').trim().isEmpty
                          ? 'Enter the customer’s name'
                          : null,
                      onSaved: (s) => _name = s!.trim()),
                  TextFormField(
                      decoration: const InputDecoration(
                          labelText: 'Phone (optional)',
                          helperText: 'Only the last four digits are saved.'),
                      keyboardType: TextInputType.phone,
                      onSaved: (s) => _phone = s!.trim()),
                  TextFormField(
                      key: ValueKey(_item['id']),
                      initialValue: '1',
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                          labelText: 'Quantity (stock ${_item['quantity']})'),
                      validator: (s) => _qty < 1 || _qty > _item['quantity']
                          ? 'Choose a quantity within stock'
                          : null,
                      onChanged: (s) =>
                          setState(() => _qty = int.tryParse(s) ?? 0)),
                  if (_mode != null)
                    DropdownButtonFormField<String>(
                        isExpanded: true,
                        key: ValueKey(('package', _item['id'])),
                        initialValue: _mode,
                        decoration:
                            const InputDecoration(labelText: 'Rate package'),
                        items: [
                          for (final mode in _packages.rates.keys)
                            DropdownMenuItem<String>(
                                value: mode,
                                child: Text(
                                    '${_packages.label(mode)} · ${RentalPackages.money(_packages.rates[mode]!)}'))
                        ],
                        onChanged: (mode) => setState(() => _duration(mode))),
                  if (_packages.isVehicle &&
                      _packages.amount('nightHaltRate') > 0)
                    SwitchListTile(
                        title: const Text('Night halt'),
                        value: _night,
                        onChanged: (v) => setState(() => _night = v)),
                  for (final start in [true, false])
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.event_outlined),
                        title: Text(start ? 'Start · IST' : 'Return · IST'),
                        subtitle: Text(format.format(start ? _start : _end)),
                        onTap: !start && _packages.isVehicle
                            ? null
                            : () => _pick(start)),
                  DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _operator,
                      decoration:
                          const InputDecoration(labelText: 'Assigned to'),
                      items: [
                        for (final op in widget.schedule.operators)
                          DropdownMenuItem<String>(
                              value: op['id'], child: Text(op['name']))
                      ],
                      onChanged: (id) => setState(() => _operator = id!)),
                  TextFormField(
                      decoration: const InputDecoration(
                          labelText: 'Notes / landmark (optional)'),
                      maxLength: 1000,
                      onSaved: (s) => _notes = s!.trim()),
                  Card(
                      color: context.gx.card2,
                      child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_packages.summary),
                                Text(_packages.billing),
                                Text(
                                    'Rent ${RentalPackages.money(_rent)} · Deposit ${RentalPackages.money(deposit)}'),
                                Text(
                                    'Estimated total ${RentalPackages.money(_rent + deposit)}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium),
                                const Text(
                                    'Payment is handled offline. Availability is checked when you confirm.'),
                              ]))),
                ]))));
  }
}
