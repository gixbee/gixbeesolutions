import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../repositories/cities_repository.dart';
import '../../repositories/events_repository.dart';
import '../../shared/media/profile_photo.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../../shared/widgets/gx_city_field.dart';
import '../../shared/widgets/gx_empty.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../theme.dart';
import 'decoration_catalog.dart';
import 'decoration_customer_model.dart';
import 'event_plan_detail_screen.dart';
import 'event_plans_screen.dart';

part 'decoration_customer_menu.dart';
part 'decoration_customer_interest.dart';

void _open(BuildContext context, Widget page) {
  Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));
}

void _message(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<DateTime?> _chooseDate(BuildContext context, DateTime date) =>
    showGxCalendar(
      context,
      title: 'Event date',
      initialDate: date,
      firstDate: decorToday(),
      lastDate: decorToday().add(const Duration(days: 730)),
    );

Widget _footer(Widget child) => SafeArea(
      top: false,
      minimum: const EdgeInsets.all(16),
      child: child,
    );

Widget _title(String label) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(label,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
    );

Widget _choices(Map<String, String> options, String? selected,
        ValueChanged<String> choose) =>
    Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final entry in options.entries)
          ChoiceChip(
              label: Text(entry.value),
              selected: entry.key == selected,
              onSelected: (_) => choose(entry.key)),
      ],
    );

Map<String, String> _labels(Iterable<String> labels) =>
    {for (final label in labels) label: label};

List<Widget> _subFilters(
    String category, String? selected, ValueChanged<String> choose) {
  final wedding = category == 'wedding';
  return [
    _title(wedding ? 'Wedding community *' : 'Occasion *'),
    _choices(
        wedding
            ? _labels(DecorationCatalog.communities)
            : DecorationCatalog.functions,
        selected,
        choose),
  ];
}

Widget _photo(BuildContext context, String? raw,
    {double height = 160, double? width, BoxFit fit = BoxFit.cover}) {
  final url = resolveProfileImageUrl(raw);
  final fallback = ColoredBox(
      color: context.gx.card2,
      child: Center(
        child: Icon(Icons.local_florist_outlined,
            size: 38, color: context.gxAccentInk),
      ));
  return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: height,
        width: width ?? double.infinity,
        child: url == null
            ? fallback
            : Image.network(url,
                fit: fit, errorBuilder: (_, __, ___) => fallback),
      ));
}

class DecorationCustomerSearchScreen extends ConsumerStatefulWidget {
  const DecorationCustomerSearchScreen(
      {super.key,
      required this.eventType,
      required this.date,
      required this.guests});
  final String eventType;
  final DateTime date;
  final int guests;

  @override
  ConsumerState<DecorationCustomerSearchScreen> createState() => _SearchState();
}

class _SearchState extends ConsumerState<DecorationCustomerSearchScreen> {
  final _location = TextEditingController();
  CityEntry? _city;
  late DateTime _day;
  String _category = 'wedding';
  String? _choice;
  bool _budget = false;
  RangeValues _range = const RangeValues(0, 150000);
  static const _cap = 500000.0;

  @override
  void initState() {
    super.initState();
    _city = ref.read(currentCityProvider);
    _location.text = _city?.displayName ?? '';
    _day = DateUtils.dateOnly(widget.date);
    if (_day.isBefore(decorToday())) _day = decorToday();
    final event = widget.eventType.toLowerCase();
    if (event == 'memorial') {
      _category = 'other';
      _choice = 'other';
    }
    for (final entry in DecorationCatalog.functions.entries) {
      if (event.contains(entry.key) || entry.value.toLowerCase() == event) {
        _category = 'other';
        _choice = entry.key;
        break;
      }
    }
  }

  @override
  void dispose() {
    _location.dispose();
    super.dispose();
  }

