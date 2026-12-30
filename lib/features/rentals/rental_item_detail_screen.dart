import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../repositories/rentals_repository.dart';
import '../../shared/media/profile_photo.dart';
import 'rental_images.dart';
import 'rental_packages.dart';
import '../../shared/widgets/dribbble_background.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_time_picker.dart';
import '../../shared/widgets/gx_text_field.dart';
import '../../theme.dart';
import 'my_rentals_screen.dart';
import 'rental_listing_options.dart';
import 'rental_specifications.dart';

/// Rental item detail: photo, rates, description, already-booked windows,
/// and a start/end picker → reserve (owner then confirms; both get pushes).
class RentalItemDetailScreen extends ConsumerStatefulWidget {
  final String itemId;

  const RentalItemDetailScreen({super.key, required this.itemId});

  @override
  ConsumerState<RentalItemDetailScreen> createState() =>
      _RentalItemDetailScreenState();
}

class _RentalItemDetailScreenState
    extends ConsumerState<RentalItemDetailScreen> {
  Map<String, dynamic>? _item;
  bool _loading = true;
  DateTime? _start;
  DateTime? _end;
  bool _submitting = false;
  int _quantity = 1;
  late RentalPackages _packages;
  String? _mode;
  bool _nightHalt = false;
  String _trip = 'local';

  void _syncVehicleEnd() {
    final hours = _packages.vehicleHours(_mode ?? '');
    if (hours != null) _end = _start?.add(Duration(hours: hours));
  }

  int? get _available {
    if (_start == null || _end == null || !_end!.isAfter(_start!)) return null;
    return availableRentalUnits(_item!, _start!, _end!);
  }

  bool _delivery = false;
  final _deliveryAddress = TextEditingController();
  int _photoPage = 0;

  @override
  void dispose() {
    _deliveryAddress.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final item = await ref
          .read(rentalsRepositoryProvider)
          .getItemDetail(widget.itemId);
      if (mounted) {
        setState(() {
          _item = item;
          _packages = RentalPackages.fromItem(item);
          _mode = _packages.rates.keys.firstOrNull;
          _loading = false;
          _photoPage = 0;
        });
      }
    } catch (e) {
      debugPrint('Item load failed: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<DateTime?> _pickDateTime(DateTime initial) async {
    final now = DateTime.now();
    final from = parseYmd(_item?['availableFrom']);
    final until = parseYmd(_item?['availableUntil']);
    final first = from != null && from.isAfter(now) ? from : now;
    final last = until ?? now.add(const Duration(days: 90));
    final weekdays = parseWeekdays(_item?['availableWeekdays']);
    final blocked = <DateTime>{};
    for (var d = DateTime(first.year, first.month, first.day);
        !d.isAfter(last);
        d = d.add(const Duration(days: 1))) {
      if (!weekdays.contains(d.weekday)) blocked.add(d);
    }
    final date = await showGxCalendar(
      context,
      title: 'Rental date',
      initialDate: initial.isBefore(first) ? first : initial,
      firstDate: first,
      lastDate: last.isBefore(first) ? first : last,
      blockedDays: blocked,
      accent: GixbeeTheme.accentTeal,
      accentGradient: const [GixbeeTheme.accentTeal, Color(0xFF0F766E)],
    );
    if (date == null || !mounted) return null;
    final time = await showGxTimePicker(
      context,
      title: 'Rental time',
      initialTime: TimeOfDay.fromDateTime(initial),
      accent: GixbeeTheme.accentTeal,
      accentGradient: const [GixbeeTheme.accentTeal, Color(0xFF0F766E)],
    );
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  double? get _estimatedPrice {
    if (_item == null || _start == null || _end == null) return null;
    final hours = _end!.difference(_start!).inMinutes / 60.0;
    if (hours <= 0) return null;
    final daily = num.tryParse('${_item!['dailyRate'] ?? ''}');
    final hourly = num.tryParse('${_item!['hourlyRate'] ?? 0}') ?? 0;
    final rent = _mode != null
        ? _packages.quote(_mode!, _end!.difference(_start!),
            nightHalt: _nightHalt)
        : daily != null && hours >= 24
            ? (hours / 24).ceil() * daily.toDouble()
            : hours * hourly.toDouble();
    final deposit = num.tryParse('${_item!['depositPerUnit'] ?? 0}') ?? 0;
    final delivery =
        _delivery ? num.tryParse('${_item!['deliveryFee'] ?? 0}') ?? 0 : 0;
    return (rent + deposit) * _quantity + delivery;
  }

  Future<void> _reserve() async {
    if (_submitting) return;
    if (_start == null || _end == null) {
      showGxSnack(context, 'Pick a start and end time',
          type: GxSnackType.error);
      return;
    }
    if (!_end!.isAfter(_start!)) {
      showGxSnack(context, 'End must be after start', type: GxSnackType.error);
      return;
    }
    final minimum = int.tryParse('${_item?['minHoursToRent'] ?? 1}') ?? 1;
    if (_end!.difference(_start!).inMinutes < minimum * 60) {
      showGxSnack(context, 'Minimum rental period is $minimum hours');
      return;
    }
    if ((_available ?? 0) < _quantity) {
      showGxSnack(context, 'Choose different times or reduce the quantity.');
      return;
    }
    if (_delivery && _deliveryAddress.text.trim().isEmpty) {
      showGxSnack(context, 'Enter your delivery address');
      return;
    }
    setState(() => _submitting = true);
    try {
      final booked = await ref.read(rentalsRepositoryProvider).reserve(
            itemId: widget.itemId,
            pricingMode: _mode,
            nightHalt: _nightHalt,
            tripType: _packages.isVehicle ? _trip : null,
            start: _start!,
            end: _end!,
            quantity: _quantity,
            fulfillment: _delivery ? 'DELIVERY' : 'PICKUP',
            deliveryAddress: _deliveryAddress.text.trim(),
          );
      if (!mounted) return;
      final status = '${booked['status'] ?? ''}';
      showGxSnack(
          context,
          status == 'TEMP_HOLD' || status == 'PAYMENT_PENDING'
              ? 'Item held for 10 minutes — pay the advance in My rentals'
              : 'Request sent — the store will confirm.',
          type: GxSnackType.success);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const MyRentalsScreen()),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      showGxSnack(context, 'Could not reserve: $e', type: GxSnackType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('EEE, d MMM · h:mm a');
    final photos = rentalImageUrls(_item);
    final booked = (_item?['bookedRanges'] as List? ?? []);
    final specs = rentalSpecifications(_item?['specifications']);
    final vendorName = _item?['vendorName'] as String?;
    final digits = (_item?['vendorPhone'] as String? ?? '')
        .replaceAll(RegExp(r'[^0-9]'), '');
    final vendorNumber = digits.length == 10 ? '91$digits' : digits;
    final related = (_item?['moreFromVendor'] as List? ?? const [])
        .whereType<Map>()
        .toList();

    return Scaffold(
      backgroundColor: context.gx.bg,
      body: DribbbleBackground(
        child: Material(
            type: MaterialType.transparency,
            child: SafeArea(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _item == null
                      ? Center(
                          child: Text('Item not found',
                              style: TextStyle(
                                  color:
                                      context.gx.ink.withValues(alpha: 0.54))))
                      : Column(
                          children: [
                            Expanded(
                              child: ListView(
                                padding: EdgeInsets.zero,
                                children: [
                                  // Image header + back
                                  Stack(
                                    children: [
                                      Container(
                                        height: 220,
                                        width: double.infinity,
                                        color: context.gx.card2,
                                        child: photos.isEmpty
                                            ? Icon(Icons.inventory_2_outlined,
                                                color: context.gx.ink
                                                    .withValues(alpha: 0.24),
                                                size: 48)
                                            : PageView.builder(
                                                itemCount: photos.length,
                                                onPageChanged: (i) => setState(
                                                    () => _photoPage = i),
                                                itemBuilder: (_, i) {
                                                  final url =
                                                      resolveProfileImageUrl(
                                                              photos[i]) ??
                                                          photos[i];
                                                  return Image.network(
                                                    url,
                                                    fit: BoxFit.cover,
                                                    cacheWidth: 800,
                                                    errorBuilder:
                                                        (_, __, ___) => Icon(
                                                            Icons
                                                                .inventory_2_outlined,
                                                            color: context
                                                                .gx.ink
                                                                .withValues(
                                                                    alpha:
                                                                        0.24),
                                                            size: 48),
                                                  );
                                                },
                                              ),
                                      ),
                                      if (photos.length > 1)
                                        Positioned(
                                          bottom: 10,
                                          left: 0,
                                          right: 0,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              for (var i = 0;
                                                  i < photos.length;
                                                  i++)
                                                Container(
                                                  width:
                                                      i == _photoPage ? 16 : 6,
                                                  height: 6,
                                                  margin: const EdgeInsets
                                                      .symmetric(horizontal: 2),
                                                  decoration: BoxDecoration(
                                                    color: Colors.white
                                                        .withValues(
                                                            alpha:
                                                                i == _photoPage
                                                                    ? 0.95
                                                                    : 0.45),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            3),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      Positioned(
                                        top: 8,
                                        left: 8,
                                        child: CircleAvatar(
                                          backgroundColor: Colors.black54,
                                          child: IconButton(
                                            icon: const Icon(Icons.arrow_back,
                                                color: Colors.white, size: 20),
                                            onPressed: () =>
                                                Navigator.pop(context),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        20, 16, 20, 0),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text('${_item!['name'] ?? ''}',
                                            style: TextStyle(
                                                fontSize: 21,
                                                fontWeight: FontWeight.w900,
                                                color: context.gx.ink)),
                                        if (vendorName != null &&
                                            vendorName.isNotEmpty)
                                          Text(vendorName,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall),
                                        const SizedBox(height: 6),
                                        if (_mode != null) ...[
                                          Text(
                                              '${_packages.terms['variant'] ?? ''}'),
                                          if (_packages.isVehicle)
                                            Text(
                                                '${_packages.terms['seats']} passenger seats · ${_packages.terms['ac'] == true ? 'AC' : 'Non-AC'}'),
                                          Text(_packages.summary,
                                              style: const TextStyle(
                                                  color: GixbeeTheme.accentTeal,
                                                  fontWeight: FontWeight.w800)),
                                        ] else
                                          Row(
                                            children: [
                                              Text(
                                                  '₹${num.tryParse('${_item!['hourlyRate']}')?.round()}/hr',
                                                  style: const TextStyle(
                                                      fontSize: 15,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color: GixbeeTheme
                                                          .accentTeal)),
                                              if (_item!['dailyRate'] !=
                                                  null) ...[
                                                const SizedBox(width: 10),
                                                Text(
                                                    '₹${num.tryParse('${_item!['dailyRate']}')?.round()}/day',
                                                    style: TextStyle(
                                                        fontSize: 13,
                                                        color: context.gx.ink
                                                            .withValues(
                                                                alpha: 0.6))),
                                              ],
                                              const Spacer(),
                                              Text(
                                                  'Min ${_item!['minHoursToRent'] ?? 1}h',
                                                  style: TextStyle(
                                                      fontSize: 12,
                                                      color: context.gx.ink
                                                          .withValues(
                                                              alpha: 0.45))),
                                            ],
                                          ),
                                        if ((_item!['description'] as String?)
                                                ?.isNotEmpty ??
                                            false) ...[
                                          const SizedBox(height: 12),
                                          Text('${_item!['description']}',
                                              style: TextStyle(
                                                  fontSize: 13.5,
                                                  height: 1.55,
                                                  color: context.gx.ink
                                                      .withValues(
                                                          alpha: 0.65))),
                                        ],
                                        if (specs.isNotEmpty) ...[
                                          const SizedBox(height: 16),
                                          Text('Specifications',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium),
                                          const SizedBox(height: 6),
                                          for (final spec in specs)
                                            Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      vertical: 4),
                                              child: Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Expanded(
                                                      child: Text(spec.label)),
                                                  Expanded(
                                                      child: Text(spec.value,
                                                          textAlign:
                                                              TextAlign.end)),
                                                ],
                                              ),
                                            ),
                                        ],
                                        const SizedBox(height: 14),
                                        Text('How billing works',
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium),
                                        if (_mode != null)
                                          Text(_packages.billing)
                                        else
                                          Text(
                                            _item!['dailyRate'] != null
                                                ? 'Rentals under 24 hours are prorated at the hourly rate. From 24 hours, the daily rate is charged per 24-hour block, rounded up.'
                                                : 'Rental time is prorated at the hourly rate.',
                                          ),
                                        if (vendorNumber.length >= 10 &&
                                            vendorNumber.length <= 15) ...[
                                          const SizedBox(height: 8),
                                          Wrap(
                                            spacing: 10,
                                            children: [
                                              OutlinedButton.icon(
                                                onPressed: () => _openContact(
                                                    Uri(
                                                        scheme: 'tel',
                                                        path:
                                                            '+$vendorNumber')),
                                                icon: const Icon(
                                                    Icons.call_outlined),
                                                label:
                                                    const Text('Call vendor'),
                                              ),
                                              OutlinedButton.icon(
                                                onPressed: () => _openContact(
                                                    Uri.https('wa.me',
                                                        '/$vendorNumber')),
                                                icon: const Icon(
                                                    Icons.chat_bubble_outline),
                                                label: const Text('WhatsApp'),
                                              ),
                                            ],
                                          ),
                                        ],
                                        const SizedBox(height: 10),
                                        Text(
                                          '${rentalCategoryLabel('${_item!['category']}')} · ${rentalConditionLabel('${_item!['condition']}')}',
                                          style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: context.gx.ink
                                                  .withValues(alpha: 0.55)),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          rentalAvailabilitySummary(
                                            availableFrom:
                                                '${_item!['availableFrom'] ?? ''}',
                                            availableUntil:
                                                '${_item!['availableUntil'] ?? ''}',
                                            weekdays: parseWeekdays(
                                                _item!['availableWeekdays']),
                                            slotStart: int.tryParse(
                                                '${_item!['slotStartMinute'] ?? ''}'),
                                            slotEnd: int.tryParse(
                                                '${_item!['slotEndMinute'] ?? ''}'),
                                          ),
                                          style: TextStyle(
                                              fontSize: 12.5,
                                              color: context.gx.ink
                                                  .withValues(alpha: 0.5)),
                                        ),
                                        if (booked.isNotEmpty) ...[
                                          const SizedBox(height: 16),
                                          Text('ALREADY BOOKED',
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  letterSpacing: 1.2,
                                                  color: context.gx.ink
                                                      .withValues(
                                                          alpha: 0.45))),
                                          const SizedBox(height: 8),
                                          for (final r in booked)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                  bottom: 4),
                                              child: Text(
                                                '${fmt.format(DateTime.parse('${r['start']}').toLocal())}  →  ${fmt.format(DateTime.parse('${r['end']}').toLocal())}',
                                                style: const TextStyle(
                                                    fontSize: 12,
                                                    color:
                                                        GixbeeTheme.accentGold),
                                              ),
                                            ),
                                        ],
                                        if (related.isNotEmpty) ...[
                                          const SizedBox(height: 20),
                                          Text('More from this vendor',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium),
                                          const SizedBox(height: 8),
                                          SizedBox(
                                            height: 88 +
                                                MediaQuery.textScalerOf(context)
                                                    .scale(70),
                                            child: ListView.separated(
                                              scrollDirection: Axis.horizontal,
                                              itemCount: related.length,
                                              separatorBuilder: (_, __) =>
                                                  const SizedBox(width: 10),
                                              itemBuilder: (context, index) =>
                                                  _vendorRental(related[index]),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 20),
                                        Row(children: [
                                          const Expanded(
                                              child: Text('Quantity')),
                                          IconButton(
                                              onPressed: _quantity <= 1
                                                  ? null
                                                  : () => setState(
                                                      () => _quantity--),
                                              icon: const Icon(Icons.remove)),
                                          Text('$_quantity'),
                                          IconButton(
                                              onPressed: _quantity >=
                                                      (int.tryParse(
                                                              '${_item!['quantity'] ?? 1}') ??
                                                          1)
                                                  ? null
                                                  : () => setState(
                                                      () => _quantity++),
                                              icon: const Icon(Icons.add)),
                                        ]),
                                        Text(
                                            'Pickup: ${_item!['pickupAddress'] ?? 'Coordinate with the owner'}'),
                                        if ('${_item!['pickupInstructions'] ?? ''}'
                                            .trim()
                                            .isNotEmpty)
                                          Text(
                                              '${_item!['pickupInstructions']}'),
                                        if (_item!['deliveryAvailable'] == true)
                                          SwitchListTile(
                                              contentPadding: EdgeInsets.zero,
                                              title: const Text(
                                                  'Request delivery'),
                                              subtitle: Text(
                                                  'Delivery charge ₹${_item!['deliveryFee'] ?? 0} per reservation'),
                                              value: _delivery,
                                              onChanged: (value) => setState(
                                                  () => _delivery = value)),
                                        if (_delivery)
                                          GxTextField(
                                              controller: _deliveryAddress,
                                              label: 'Delivery address',
                                              maxLines: 2,
                                              maxLength: 2000),
                                        const SizedBox(height: 12),
                                        Text(
                                            'Refundable deposit ₹${_item!['depositPerUnit'] ?? 0} per unit. Included in the total and returned after a good return.'),
                                        Builder(builder: (_) {
                                          final rupees = num.tryParse(
                                                  '${_item!['advanceAmount'] ?? 0}') ??
                                              0;
                                          final percent = num.tryParse(
                                                  '${_item!['advancePercent'] ?? 0}') ??
                                              0;
                                          if (rupees > 0) {
                                            return Text(
                                                'Booking advance ₹$rupees to hold the reservation.');
                                          }
                                          if (percent > 0) {
                                            return Text(
                                                'Booking advance $percent% of the total to hold the reservation.');
                                          }
                                          return const Text(
                                              'Booking advance 20% of the total to hold the reservation.');
                                        }),
                                        if ((num.tryParse(
                                                    '${_item!['lateFeePerHour'] ?? 0}') ??
                                                0) >
                                            0)
                                          Text(
                                              'Late fee ₹${_item!['lateFeePerHour']} per extra hour after the booked time.'),
                                        Text(
                                            'Cancellation: ${rentalCancelPolicyCopy('${_item!['cancellationPolicy']}').$2}'),
                                        const SizedBox(height: 20),
                                        Text('WHEN DO YOU NEED IT?',
                                            style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: 1.2,
                                                color: context.gx.ink
                                                    .withValues(alpha: 0.45))),
                                        const SizedBox(height: 10),
                                        if (_mode != null) ...[
                                          Wrap(spacing: 6, children: [
                                            for (final key
                                                in _packages.rates.keys)
                                              ChoiceChip(
                                                label: Text(
                                                    '${_packages.label(key)} · ${RentalPackages.money(_packages.rates[key]!)}'),
                                                selected: key == _mode,
                                                onSelected: (_) => setState(() {
                                                  _mode = key;
                                                  _syncVehicleEnd();
                                                }),
                                              ),
                                          ]),
                                          if (_packages.isVehicle) ...[
                                            Wrap(spacing: 6, children: [
                                              for (final trip in const {
                                                'local': 'Local',
                                                'outstation': 'Outstation'
                                              }.entries)
                                                ChoiceChip(
                                                    label: Text(trip.value),
                                                    selected: trip.key == _trip,
                                                    onSelected: (_) => setState(
                                                        () =>
                                                            _trip = trip.key)),
                                            ]),
                                            if (_packages
                                                    .amount('nightHaltRate') >
                                                0)
                                              CheckboxListTile(
                                                  contentPadding:
                                                      EdgeInsets.zero,
                                                  title: Text(
                                                      'Night halt · ${RentalPackages.money(_packages.amount('nightHaltRate'))} per vehicle'),
                                                  value: _nightHalt,
                                                  onChanged: (v) => setState(
                                                      () => _nightHalt =
                                                          v == true)),
                                          ],
                                          const SizedBox(height: 8),
                                        ],
                                        _timeRow(
                                            'From',
                                            _start == null
                                                ? 'Pick start'
                                                : fmt.format(_start!),
                                            () async {
                                          final picked = await _pickDateTime(
                                              _start ??
                                                  DateTime.now().add(
                                                      const Duration(
                                                          hours: 1)));
                                          if (picked != null) {
                                            setState(() {
                                              _start = picked;
                                              _syncVehicleEnd();
                                            });
                                          }
                                        }),
                                        const SizedBox(height: 8),
                                        if (_packages.isVehicle)
                                          Text(_end == null
                                              ? 'End time follows the selected package.'
                                              : 'Until · ${fmt.format(_end!)}')
                                        else
                                          _timeRow(
                                              'Until',
                                              _end == null
                                                  ? 'Pick end'
                                                  : fmt.format(_end!),
                                              () async {
                                            final picked = await _pickDateTime(
                                                _end ??
                                                    (_start ?? DateTime.now())
                                                        .add(const Duration(
                                                            hours: 4)));
                                            if (picked != null) {
                                              setState(() => _end = picked);
                                            }
                                          }),
                                        if (_available case final available?)
                                          Text(
                                              '$available units available for these times',
                                              style: TextStyle(
                                                  color: available < _quantity
                                                      ? Theme.of(context)
                                                          .colorScheme
                                                          .error
                                                      : GixbeeTheme
                                                          .accentTeal)),
                                        if (_estimatedPrice != null) ...[
                                          const SizedBox(height: 14),
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text('Estimated total',
                                                  style: TextStyle(
                                                      fontSize: 13,
                                                      color: context.gx.ink
                                                          .withValues(
                                                              alpha: 0.6))),
                                              Text(
                                                  '₹${_estimatedPrice!.toStringAsFixed(2)}',
                                                  style: const TextStyle(
                                                      fontSize: 18,
                                                      fontWeight:
                                                          FontWeight.w900,
                                                      color: GixbeeTheme
                                                          .accentTeal)),
                                            ],
                                          ),
                                        ],
                                        const SizedBox(height: 20),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                              child: GxButton(
                                label: _submitting
                                    ? 'Sending request…'
                                    : 'Request to rent',
                                icon: Icons.event_available_rounded,
                                onTap: _submitting ||
                                        (_available ?? _quantity) < _quantity
                                    ? null
                                    : _reserve,
                              ),
                            ),
                          ],
                        ),
            )),
      ),
    );
  }

  Future<void> _openContact(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) {
      showGxSnack(context, 'Could not open vendor contact',
          type: GxSnackType.error);
    }
  }

  Widget _vendorRental(Map item) {
    final id = item['id'] as String;
    final image = resolveProfileImageUrl(item['imageUrl'] as String?);
    final package = RentalPackages.fromItem(Map<String, dynamic>.from(item));
    const placeholder = Icon(Icons.inventory_2_outlined);
    return SizedBox(
      width: 154,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.push<void>(
            context,
            MaterialPageRoute(
                builder: (_) => RentalItemDetailScreen(itemId: id)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 72,
                width: double.infinity,
                child: image == null
                    ? const Center(child: placeholder)
                    : Image.network(image,
                        fit: BoxFit.cover,
                        cacheWidth: 400,
                        errorBuilder: (_, __, ___) =>
                            const Center(child: placeholder)),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${item['name']}',
                          maxLines: 2, overflow: TextOverflow.ellipsis),
                      Text(package.summary,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _timeRow(String label, String value, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: context.gx.card2,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: context.gx.border, width: 1.5),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 48,
              child: Text(label,
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: context.gx.ink.withValues(alpha: 0.5))),
            ),
            Expanded(
              child: Text(value,
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: context.gx.ink)),
            ),
            const Icon(Icons.calendar_month_rounded,
                size: 17, color: GixbeeTheme.accentTeal),
          ],
        ),
      ),
    );
  }
}
