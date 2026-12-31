import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../theme.dart';
import 'rental_flow_bar.dart';
import 'rental_item_card.dart';
import 'rental_market.dart';
import 'rental_packages.dart';

class RentalBrowseScreen extends ConsumerStatefulWidget {
  const RentalBrowseScreen(
      {super.key, required this.district, required this.track});
  final RentalDistrict district;
  final RentalTrack track;

  @override
  ConsumerState<RentalBrowseScreen> createState() => _RentalBrowseScreenState();
}

class _RentalBrowseScreenState extends ConsumerState<RentalBrowseScreen> {
  String _mode = 'all';
  RentalBudget _budget = rentalBudgets.values.first;
  String? _group;
  final _search = TextEditingController();
  bool get _vehicles => widget.track == RentalTrack.vehicle;
  bool get _browsing => _group != null;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toCategories() => setState(() {
        _group = null;
        _search.clear();
      });

  @override
  Widget build(BuildContext context) {
    final provider = districtRentalsProvider(widget.district.id);
    final catalog = ref.watch(provider);
    return PopScope(
      canPop: !_browsing,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _browsing) _toCategories();
      },
      child: Scaffold(
        backgroundColor: context.gx.bg,
        appBar: AppBar(
          leading: _browsing ? BackButton(onPressed: _toCategories) : null,
          title: Text(
              _browsing
                  ? (widget.track.groups[_group] ??
                      (_group == 'all' ? 'All categories' : 'Listings'))
                  : _vehicles
                      ? 'Vehicle type'
                      : 'Equipment category',
              maxLines: 2,
              style:
                  const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        ),
        body: SafeArea(
          child: catalog.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, __) => Center(
                child: TextButton.icon(
              icon: const Icon(Icons.refresh),
              label: const Text('Could not load rentals. Try again'),
              onPressed: () => ref.invalidate(provider),
            )),
            data: (items) => RefreshIndicator(
              onRefresh: () async => ref.refresh(provider.future),
              child: _content(
                  items.where((i) => i.track == widget.track).toList()),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(List<RentalListing> all) {
    final byMode = all.where((i) => _mode == 'all' || i.mode == _mode).toList();
    final byBudget = all.where((i) => inRentalBudget(i, _budget)).toList();
    final filtered = byMode.where((i) => inRentalBudget(i, _budget)).toList();
    final groups = {...widget.track.groups};
    final totals = <String, int>{};
    for (final item in all) {
      groups.putIfAbsent(item.group, () => item.category);
    }
    for (final item in filtered) {
      totals.update(item.group, (n) => n + 1, ifAbsent: () => 1);
    }
    final words = _search.text.trim().toLowerCase().split(RegExp(r'\s+'));
    final matches = filtered
        .where(
            (i) => (_group == 'all' || i.group == _group) && i.matches(words))
        .toList();
    final byGroup = <String, List<RentalListing>>{};
    for (final item in matches) {
      (byGroup[item.group] ??= []).add(item);
    }
    final entries = <Object>[
      for (final key in groups.keys)
        if (byGroup.containsKey(key)) ...[
          if (_group == 'all') groups[key]!,
          ...byGroup[key]!,
        ],
    ];
    return CustomScrollView(
      key: ValueKey(_browsing),
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverList.list(children: [
            RentalFlowBar(step: _browsing ? 2 : 1),
            const SizedBox(height: 18),
            Row(children: [
              Icon(Icons.place_outlined, size: 18, color: context.gxSuccessInk),
              const SizedBox(width: 4),
              Expanded(
                  child: Text('${widget.district.name} · ${widget.track.title}',
                      style: TextStyle(
                          color: context.gxMutedInk,
                          fontWeight: FontWeight.w600))),
            ]),
            const SizedBox(height: 12),
            if (_browsing)
              TextField(
                controller: _search,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: context.gx.card,
                  hintText: 'Search name or type…',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16)),
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () => setState(_search.clear),
                          icon: const Icon(Icons.close),
                        ),
                ),
                onChanged: (_) => setState(() {}),
              )
            else
              Text(_vehicles
                  ? 'Choose a rental type and vehicle. Seat counts include the driver.'
                  : 'Choose what you need, from power tools to event equipment.'),
            if (_vehicles) ...[
              const SizedBox(height: 12),
              _chips([
                for (final mode in rentalModes.entries)
                  _choice(
                      mode.value,
                      byBudget
                          .where((i) => mode.key == 'all' || i.mode == mode.key)
                          .length,
                      _mode == mode.key,
                      () => setState(() => _mode = mode.key),
                      reset: mode.key == 'all'),
              ]),
            ],
            const SizedBox(height: 12),
            _budgetPicker(byMode, filtered.length),
            const SizedBox(height: 12),
            if (!_browsing) ...[
              RentalChoiceCard(
                icon: Icons.grid_view_rounded,
                title: 'Browse all',
                description: 'Every active listing in ${widget.district.name}',
                count: filtered.length,
                onTap: () => setState(() => _group = 'all'),
              ),
              for (final group in groups.entries)
                RentalChoiceCard(
                  icon: rentalCategoryIcon(group.key),
                  title: group.value,
                  count: totals[group.key] ?? 0,
                  description: _examples[group.key],
                  onTap: () => setState(() => _group = group.key),
                ),
            ] else ...[
              _chips([
                _choice('All', filtered.length, _group == 'all',
                    () => setState(() => _group = 'all'),
                    reset: true),
                for (final group in groups.entries)
                  if (totals.containsKey(group.key) || _group == group.key)
                    _choice(
                        group.value,
                        totals[group.key] ?? 0,
                        _group == group.key,
                        () => setState(() => _group = group.key)),
              ]),
              const SizedBox(height: 12),
              Text('${matches.length} listing${matches.length == 1 ? '' : 's'}',
                  style: TextStyle(color: context.gxMutedInk)),
              if (matches.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Column(children: [
                    const Icon(Icons.search_off, size: 32),
                    const Text('No matching rentals',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                    TextButton(
                        onPressed: () => setState(() {
                              _mode = 'all';
                              _budget = rentalBudgets.values.first;
                              _group = 'all';
                              _search.clear();
                            }),
                        child: const Text('Clear filters and search')),
                  ]),
                ),
            ],
          ]),
        ),
        if (_browsing)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            sliver: SliverList.builder(
              itemCount: entries.length,
              itemBuilder: (context, index) {
                final entry = entries[index];
                return entry is RentalListing
                    ? RentalItemCard(entry)
                    : Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 8),
                        child: Text(entry as String,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold)));
              },
            ),
          ),
      ],
    );
  }

  Widget _chips(List<Widget> values) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(spacing: 8, children: values));

  Widget _choice(String text, int count, bool selected, VoidCallback tap,
          {bool reset = false}) =>
      ChoiceChip(
        showCheckmark: false,
        label: Text('$text ($count)'),
        selected: selected,
        selectedColor: context.gxSuccessSurface,
        labelStyle: TextStyle(
          color: selected ? context.gxSuccessInk : context.gx.ink,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
        onSelected: count == 0 && !reset ? null : (_) => tap(),
      );

  Widget _budgetPicker(List<RentalListing> items, int matches) {
    final prices = items.map((i) => i.price.$1).where((v) => v > 0);
    final low = prices.isEmpty ? 0 : prices.reduce(math.min);
    final high = prices.isEmpty ? 0 : prices.reduce(math.max);
    final step = switch (high - low) {
      <= 3000 => 100,
      <= 12000 => 250,
      > 60000 => 1000,
      _ => 500
    };
    final floor = (low ~/ step) * step;
    final ceiling = math.max(floor + step, (high / step).ceil() * step);
    final money = RentalPackages.money;
    final start = _budget.min.clamp(floor, ceiling);
    final end = (_budget.max ?? ceiling).clamp(floor, ceiling);
    final active = _budget == rentalBudgets.values.first
        ? 'Any budget'
        : _budget.max == null
            ? '${money(_budget.min)}+'
            : '${money(_budget.min)} – ${money(_budget.max!)}';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: context.gx.card,
          border: Border.all(color: context.gx.border),
          borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Budget range',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        if (prices.isNotEmpty) ...[
          Text('Market ${money(low)} – ${money(high)}',
              style: TextStyle(fontSize: 12, color: context.gxMutedInk)),
          RangeSlider(
            values: RangeValues(start.toDouble(), end.toDouble()),
            min: floor.toDouble(),
            max: ceiling.toDouble(),
            activeColor: context.gxSuccessInk,
            divisions: ((ceiling - floor) ~/ step).clamp(1, 500),
            labels: RangeLabels(money(start), money(end)),
            onChanged: (v) => setState(
                () => _budget = (min: v.start.round(), max: v.end.round())),
          ),
        ],
        Text('$active · $matches match${matches == 1 ? '' : 'es'}',
            style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: context.gxSuccessInk)),
        _chips([
          for (final b in rentalBudgets.entries)
            _choice(
                b.key,
                items.where((item) => inRentalBudget(item, b.value)).length,
                b.value == _budget,
                () => setState(() => _budget = b.value),
                reset: b.value == rentalBudgets.values.first),
        ]),
      ]),
    );
  }
}