  void _search() {
    final city = _city ??
        matchExactCity(
            ref.read(citiesProvider).asData?.value ?? const [], _location.text);
    if (city == null) {
      return _message(context, 'Choose a city from the suggestions.');
    }
    if (_choice == null) {
      return _message(
          context,
          _category == 'wedding'
              ? 'Select a wedding community.'
              : 'Select an occasion.');
    }
    _open(
        context,
        _Results(DecorSearch(
          city: city,
          day: _day,
          guests: widget.guests,
          initialEventType: widget.eventType,
          category: _category,
          choice: _choice!,
          minPrice: _budget ? _range.start.round() : 0,
          maxPrice: _budget && _range.end < _cap ? _range.end.round() : null,
        )));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Find Decoration Services'), actions: [
          IconButton(
              tooltip: 'My Interests',
              icon: const Icon(Icons.inbox_outlined),
              onPressed: () => _open(context,
                  const EventPlansScreen(interestService: 'DECORATION'))),
        ]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: context.gx.card2),
              child: Row(children: [
                Icon(Icons.local_florist_outlined,
                    size: 38, color: context.gxAccentInk),
                const SizedBox(width: 14),
                const Expanded(
                    child: Text('Weddings, receptions & other functions',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold))),
              ])),
          const SizedBox(height: 20),
          GxCitySelectField(
              label: 'Location / Area *',
              cityId: _city?.id,
              controller: _location,
              onSelected: (city) => setState(() => _city = city)),
          ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Event Date'),
              subtitle: Text(decorDate(_day)),
              leading: const Icon(Icons.calendar_month_outlined),
              trailing: const Icon(Icons.expand_more),
              onTap: () async {
                final value = await _chooseDate(context, _day);
                if (mounted && value != null) setState(() => _day = value);
              }),
          _title('Function type *'),
          _choices(DecorationCatalog.categories, _category, (value) {
            if (value != _category) {
              setState(() {
                _category = value;
                _choice = null;
              });
            }
          }),
          ..._subFilters(
              _category, _choice, (choice) => setState(() => _choice = choice)),
          const Divider(height: 30),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _budget,
              title: const Text('Package budget'),
              subtitle: const Text('Optional · total ₹'),
              onChanged: (value) => setState(() => _budget = value)),
          if (_budget) ...[
            Text(
                '${decorPrice(_range.start.round())} – ${decorPrice(_range.end.round())}${_range.end == _cap ? '+' : ''}'),
            RangeSlider(
                values: _range,
                max: _cap,
                divisions: 500,
                onChanged: (value) => setState(() => _range = value)),
            const Text('Only decorators with matching packages will be shown.'),
          ],
        ]),
        bottomNavigationBar: _footer(FilledButton.icon(
            onPressed: _search,
            icon: const Icon(Icons.search),
            label: const Text('Search Decorators'))),
      );
}

class _Results extends ConsumerStatefulWidget {
  const _Results(this.query);
  final DecorSearch query;
  @override
  ConsumerState<_Results> createState() => _ResultsState();
}

class _ResultsState extends ConsumerState<_Results> {
  static const _pageSize = 20;
  Future<void>? _data;
  final _shortlist = <String>{};
  final _rows = <Decorator>[];
  bool _hasMore = false;
  int _offset = 0;

  Future<void> _load() async {
    // Look ahead one row so an exact page doesn't need an empty follow-up.
    final page = await widget.query.discover(ref.read(eventsRepositoryProvider),
        limit: _pageSize + 1, offset: _offset);
    if (!mounted) return;
    final seen = _rows.map((row) => row.id).toSet();
    final before = _rows.length;
    _rows.addAll(page.take(_pageSize).where((row) => seen.add(row.id)));
    _hasMore = page.length > _pageSize && _rows.length > before;
    _offset += _pageSize;
  }

  void _fetchPage() {
    setState(() {
      // Start the request when the builder can immediately listen for errors.
      _data = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.query;
    return Scaffold(
        appBar: AppBar(title: const Text('Decoration Services')),
        body: CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(q.city.displayName,
                          style: Theme.of(context).textTheme.titleMedium),
                      Text('${decorDate(q.day)} · ${q.function}'),
                    ],
                  ),
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Edit search')),
                ],
              ),
            ),
          ),
          FutureBuilder<void>(
              future: _data ??= _load(),
              builder: (context, snapshot) {
                final loading =
                    snapshot.connectionState != ConnectionState.done;
                if (_rows.isEmpty) {
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: loading
                        ? const Center(child: CircularProgressIndicator())
                        : snapshot.hasError
                            ? GxNetworkError(
                                error: snapshot.error!,
                                title: 'Could not load decorators',
                                onRetry: _fetchPage)
                            : const GxEmptyState(
                                icon: Icons.local_florist_outlined,
                                title: 'No matching decorators',
                                message: 'Try another date, city or budget.'),
                  );
                }
                return SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    sliver: SliverList.builder(
                        itemCount: _rows.length + (_hasMore ? 2 : 1),
                        itemBuilder: (context, index) {
                          if (index == 0) {
                            return _title(
                                '${_rows.length}${_hasMore ? '+' : ''} available');
                          }
                          if (index > _rows.length) {
                            return TextButton(
                                onPressed: loading ? null : _fetchPage,
                                child: Text(loading
                                    ? 'Loading…'
                                    : snapshot.hasError
                                        ? 'Retry loading more decorators'
                                        : 'Load more decorators'));
                          }
                          final vendor = _rows[index - 1];
                          return Card(
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => _open(
                                    context, _Profile(vendor, q, _shortlist)),
                                child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          _photo(context,
                                              vendor.photos.firstOrNull),
                                          _title(vendor.name),
                                          Text(vendor.location.isEmpty
                                              ? q.city.displayName
                                              : vendor.location),
                                          ListTile(
                                              contentPadding: EdgeInsets.zero,
                                              title: Text(vendor.pricing(q),
                                                  style: TextStyle(
                                                      color:
                                                          context.gxAccentInk,
                                                      fontWeight:
                                                          FontWeight.bold)),
                                              trailing: const Icon(
                                                  Icons.chevron_right),
                                              subtitle:
                                                  const Text('View profile')),
                                        ])),
                              ));
                        }));
              }),
        ]));
  }
}

