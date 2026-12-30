import 'package:flutter/material.dart';
import 'rental_packages.dart';
import 'rental_templates.dart';

/// Keeps choices when moving between the four listing steps.
class RentalPackageDraft {
  RentalPackageDraft(Map<String, dynamic>? existing) {
    final item = existing ?? {};
    final package = RentalPackages.fromItem(item);
    legacy = existing != null && package.rates.isEmpty;
    for (final entry in package.terms.entries) {
      if (entry.key != 'rates') values[entry.key] = '${entry.value}';
    }
    for (final entry in package.rates.entries) {
      rates[entry.key] = '${entry.value}';
    }
    buffer = '${item['bufferMinutes'] ?? 0}';
  }

  late bool legacy;
  late String buffer;
  final values = <String, String>{};
  final rates = <String, String>{};
  bool get vehicle => values['track'] == 'vehicle';
  bool get bulk => bulkRentalTemplates.contains(values['template']);
  String get mode => values['rentalMode'] ?? 'with_driver';
  String get minimum => values['minBillingMode'] ?? 'none';

  void pick(RentalTemplate t) {
    legacy = false;
    final car = vehicleGroups.containsKey(t.group);
    values
      ..clear()
      ..addAll({
        'track': car ? 'vehicle' : 'equipment',
        'categorySlug': car ? 'car_rentals' : t.group,
        if (car) 'vehicleType': t.group,
        if (t.seats != null) 'seats': '${t.seats}',
        'template': t.name,
        'variant': t.variant,
      });
    rates
      ..clear()
      ..[car
          ? '4h_40km'
          : bulk
              ? 'per_unit_per_day'
              : 'hourly'] = '';
  }

  String? validate(int step) {
    if (legacy) return null;
    if (step == 1) {
      if (values['template'] == null) return 'Choose a catalogue template.';
      if ((values['variant'] ?? '').trim().isEmpty) {
        return 'Enter the variant or specification.';
      }
      if (vehicle && (int.tryParse(values['seats'] ?? '') ?? 0) < 1) {
        return 'Enter the number of passenger seats.';
      }
    }
    if (step != 2) return null;
    final delay = int.tryParse(buffer);
    if (delay == null || delay < 0 || delay > 10080) {
      return 'Enter a buffer of 0 to 10,080 minutes.';
    }
    if (rates.isEmpty) return 'Turn on at least one rate.';
    bool invalid(String raw, {bool required = false}) {
      final amount = double.tryParse(raw);
      return !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(raw) ||
          amount == null ||
          amount > 99999999 ||
          (required && amount <= 0);
    }

    for (final rate in rates.entries) {
      if (invalid(rate.value, required: true)) {
        return 'Enter a positive ${RentalPackages.labels[rate.key]} rate or turn it off.';
      }
    }
    if (vehicle) {
      if (mode == 'self_drive' && values['blackPlateConfirmed'] != 'true') {
        return 'Confirm commercial black-plate registration for self-drive.';
      }
      for (final key in ['extraKmRate', 'driverBatta', 'nightHaltRate']) {
        if ((values[key] ?? '').isNotEmpty && invalid(values[key]!)) {
          return 'Check the extra charges. Use non-negative amounts with up to two decimals.';
        }
      }
    } else {
      final hours = int.tryParse(values['fullDayHours'] ?? '8') ?? 0;
      if (rates.containsKey('full_day') && (hours < 1 || hours > 24)) {
        return 'Enter 1–24 hours per full day.';
      }
      if (rates.containsKey('hourly')) {
        final min = int.tryParse(values['minHours'] ?? '1') ?? 0;
        if (minimum == 'min_hours' && (min < 1 || min > 8784)) {
          return 'Enter the minimum billable hours.';
        }
        if (minimum == 'min_half_day' && !rates.containsKey('half_day')) {
          return 'Enable the half-day rate to use this minimum.';
        }
      }
    }
    return null;
  }

  Map<String, dynamic> get terms {
    if (legacy) return {};
    return {
      for (final key in [
        'track',
        'template',
        'variant',
        'categorySlug',
        'vehicleType',
        'fuelPolicy',
        'operatorPolicy',
        'deliveryPolicy',
        'tollsNote',
        'hub',
        'licence'
      ])
        if ((values[key] ?? '').trim().isNotEmpty) key: values[key]!.trim(),
      'rates': {for (final r in rates.entries) r.key: double.parse(r.value)},
      if (bulk) 'perUnitOnly': true,
      if (vehicle) ...{
        'seats': int.parse(values['seats']!),
        'rentalMode': mode,
        'blackPlateConfirmed':
            mode == 'self_drive' && values['blackPlateConfirmed'] == 'true',
        'ac': values['ac'] == 'true',
        'extraKmRate': double.tryParse(values['extraKmRate'] ?? '') ?? 0,
        'driverBatta': mode == 'with_driver'
            ? double.tryParse(values['driverBatta'] ?? '') ?? 0
            : 0,
        'nightHaltRate': double.tryParse(values['nightHaltRate'] ?? '') ?? 0,
      } else ...{
        'minBillingMode': rates.containsKey('hourly') ? minimum : 'none',
        'minHours': int.tryParse(values['minHours'] ?? '') ?? 1,
        'fullDayHours': int.tryParse(values['fullDayHours'] ?? '') ?? 8,
      }
    };
  }
}

