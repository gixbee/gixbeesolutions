import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/cities_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../../shared/widgets/gx_network_error.dart';
import 'event_service_art.dart';
import 'hall_bookings_screen.dart';
import 'hall_customer_flow_screen.dart' show hallMoney;
import 'hall_customer_model.dart';
import 'hall_customer_results.dart';
import 'hall_customer_ui.dart';
import 'saved_halls_screen.dart';

const _events = [
  'Baptism',
  'Wedding',
  'Reception',
  'Birthday',
  'Engagement',
  'Anniversary',
  'Corporate event',
  'Conference',
  'Religious function',
];
const _noLimit = 505000;
const _districtLabel = 'All districts';

class HallCustomerSearchScreen extends ConsumerStatefulWidget {
  const HallCustomerSearchScreen({
    super.key,
    required this.eventType,
    required this.date,
    required this.guests,
  });
  final String eventType;
  final DateTime date;
  final int guests;

  @override
  ConsumerState<HallCustomerSearchScreen> createState() =>
      _HallCustomerSearchScreenState();
}

class _HallCustomerSearchScreenState
    extends ConsumerState<HallCustomerSearchScreen> {
  final _guests = TextEditingController();
  String? _cityId, _districtId;
  String _location = _districtLabel;
  String _ac = 'any', _venue = 'any';
  late String _event;
  late DateTime _day;
  int? _budget;
  String? _error;

  @override
  void initState() {
    super.initState();
    final city = ref.read(currentCityProvider);
    if (city != null) {
      _cityId = city.id;
      _location = city.displayName;
    }
    _guests.text = widget.guests.toString();
    final date = DateUtils.dateOnly(widget.date);
    final today = HallCustomerModel.today();
    _day = date.isBefore(today) ? today : date;
    _event = switch (widget.eventType.trim()) {
      '' => 'Baptism',
      'Corporate' => 'Corporate event',
      'Religious' => 'Religious function',
      final event => event,
    };
  }

  @override
  void dispose() {
    _guests.dispose();
    super.dispose();
  }

  Future<void> _pickLocation() async {
    final place = await showModalBottomSheet<_Location>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _HallLocationPicker(),
    );
    if (place != null && mounted) {
      setState(() {
        _location = place.name;
        _cityId = place.city;
        _districtId = place.district;
      });
    }
  }

  Future<void> _pickDate() async {
    final today = HallCustomerModel.today();
    final last = DateTime(today.year + 3, today.month, today.day);
    final date = await showGxCalendar(context,
        title: 'Event date',
        firstDate: today,
        lastDate: last,
        initialDate:
            _day.isBefore(today) ? today : (_day.isAfter(last) ? last : _day),
        accent: hallGreen,
        accentGradient: const [hallGreen, hallGreen]);
    if (date != null && mounted) {
      setState(() {
        _day = date;
        _error = null;
      });
    }
  }

  void _search() {
    FocusManager.instance.primaryFocus?.unfocus();
    final guests = int.tryParse(_guests.text.trim());
    if (guests == null ||
        guests < 1 ||
        guests > 10000 ||
        _day.isBefore(HallCustomerModel.today())) {
      setState(() => _error = _day.isBefore(HallCustomerModel.today())
          ? 'Choose today or a future event date.'
          : 'Enter a valid number of guests (1–10,000).');
      return;
    }
    setState(() => _error = null);
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            settings: const RouteSettings(name: '/halls/results'),
            builder: (_) => HallCustomerResults(
                  cityId: _cityId,
                  districtId: _districtId,
                  location: _location,
                  day: _day,
                  event: _event,
                  guests: guests,
                  ac: _ac,
                  venue: _venue,
                  maxPrice: _budget,
                  onDateChanged: (date) {
                    if (mounted) setState(() => _day = date);
                  },
                  onClearFilters: () {
                    if (mounted) {
                      setState(() {
                        _ac = 'any';
                        _venue = 'any';
                        _budget = null;
                      });
                    }
                  },
                )));
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 355 ||
        MediaQuery.textScalerOf(context).scale(14) > 17;
    final date = _LabelledField('Event date',
        child: _Picker(
            label: DateFormat('d MMM yyyy').format(_day),
            onTap: _pickDate,
            icon: Icons.calendar_month_outlined));
    final guests = _LabelledField('Expected guests',
        child: TextField(
          controller: _guests,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(5)
          ],
          decoration: const InputDecoration(hintText: 'Guests'),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ));
    return HallPage(
      title: 'Halls & venues',
      actions: [
        IconButton(
            tooltip: 'Saved halls',
            color: Colors.white,
            icon: const Icon(Icons.favorite_border),
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                    builder: (_) => SavedHallsScreen(
                        eventType: _event,
                        date: _day,
                        guests: (int.tryParse(_guests.text) ?? widget.guests)
                            .clamp(1, 10000),
                        acPreference: _ac)))),
        const HallBookingsButton(),
      ],
      body: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding:
              EdgeInsets.fromLTRB(narrow ? 11 : 15, 16, narrow ? 11 : 15, 22),
          children: [
            const _SearchBanner(),
            const SizedBox(height: 14),
            HallPanel(
              padding: EdgeInsets.all(narrow ? 12 : 16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    _LabelledField('Location',
                        child: _Picker(label: _location, onTap: _pickLocation)),
                    _LabelledField('Event type',
                        child: DropdownButtonFormField<String>(
                          initialValue: _event,
                          isExpanded: true,
                          icon: const Icon(Icons.keyboard_arrow_down_rounded,
                              color: hallGreen),
                          items: [
                            for (final event in {..._events, _event})
                              DropdownMenuItem(value: event, child: Text(event))
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _event = v);
                          },
                        )),
                    if (narrow) ...[date, guests] else
                      Row(
                          spacing: 10,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 6, child: date),
                            Expanded(flex: 5, child: guests)
                          ]),
                    const Divider(height: 1, color: hallBorder),
                    const Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Text('Preferences',
                              style: TextStyle(
                                  fontWeight: FontWeight.w800, fontSize: 17)),
                          HallBadge('Optional', muted: true),
                        ]),
                    _LabelledField('Venue type',
                        child: _Options(const {
                          'any': 'Any',
                          'indoor': 'Indoor',
                          'outdoor': 'Outdoor'
                        }, _venue, (v) => setState(() => _venue = v))),
                    _LabelledField('AC preference',
                        child: _Options(const {
                          'any': 'Any',
                          'ac': 'With AC',
                          'noac': 'Without AC'
                        }, _ac, (v) => setState(() => _ac = v))),
                    Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                const Text('Maximum hall rent',
                                    style: _fieldStyle),
                                Text(
                                    _budget == null
                                        ? 'Any budget'
                                        : 'Up to ${hallMoney(_budget!)}',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: hallGreen,
                                        fontSize: 13)),
                              ]),
                          Slider(
                              min: 5000,
                              max: _noLimit.toDouble(),
                              divisions: 100,
                              value: (_budget ?? _noLimit).toDouble(),
                              padding: const EdgeInsets.symmetric(
                                  vertical: 15, horizontal: 9),
                              semanticFormatterCallback: (v) =>
                                  v == _noLimit ? 'Any budget' : hallMoney(v),
                              onChanged: (v) => setState(() => _budget =
                                  v.round() == _noLimit ? null : v.round())),
                          Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('₹5,000',
                                    style: TextStyle(
                                        color: hallMuted, fontSize: 12)),
                                TextButton(
                                    onPressed: () =>
                                        setState(() => _budget = null),
                                    child: const Text('No limit')),
                              ]),
                          const Text(
                              'Hall rent including GST. Extra services are separate.',
                              style: TextStyle(color: hallMuted, fontSize: 12)),
                        ]),
                  ]),
            ),
            const SizedBox(height: 14),
            HallPanel(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.calendar_month_outlined,
                      color: hallGreen),
                  title: const Text('My hall bookings',
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  subtitle: const Text(
                      'Requests, payments and confirmed events',
                      style: TextStyle(color: hallMuted, fontSize: 12)),
                  trailing: const Text('View',
                      style: TextStyle(
                          color: hallGreen, fontWeight: FontWeight.bold)),
                  onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                          builder: (_) => const HallBookingsScreen())),
                )),
          ]),
      footer: Column(mainAxisSize: MainAxisSize.min, children: [
        if (_error != null)
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Semantics(
                  liveRegion: true,
                  child: Text(_error!,
                      style: const TextStyle(color: Color(0xFF9B3228))))),
        HallFooter(label: 'Search halls', onPressed: _search),
      ]),
    );
  }
}