class _Profile extends StatefulWidget {
  const _Profile(this.vendor, this.query, this.shortlist);
  final Decorator vendor;
  final DecorSearch query;
  final Set<String> shortlist;

  @override
  State<_Profile> createState() => _ProfileState();
}

class _ProfileState extends State<_Profile> {
  Widget _tab(Widget sliver) => Builder(
        builder: (context) => CustomScrollView(slivers: [
          SliverOverlapInjector(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context)),
          sliver,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final v = widget.vendor;
    final saved = widget.shortlist.contains(v.id);
    final photos = v.photos;
    final specialities = {
      for (final item in [...v.packages, ...v.services])
        if (item['category'] case final String category
            when category.isNotEmpty)
          category,
    };
    return DefaultTabController(
        length: 3,
        child: Scaffold(
          appBar: AppBar(title: Text(v.name), actions: [
            IconButton(
                tooltip: saved
                    ? 'Remove from shortlist'
                    : 'Shortlist for this search',
                onPressed: () => setState(() {
                      if (saved) {
                        widget.shortlist.remove(v.id);
                      } else {
                        widget.shortlist.add(v.id);
                      }
                    }),
                icon: Icon(saved ? Icons.favorite : Icons.favorite_border)),
          ]),
          body: NestedScrollView(
              headerSliverBuilder: (context, _) => [
                    SliverToBoxAdapter(
                        child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _photo(context, photos.firstOrNull,
                                      height: 190),
                                  _title(v.name),
                                  if (v.location.isNotEmpty) Text(v.location),
                                  Text(
                                      'Serves ${widget.query.city.name} · Available ${decorDate(widget.query.day)}',
                                      style: TextStyle(
                                          color: context.gxSuccessInk)),
                                ]))),
                    SliverOverlapAbsorber(
                        handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                            context),
                        sliver: const PinnedHeaderSliver(
                            child: Material(
                                child: TabBar(tabs: [
                          Tab(text: 'Overview'),
                          Tab(text: 'Photos'),
                          Tab(text: 'Reviews')
                        ])))),
                  ],
              body: TabBarView(children: [
                _tab(SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverList.list(children: [
                    if (v.catalogue['about'] case final String about
                        when about.isNotEmpty) ...[
                      _title('About Us'),
                      Text(about)
                    ],
                    if (specialities.isNotEmpty) ...[
                      _title('Our Specialities'),
                      Wrap(spacing: 6, children: [
                        for (final s in specialities) Chip(label: Text(s))
                      ]),
                    ],
                    Text(v.pricing(widget.query)),
                  ]),
                )),
                _tab(photos.isEmpty
                    ? const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: Text('No photos yet.')))
                    : SliverPadding(
                        padding: const EdgeInsets.all(16),
                        sliver: SliverList.separated(
                            itemCount: photos.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, i) => _photo(
                                context, photos[i],
                                height: 260, fit: BoxFit.contain)))),
                _tab(const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: Text('No reviews available.')))),
              ])),
          bottomNavigationBar: _footer(FilledButton(
            onPressed: () => _open(context, _Menu(v, widget.query)),
            child: const Text('Show Packages / Individual Services',
                textAlign: TextAlign.center),
          )),
        ));
  }
}
