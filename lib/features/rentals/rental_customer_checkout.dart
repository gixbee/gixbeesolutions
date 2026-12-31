import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/auth_repository.dart';
import '../../repositories/rentals_repository.dart';
import '../../services/location_service.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_time_picker.dart';
import '../../theme.dart';
import '../profile/addresses/address_picker_bottom_sheet.dart';
import 'rental_customer_quote.dart';
import 'rental_flow_bar.dart';
import 'rental_listing_options.dart';
import 'rental_packages.dart';
import 'rental_request_receipt.dart';
import 'rental_schedule.dart';

class RentalCustomerCheckout extends ConsumerStatefulWidget {
  const RentalCustomerCheckout({super.key, required this.item});
  final RentalRow item;

  @override
  ConsumerState<RentalCustomerCheckout> createState() =>
      _RentalCustomerCheckoutState();
}

class _RentalCustomerCheckoutState
    extends ConsumerState<RentalCustomerCheckout> {
  final _format = DateFormat('d MMM yyyy, h:mm a');
  late final _packages = RentalPackages.fromItem(widget.item);
  late String? _mode = _packages.rates.keys.firstOrNull;
  late double _hours = _packages.initialHours.toDouble();
  int _quantity = 1;
  bool _night = false, _licence = false, _delivery = false, _sending = false;
  String _trip = 'local';
  late DateTime _start;
  bool get _selfDrive => _packages.terms['rentalMode'] == 'self_drive';
  String get _provider => widget.item['vendorName'] ?? 'the provider';

  DateTime get _first {
    final today = rentalDay(rentalClock(DateTime.now()));
    final from = parseYmd(widget.item['availableFrom']);
    return from != null && rentalDay(from).isAfter(today)
        ? rentalDay(from)
        : today;
  }

  DateTime get _last {
    final until = parseYmd(widget.item['availableUntil']);
    return until == null
        ? _first.add(const Duration(days: 366))
        : rentalDay(until);
  }

  @override
  void initState() {
    super.initState();
    final tomorrow =
        rentalDay(rentalClock(DateTime.now())).add(const Duration(days: 1));
    var day = tomorrow.isBefore(_first) ? _first : tomorrow;
    if (day.isAfter(_last)) day = _last;
    final weekdays = parseWeekdays(widget.item['availableWeekdays']);
    while (!weekdays.contains(day.weekday) && day.isBefore(_last)) {
      day = day.add(const Duration(days: 1));
    }
    final open = widget.item['slotStartMinute'] as int? ?? 0;
    final close = widget.item['slotEndMinute'] as int? ?? 1440;
    final duration = _packages.vehicleHours(_mode ?? '') ?? _hours;
    final minutes = open <= 600 && 600 + duration * 60 <= close ? 600 : open;
    _start = day.add(Duration(minutes: minutes));
  }

  Future<void> _pickStart() async {
    final first = _first;
    final last = _last;
    if (last.isBefore(first)) return;
    final weekdays = parseWeekdays(widget.item['availableWeekdays']);
    final blocked = <DateTime>{};
    if (weekdays.length < 7) {
      for (var d = first;
          !d.isAfter(last);
          d = d.add(const Duration(days: 1))) {
        if (!weekdays.contains(d.weekday)) blocked.add(d);
      }
    }
    for (final slot in rentalRows(widget.item['bookedRanges'])) {
      if (slot['isOverride'] != true) continue;
      if (rentalTime(slot['start']) case final date?) {
        blocked.add(rentalDay(date));
      }
    }
    final date = await showGxCalendar(context,
        title: 'Rental date · IST',
        initialDate: _start.isBefore(first) ? first : _start,
        firstDate: first,
        lastDate: last,
        blockedDays: blocked);
    if (date == null || !mounted) return;
    final time = await showGxTimePicker(context,
        title: 'Rental time · IST',
        initialTime: TimeOfDay.fromDateTime(_start));
    if (time == null || !mounted) return;
    setState(() => _start =
        DateTime.utc(date.year, date.month, date.day, time.hour, time.minute));
  }

  Future<void> _submit(RentalCustomerQuote quote, String address) async {
    if (_sending ||
        (_selfDrive && !_licence) ||
        (_delivery && address.isEmpty)) {
      return;
    }
    if (quote.validate(DateTime.now()) != null) {
      setState(() {});
      return;
    }
    setState(() => _sending = true);
    try {
      final booking = await ref.read(rentalsRepositoryProvider).reserve(
            itemId: widget.item['id'],
            start: quote.startInstant,
            end: quote.endInstant,
            quantity: quote.quantity,
            pricingMode: _mode,
            fulfillment: _delivery ? 'DELIVERY' : 'PICKUP',
            deliveryAddress: _delivery ? address : '',
            tripType: _packages.isVehicle ? _trip : null,
            nightHalt: _night,
            licenceConfirmed: _licence,
          );
      if (!mounted) return;
      // Remove the completed form from history so back cannot resubmit it.
      Navigator.of(context).pushAndRemoveUntil<void>(
        MaterialPageRoute(
            builder: (_) => RentalRequestReceipt(
                  booking: booking,
                  item: widget.item,
                )),
        (route) => route.settings.name == '/rentals' || route.isFirst,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _sending = false);
      showGxSnack(
          context,
          apiErrorMessage(error,
              fallback: 'Could not send your rental request.'),
          type: GxSnackType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final user = ref.watch(currentUserProvider).value;
    final number = user?.phone ?? '';
    final name = user?.name?.trim() ?? '';
    final selected = _delivery ? ref.watch(currentAddressProvider).trim() : '';
    final address = selected == 'Select Location' ? '' : selected;
    final quote = RentalCustomerQuote(
      item: item,
      start: _start,
      mode: _mode,
      quantity: _quantity,
      hours: _packages.vehicleHours(_mode ?? '')?.toDouble() ?? _hours,
      nightHalt: _night,
      delivery: _delivery,
    );
    final error = quote.validate(DateTime.now());
    final enabled = error == null &&
        (!_delivery || address.isNotEmpty) &&
        (!_selfDrive || _licence);
    final title = Theme.of(context).textTheme.titleSmall;

    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        backgroundColor: context.gx.bg,
        appBar: AppBar(title: const Text('Send request')),
        body: SafeArea(
            child: AbsorbPointer(
          absorbing: _sending,
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  const RentalFlowBar(step: 4),
                  Text(item['name'],
                      style: Theme.of(context).textTheme.titleLarge),
                  Text(
                      'Pending until $_provider confirms. This request shows an estimate. No payment is taken here.'),
                  _Panel(tinted: true, children: [
                    Text(
                        'Booking as ${name.isEmpty ? 'your Gixbee account' : name}${number.length > 4 ? ' · •••• ${number.substring(number.length - 4)}' : ''}',
                        style: title?.copyWith(color: context.gxInfoInk)),
                    const Text(
                        'Your name and mobile number come from your Gixbee account.'),
                  ]),
                  _Panel(children: [
                    Text('When & estimate',
                        style: Theme.of(context).textTheme.titleMedium),
                    if (_packages.isVehicle)
                      Text(_selfDrive
                          ? 'Self-drive · No driver charges'
                          : 'With driver · Includes applicable driver batta'),
                    if (_mode != null) ...[
                      Text(_packages.isVehicle ? 'Package' : 'Pricing mode',
                          style: title),
                      Wrap(spacing: 6, children: [
                        for (final rate in _packages.rates.entries)
                          ChoiceChip(
                            label: Text(
                                '${_packages.label(rate.key)} · ${RentalPackages.money(rate.value)}'),
                            selected: _mode == rate.key,
                            onSelected: (_) => setState(() => _mode = rate.key),
                          ),
                      ]),
                    ],
                    if (_packages.isVehicle) ...[
                      Text('Trip type', style: title),
                      Wrap(spacing: 6, children: [
                        for (final trip in const {
                          'local': 'Local',
                          'outstation': 'Outstation'
                        }.entries)
                          ChoiceChip(
                              label: Text(trip.value),
                              selected: _trip == trip.key,
                              onSelected: (_) =>
                                  setState(() => _trip = trip.key)),
                      ]),
                      if (!_selfDrive && _packages.amount('nightHaltRate') > 0)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                              'Night halt · ${RentalPackages.money(_packages.amount('nightHaltRate'))} per vehicle'),
                          value: _night,
                          onChanged: (value) =>
                              setState(() => _night = value == true),
                        ),
                      if (_selfDrive) ...[
                        Text(
                            'Commercial black-plate vehicle · ${_packages.terms['licence'] ?? 'Valid Indian driving licence required'}',
                            style: TextStyle(color: context.gxWarningInk)),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text(
                              'I meet the provider’s self-drive licence requirements'),
                          value: _licence,
                          onChanged: (value) =>
                              setState(() => _licence = value == true),
                        ),
                      ],
                    ],
                    Text('${rentalOpeningHours(item)} IST',
                        style: TextStyle(color: context.gxMutedInk)),
                    ListTile(
                      key: const ValueKey('rental-start'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Start (IST)'),
                      subtitle: Text(_format.format(_start)),
                      trailing: const Icon(Icons.calendar_month_outlined),
                      onTap: _pickStart,
                    ),
                    if (!_packages.isVehicle)
                      TextFormField(
                        initialValue: _packages.initialHours.toString(),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                            labelText: 'Requested hours',
                            helperText: 'Use increments of 0.5 hours'),
                        inputFormatters: [LengthLimitingTextInputFormatter(7)],
                        onChanged: (value) => setState(() => _hours =
                            double.tryParse(value.replaceAll(',', '.')) ?? 0),
                      ),
                    TextFormField(
                      initialValue: '1',
                      keyboardType: TextInputType.number,
                      inputFormatters: [LengthLimitingTextInputFormatter(10)],
                      decoration: InputDecoration(
                          labelText: 'Quantity',
                          suffixText: 'of ${quote.stock}'),
                      onChanged: (value) =>
                          setState(() => _quantity = int.tryParse(value) ?? 0),
                    ),
                    if (item['deliveryAvailable'] == true)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Request delivery'),
                        subtitle: Text(
                            '${RentalPackages.money(num.tryParse('${item['deliveryFee']}') ?? 0)} per request'),
                        value: _delivery,
                        onChanged: (value) => setState(() => _delivery = value),
                      ),
                    if (_delivery)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Delivery address'),
                        subtitle: Text(address.isEmpty
                            ? 'Choose an address from your Gixbee account'
                            : address),
                        trailing: const Icon(Icons.edit_location_alt_outlined),
                        onTap: () => showModalBottomSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (_) => const AddressPickerBottomSheet()),
                      )
                    else if (item['pickupAddress'] != null)
                      Text('Pickup · ${item['pickupAddress']}'),
                    _Panel(tinted: true, children: [
                      if (quote.validHours) ...[
                        Text(
                            '${quote.available} of ${quote.stock} available for this slot',
                            style: title),
                        Text(
                            '${_format.format(_start)} – ${_format.format(quote.end)} IST'),
                        if (quote.buffer > 0)
                          Text(
                              'Turnaround of ${quote.buffer} min until ${_format.format(quote.end.add(Duration(minutes: quote.buffer)))} IST is free.'),
                        if (_quantity > 0 && _quantity <= quote.stock) ...[
                          Text(quote.billedAs),
                          Text('Rental · ${RentalPackages.money(quote.rent)}'),
                          if (quote.deposit > 0)
                            Text(
                                'Refundable deposit · ${RentalPackages.money(quote.deposit)}'),
                          if (_delivery)
                            Text(
                                'Delivery · ${RentalPackages.money(quote.deliveryFee)}'),
                          const Divider(height: 1),
                          Text('Estimated total', style: title),
                          Text(RentalPackages.money(quote.total),
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(
                                      fontWeight: FontWeight.w900,
                                      color: context.gxInfoInk)),
                        ],
                      ],
                      if (error != null)
                        Text(error,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                    ]),
                  ]),
                ]),
          ),
        )),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: GxButton(
              label: 'Request booking',
              loading: _sending,
              onTap: enabled ? () => _submit(quote, address) : null),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.children, this.tinted = false});
  final List<Widget> children;
  final bool tinted;

  @override
  Widget build(BuildContext context) => Material(
        color: tinted
            ? Color.alphaBlend(
                context.gxInfoInk.withValues(alpha: 0.06), context.gx.card)
            : context.gx.card,
        shape: RoundedRectangleBorder(
          side: BorderSide(
              color: tinted
                  ? context.gxInfoInk.withValues(alpha: 0.22)
                  : context.gx.border),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: children),
        ),
      );
}