const _examples = {
  'power_generators': 'Generators, power distribution and cabling',
  'pumps_washers': 'Water pumps, hoses and pressure washers',
  'sound_mike_lighting': 'PA systems, microphones and event lights',
  'event_furniture_pandal': 'Chairs, tables, stages and canopies',
  'construction_tools': 'Drills, breakers and power tools',
  'cooling_utilities': 'Fans, coolers and air conditioners',
  'hatchbacks': 'Compact city cars',
  'sedans': 'Comfortable cars for city or outstation trips',
  'muvs_mpvs': 'Family cars and multi-seat vehicles',
  'suvs': 'Compact and full-size utility vehicles',
  'ev_cars': 'Electric cars and multi-seat vehicles',
  'luxury_wedding': 'Premium cars for special occasions',
  'tempo_travellers': 'Passenger vans for group trips',
  'force_urbania': 'Premium passenger vans',
  'tourist_buses': 'Mini buses and touring coaches',
};

class RentalChoiceCard extends StatelessWidget {
  const RentalChoiceCard(
      {super.key,
      required this.icon,
      required this.title,
      required this.count,
      required this.onTap,
      this.description,
      this.emptyLabel = 'No matching listings'});
  final IconData icon;
  final String title, emptyLabel;
  final String? description;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = count > 0 ? context.gxSuccessInk : context.gxMutedInk;
    return Card(
      color: context.gx.card,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: context.gx.border)),
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      child: InkWell(
          onTap: count > 0 ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Container(
                height: 48,
                width: 48,
                decoration: BoxDecoration(
                  color:
                      count > 0 ? context.gxSuccessSurface : context.gx.card2,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, size: 26, color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(title,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: count > 0
                                ? context.gx.ink
                                : context.gxMutedInk)),
                    if (description != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(description!,
                              style: TextStyle(
                                  fontSize: 12, color: context.gxMutedInk))),
                    const SizedBox(height: 6),
                    Text(count > 0 ? '$count available' : emptyLabel,
                        style: TextStyle(
                            color: color,
                            fontSize: 12,
                            fontWeight: FontWeight.bold)),
                  ])),
              if (count > 0)
                Icon(Icons.chevron_right, color: context.gxMutedInk),
            ]),
          )),
    );
  }
}