Future<RentalTemplate?> chooseRentalTemplate(BuildContext context,
    {String? track}) {
  var query = '';
  String? group;
  final groups = {
    if (track != 'vehicle') ...equipmentGroups,
    if (track != 'equipment') ...vehicleGroups
  };
  return showModalBottomSheet<RentalTemplate>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding:
          EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.viewInsetsOf(ctx).bottom),
      child: FractionallySizedBox(
          heightFactor: .9,
          child: StatefulBuilder(
            builder: (ctx, update) {
              final matches =
                  searchRentalTemplates(query, track: track, group: group)
                      .toList();
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      Expanded(
                          child: Text(
                              track == 'vehicle'
                                  ? 'Choose a vehicle'
                                  : 'Choose a rental template',
                              style: Theme.of(ctx).textTheme.titleMedium)),
                      const CloseButton(),
                    ]),
                    TextField(
                        decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Search by name or specification'),
                        onChanged: (q) => update(() => query = q)),
                    SizedBox(
                        height: 54,
                        child: ListView(
                            scrollDirection: Axis.horizontal,
                            children: [
                              for (final entry
                                  in {'': 'All', ...groups}.entries)
                                Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      label: Text(entry.value),
                                      selected: (group ?? '') == entry.key,
                                      onSelected: (_) => update(() => group =
                                          entry.key.isEmpty ? null : entry.key),
                                    )),
                            ])),
                    if (matches.isEmpty)
                      const Text(
                          'No matches. Try another category or search term.'),
                    Expanded(
                        child: ListView.builder(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            itemCount: matches.length,
                            itemBuilder: (_, i) {
                              final t = matches[i];
                              return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(t.name),
                                  subtitle:
                                      Text('${groups[t.group]} · ${t.variant}'),
                                  leading: Icon(
                                      t.seats == null
                                          ? Icons.handyman_outlined
                                          : Icons.directions_car_outlined,
                                      color: Colors.green.shade800),
                                  onTap: () => Navigator.pop(ctx, t));
                            })),
                  ]);
            },
          )),
    ),
  );
}

class RentalPackageFields extends StatelessWidget {
  const RentalPackageFields(
      {super.key,
      required this.draft,
      required this.step,
      required this.refresh});
  final RentalPackageDraft draft;
  final int step;
  final VoidCallback refresh;