class _SearchBanner extends StatelessWidget {
  const _SearchBanner();
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(19),
        child: ColoredBox(
            color: const Color(0xFFE2F1E6),
            child: Stack(children: [
              Positioned.fill(
                  child: Align(
                      alignment: Alignment.centerRight,
                      child: FractionallySizedBox(
                          widthFactor: .34,
                          heightFactor: 1,
                          child: ShaderMask(
                              blendMode: BlendMode.dstIn,
                              shaderCallback: _mask,
                              child: const EventServiceArt('search'))))),
              const FractionallySizedBox(
                  widthFactor: .66,
                  child: Padding(
                      padding: EdgeInsets.fromLTRB(17, 20, 8, 20),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 7,
                          children: [
                            Text('Find the perfect hall',
                                style: TextStyle(
                                    color: Color(0xFF075A32),
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800,
                                    height: 1.16,
                                    letterSpacing: -.55)),
                            Text('Find available halls for your event.',
                                style:
                                    TextStyle(fontSize: 13, color: hallMuted)),
                          ]))),
            ])),
      );

  static Shader _mask(Rect rect) => const LinearGradient(
      colors: [Colors.transparent, Colors.black],
      stops: [0, .26]).createShader(rect);
}

const _fieldStyle =
    TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: hallInk);

