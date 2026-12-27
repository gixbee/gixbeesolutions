import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/cities_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/media/profile_photo.dart';
import '../../shared/widgets/gx_city_field.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'event_plans_screen.dart';
import 'makeup_customer_model.dart';
import 'makeup_customer_selection.dart';
import 'makeup_customer_widgets.dart';
import 'makeup_package_catalog.dart';
import 'makeup_service_catalog.dart';

part 'makeup_customer_studios.dart';

const _title = 'Beauty Salons & Makeover Studios';
const _pink = Color(0xFFDB2777);

void _open(BuildContext context, Widget screen) =>
    Navigator.push<void>(context, MaterialPageRoute(builder: (_) => screen));

Widget _body(Widget child) => SafeArea(
    child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680), child: child)));

AppBar _header(BuildContext context, String title, {bool interests = false}) =>
    AppBar(
      centerTitle: true,
      backgroundColor: context.gx.card,
      foregroundColor: makeupHeading(context),
      scrolledUnderElevation: 0,
      title: Text(title,
          maxLines: 2,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      actions: [
        if (interests)
          IconButton(
              tooltip: 'My Interests',
              icon: const Icon(Icons.inbox_outlined),
              onPressed: () => _open(
                  context, const EventPlansScreen(interestService: 'MAKEUP'))),
      ],
    );

class MakeupCustomerSearchScreen extends ConsumerStatefulWidget {
  // A salon visit from Home doesn't have an event type or guest list.
  MakeupCustomerSearchScreen.standalone({Key? key})
      : this(
          key: key,
          eventType: 'Makeup',
          guests: 1,
          date: makeupToday().add(const Duration(days: 7)),
        );

  const MakeupCustomerSearchScreen(
      {super.key,
      required this.eventType,
      required this.date,
      required this.guests});
  final String eventType;
  final DateTime date;
  final int guests;

  @override
  ConsumerState<MakeupCustomerSearchScreen> createState() =>
      _MakeupSearchState();
}

class _MakeupSearchState extends ConsumerState<MakeupCustomerSearchScreen> {
  late CityEntry? _city;
  late DateTime _day;
  final _location = TextEditingController();
  bool _individual = false;
  String _category = '', _gender = '';
  final _events = <String>{};
  final _services = <String>{};
  RangeValues _packages = const RangeValues(0, 150000);
  RangeValues _individuals = const RangeValues(0, 50000);
  RangeValues get _budget => _individual ? _individuals : _packages;
  double get _cap => _individual ? 50000 : 500000;
  bool get _wedding => !_individual && _category == 'wedding_related';

  @override
  void initState() {
    super.initState();
    _city = ref.read(currentCityProvider);
    _location.text = _city?.displayName ?? '';
    _day = DateUtils.dateOnly(widget.date);
    if (_day.isBefore(makeupToday())) _day = makeupToday();
  }

  @override
  void dispose() {
    _location.dispose();
    super.dispose();
  }

  void _search() {
    FocusScope.of(context).unfocus();
    final city = _city ??
        matchExactCity(
            ref.read(citiesProvider).asData?.value ?? const [], _location.text);
    if (city == null) {
      return showGxSnack(context, 'Choose a city from the suggestions.');
    }
    if (_day.isBefore(makeupToday())) {
      return showGxSnack(context, 'Choose a current or future date.');
    }
    if (!_individual && _category.isEmpty) {
      return showGxSnack(
          context, 'Select Wedding & Related or Beauty & Grooming');
    }
    if (_gender.isEmpty) return showGxSnack(context, 'Select Women or Men');
    if (_individual && _services.isEmpty) {
      return showGxSnack(context, 'Select at least one service');
    }
    if (_wedding && _events.isEmpty) {
      return showGxSnack(context, 'Select at least one event');
    }
    _open(
        context,
        _Results(MakeupSearch(
          city: city,
          day: _day,
          guests: widget.guests,
          eventType: widget.eventType,
          gender: _gender,
          individual: _individual,
          category: _individual ? '' : _category,
          events: _events.toList(),
          serviceIds: _services.toList(),
          minPrice: _budget.start.round(),
          maxPrice: _budget.end == 0 || _budget.end == _cap
              ? null
              : _budget.end.round(),
        )));
  }

  Widget _label(String text) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 7),
      child: Text(text,
          style: TextStyle(
              fontWeight: FontWeight.w800, color: makeupHeading(context))));

  Widget _choices(String selected, Map<String, (String, String)> choices,
          ValueChanged<String> select) =>
      IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final entry in choices.entries) ...[
          if (entry.key != choices.keys.first) const SizedBox(width: 10),
          Expanded(
              child: MakeupChoice(
                  title: entry.value.$1,
                  subtitle: entry.value.$2,
                  selected: selected == entry.key,
                  onTap: () {
                    if (selected == entry.key) return;
                    setState(() {
                      select(entry.key);
                      _events.clear();
                      _services.clear();
                    });
                  })),
        ],
      ]));

  Widget _service(MakeupServiceDefinition service) {
    final selected = _services.contains(service.id);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
          selected: selected,
          button: true,
          child: Material(
            clipBehavior: Clip.antiAlias,
            color: selected
                ? Color.alphaBlend(
                    _pink.withValues(alpha: .07), context.gx.card)
                : context.gx.card,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                    color: selected
                        ? const Color(0xFFF9A8D4)
                        : context.gx.border)),
            child: InkWell(
                onTap: () => setState(() {
                      if (!_services.remove(service.id)) {
                        _services.add(service.id);
                      }
                    }),
                child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(children: [
                      Icon(
                          selected
                              ? Icons.check_circle
                              : Icons.add_circle_outline,
                          color: makeupAccent(context)),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Text('${service.emoji} ${service.name}',
                                style: TextStyle(
                                    color: makeupHeading(context),
                                    fontWeight: FontWeight.w800)),
                            Text(service.blurb,
                                style: TextStyle(
                                    fontSize: 12, color: context.gxMutedInk)),
                          ])),
                    ]))),
          )),
    );
  }

  Widget _budgetField() {
    final low = _budget.start.round();
    final high = _budget.end.round();
    final amount = high == 0
        ? 'Any budget'
        : high == _cap && low > 0
            ? 'From ${makeupPrice(low)}'
            : '${low == 0 ? 'Up to' : '${makeupPrice(low)} to'} ${makeupPrice(high)}${high == _cap ? '+' : ''}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _label(
          '${_individual ? 'Individual services' : 'Package'} budget (Optional · total ₹)'),
      RangeSlider(
        values: _budget,
        max: _cap,
        divisions: 100,
        activeColor: _pink,
        inactiveColor: context.gx.border,
        semanticFormatterCallback: (value) => makeupPrice(value.round()),
        onChanged: (value) => setState(() {
          if (_individual) {
            _individuals = value;
          } else {
            _packages = value;
          }
        }),
      ),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const Text('₹0'),
        Text('${makeupPrice(_cap.round())}+'),
      ]),
      Text(amount,
          textAlign: TextAlign.center,
          style: TextStyle(
              fontWeight: FontWeight.w900,
              color: makeupAccent(context),
              fontSize: 19)),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: context.gx.card,
        appBar: _header(context, 'Makeup', interests: true),
        body: _body(SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                      constraints: const BoxConstraints(minHeight: 132),
                      alignment: Alignment.bottomLeft,
                      decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Color(0xFF9D174D),
                                Color(0xFFBE185D),
                                Color(0xFFF472B6)
                              ])),
                      padding: const EdgeInsets.all(16),
                      child: const Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_title,
                                style: TextStyle(
                                    fontSize: 21,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white)),
                            Text('Packages and individual services',
                                style: TextStyle(
                                    color: Colors.white, fontSize: 13)),
                          ])),
                  const SizedBox(height: 18),
                  GxCitySelectField(
                      label: 'Location / Area',
                      cityId: _city?.id,
                      controller: _location,
                      onSelected: (city) => setState(() => _city = city)),
                  const SizedBox(height: 14),
                  InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () async {
                        final picked = await pickMakeupDay(context, _day);
                        if (mounted && picked != null) {
                          setState(() => _day = picked);
                        }
                      },
                      child: InputDecorator(
                          decoration: const InputDecoration(
                              labelText: 'Date',
                              prefixIcon: Icon(Icons.calendar_month_outlined),
                              suffixIcon: Icon(Icons.expand_more)),
                          child: Text(makeupDate(_day)))),
                  _label('Looking for *'),
                  _choices(
                      _individual ? 'services' : 'packages',
                      const {
                        'packages': ('Packages', 'Wedding or studio packages'),
                        'services': (
                          'Individual Services',
                          'Haircut, facial, and more'
                        ),
                      },
                      (key) => _individual = key == 'services'),
                  if (!_individual) ...[
                    _label('What do you need? *'),
                    _choices(
                        _category,
                        const {
                          'wedding_related': (
                            'Wedding & Related',
                            'Bride, groom, engagement, reception'
                          ),
                          'beauty_grooming': (
                            'Beauty & Grooming',
                            'Haircut, facial, waxing, grooming'
                          ),
                        },
                        (key) => _category = key),
                  ],
                  _label('For *'),
                  _choices(
                      _gender,
                      {
                        'female': (
                          'Women',
                          _individual
                              ? 'Studio services for women'
                              : 'Bridal and studio services'
                        ),
                        'male': (
                          'Men',
                          _individual
                              ? 'Studio services for men'
                              : 'Groom and grooming services'
                        ),
                      },
                      (key) => _gender = key),
                  if (_gender.isNotEmpty && _wedding) ...[
                    _label('Event *'),
                    const Text('Select one or more events.'),
                    Wrap(spacing: 8, children: [
                      for (final event
                          in MakeupPackageCatalog.events[_gender]!.entries)
                        FilterChip(
                            label: Text(event.value, softWrap: true),
                            labelStyle: TextStyle(
                                color: _events.contains(event.key)
                                    ? Colors.white
                                    : makeupHeading(context)),
                            selectedColor: _pink,
                            checkmarkColor: Colors.white,
                            selected: _events.contains(event.key),
                            onSelected: (on) => setState(() {
                                  if (on) {
                                    _events.add(event.key);
                                  } else {
                                    _events.remove(event.key);
                                  }
                                })),
                    ]),
                  ],
                  if (_individual && _gender.isNotEmpty) ...[
                    _label('Select services *'),
                    const Text(
                        'Select one or more. Each studio lists its own price.'),
                    Text(
                        _services.isEmpty
                            ? 'Tap a service to select it'
                            : '${_services.length} selected',
                        style: TextStyle(
                            color: makeupAccent(context),
                            fontWeight: FontWeight.bold)),
                    for (final service in makeupServiceDefinitions)
                      if (service.audience ==
                          (_gender == 'male' ? 'men' : 'women'))
                        _service(service),
                  ],
                  _budgetField(),
                  const SizedBox(height: 16),
                  MakeupAction(label: 'Search $_title', onPressed: _search),
                ]))),
      );
}