  @override
  Widget build(BuildContext context) {
    final d = draft;
    final values = d.values;
    Widget field(String key, String label,
            {bool number = false,
            String fallback = '',
            ValueChanged<String>? onChanged}) =>
        Padding(
            key: ValueKey(key),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: TextFormField(
              initialValue: values[key] ?? fallback,
              maxLength: number ? 12 : 200,
              decoration: InputDecoration(
                  labelText: label,
                  border: const OutlineInputBorder(),
                  counterText: ''),
              keyboardType: number
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : TextInputType.text,
              onChanged: onChanged ?? (text) => values[key] = text.trim(),
            ));
    Widget flag(String key, String label) => CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: values[key] == 'true',
        onChanged: (on) {
          values[key] = '${on == true}';
          refresh();
        });
    Widget choice(String key, Map<String, String> labels) =>
        Wrap(spacing: 8, children: [
          for (final e in labels.entries)
            ChoiceChip(
                label: Text(e.value),
                selected: (values[key] ?? labels.keys.first) == e.key,
                onSelected: (_) {
                  values[key] = e.key;
                  refresh();
                }),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (step == 1) ...[
        field('variant', 'Variant / specification'),
        if (d.vehicle) ...[
          field('seats', 'Passenger seats (excluding driver)', number: true),
          flag('ac', 'Air conditioning'),
        ],
      ] else if (step == 2) ...[
        if (d.vehicle) ...[
          choice('rentalMode',
              {'with_driver': 'With driver', 'self_drive': 'Self-drive'}),
          if (d.mode == 'self_drive')
            flag('blackPlateConfirmed',
                'I confirm commercial black-plate (Rent-a-Cab) registration.'),
        ],
        const Text('Choose at least one rate. Prices are per unit.'),
        for (final e in RentalPackages.labels.entries)
          if (d.vehicle == RentalPackages.slabs.containsKey(e.key) &&
              (!d.bulk || e.key == 'per_unit_per_day')) ...[
            SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(e.value),
                value: d.rates.containsKey(e.key),
                onChanged: (on) {
                  if (on) {
                    d.rates[e.key] = '';
                  } else {
                    d.rates.remove(e.key);
                  }
                  refresh();
                }),
            if (d.rates.containsKey(e.key))
              field(e.key, '${e.value} ₹',
                  number: true,
                  fallback: d.rates[e.key]!,
                  onChanged: (v) => d.rates[e.key] = v.trim()),
          ],
        if (d.vehicle) ...[
          field('extraKmRate', 'Extra km ₹', number: true, fallback: '0'),
          if (d.mode == 'with_driver')
            field('driverBatta', 'Driver batta ₹', number: true, fallback: '0'),
          field('nightHaltRate', 'Night halt ₹', number: true, fallback: '0'),
        ] else ...[
          if (d.rates.containsKey('full_day'))
            field('fullDayHours', 'Hours per full day',
                number: true, fallback: '8'),
          if (d.rates.containsKey('hourly')) ...[
            const Text('Minimum billing'),
            choice('minBillingMode', {
              'none': 'None',
              'min_hours': 'Minimum hours',
              'min_half_day': 'Half day'
            }),
            if (d.minimum == 'min_hours')
              field('minHours', 'Minimum billable hours',
                  number: true, fallback: '1'),
          ],
        ],
        field('bufferMinutes', 'Buffer between bookings (minutes)',
            number: true,
            fallback: d.buffer,
            onChanged: (v) => d.buffer = v.trim()),
      ] else ...[
        field('fuelPolicy', 'Fuel / power policy'),
        if (d.vehicle) ...[
          field('hub', 'Pickup hub'),
          field('tollsNote', 'Tolls, parking and permits'),
          if (d.mode == 'self_drive')
            field('licence', 'Licence / ID requirements'),
        ] else ...[
          field('operatorPolicy', 'Operator policy'),
          field('deliveryPolicy', 'Delivery / transport notes'),
        ],
      ],
    ]);
  }
}

class RentalQuotePreview extends StatefulWidget {
  const RentalQuotePreview(
      {super.key,
      required this.package,
      required this.stock,
      required this.deposit,
      required this.minimum});
  final RentalPackages package;
  final int stock;
  final double deposit;
  final int minimum;
  @override
  State<RentalQuotePreview> createState() => _RentalQuotePreviewState();
}

class _RentalQuotePreviewState extends State<RentalQuotePreview> {
  late String mode = widget.package.rates.keys.first;
  late int hours = widget.minimum;
  int units = 1;
  bool night = false;
  @override
  Widget build(BuildContext context) {
    final p = widget.package;
    final duration = Duration(hours: p.vehicleHours(mode) ?? hours);
    final rent = p.quote(mode, duration, nightHalt: night) * units;
    final deposit = widget.deposit * units;
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Test a rental',
                      style: Theme.of(context).textTheme.titleMedium),
                  Wrap(spacing: 6, children: [
                    for (final key in p.rates.keys)
                      ChoiceChip(
                          label: Text(p.label(key)),
                          selected: mode == key,
                          onSelected: (_) => setState(() => mode = key)),
                  ]),
                  if (!p.isVehicle)
                    Row(children: [
                      const Expanded(child: Text('Hours')),
                      IconButton(
                          onPressed: hours > widget.minimum
                              ? () => setState(() => hours--)
                              : null,
                          icon: const Icon(Icons.remove)),
                      Text('$hours'),
                      IconButton(
                          onPressed: () => setState(() => hours++),
                          icon: const Icon(Icons.add)),
                    ]),
                  if (widget.stock > 1)
                    Row(children: [
                      const Expanded(child: Text('Units')),
                      IconButton(
                          onPressed:
                              units > 1 ? () => setState(() => units--) : null,
                          icon: const Icon(Icons.remove)),
                      Text('$units'),
                      IconButton(
                          onPressed: units < widget.stock
                              ? () => setState(() => units++)
                              : null,
                          icon: const Icon(Icons.add)),
                    ]),
                  if (p.isVehicle && p.amount('nightHaltRate') > 0)
                    CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Night halt'),
                        value: night,
                        onChanged: (v) => setState(() => night = v == true)),
                  Text(
                      'Rent ${RentalPackages.money(rent)} + deposit ${RentalPackages.money(deposit)}'),
                  Text('Pickup total ${RentalPackages.money(rent + deposit)}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ])));
  }
}