class _LabelledField extends StatelessWidget {
  const _LabelledField(this.label, {required this.child});
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [Text(label, style: _fieldStyle), child]);
}

class _Picker extends StatelessWidget {
  const _Picker(
      {required this.label,
      required this.onTap,
      this.icon = Icons.keyboard_arrow_down_rounded});
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: InputDecorator(
            decoration: const InputDecoration(),
            child: Row(spacing: 5, children: [
              Expanded(child: Text(label)),
              Icon(icon, color: hallGreen, size: 19)
            ])),
      ));
}

class _Options extends StatelessWidget {
  const _Options(this.choices, this.value, this.onChange);
  final Map<String, String> choices;
  final String value;
  final ValueChanged<String> onChange;
  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 6, runSpacing: 5, children: [
        for (final item in choices.entries)
          ChoiceChip(
            label: Text(item.value),
            selected: item.key == value,
            showCheckmark: false,
            selectedColor: hallGreen,
            backgroundColor: Colors.white,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            labelStyle: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: item.key == value ? Colors.white : hallInk),
            side: BorderSide(color: item.key == value ? hallGreen : hallBorder),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            onSelected: (_) => onChange(item.key),
          ),
      ]);
}

typedef _Location = ({String name, String? district, String? city});
final _districtsProvider = FutureProvider.autoDispose((ref) async {
  final data = await ref.watch(eventsRepositoryProvider).serviceGeography();
  return <_Location>[
    for (final d in (data['districts'] as List? ?? []).whereType<Map>())
      if (d['id'] != null && d['name'] != null)
        (
          name: [d['name'], d['stateName']].whereType<String>().join(', '),
          district: d['id'].toString(),
          city: null
        ),
  ]..sort((a, b) => a.name.compareTo(b.name));
});

class _HallLocationPicker extends ConsumerStatefulWidget {
  const _HallLocationPicker();
  @override
  ConsumerState<_HallLocationPicker> createState() =>
      _HallLocationPickerState();
}

class _HallLocationPickerState extends ConsumerState<_HallLocationPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final city = ref.watch(currentCityProvider);
    final districts = ref.watch(_districtsProvider);
    Widget row(_Location place) => ListTile(
        title: Text(place.name), onTap: () => Navigator.pop(context, place));
    return Padding(
        padding: EdgeInsets.fromLTRB(
            16, 16, 16, MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search), hintText: 'Search districts'),
              onChanged: (s) => setState(() => query = s.trim().toLowerCase())),
          Expanded(
              child: districts.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => GxNetworkError(
                error: e,
                title: 'Districts unavailable',
                onRetry: () => ref.invalidate(_districtsProvider)),
            data: (data) {
              final rows = <_Location>[
                if (city != null)
                  (
                    name: 'Current city · ${city.displayName}',
                    city: city.id,
                    district: null
                  ),
                (name: _districtLabel, city: null, district: null),
                ...data,
              ].where((d) => d.name.toLowerCase().contains(query)).toList();
              if (rows.isEmpty) {
                return const Center(child: Text('No matching districts.'));
              }
              return ListView.builder(
                  itemCount: rows.length, itemBuilder: (_, i) => row(rows[i]));
            },
          )),
        ])));
  }
}
