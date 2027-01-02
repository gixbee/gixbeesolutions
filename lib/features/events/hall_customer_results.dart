import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/events_repository.dart';
import '../../shared/widgets/gx_network_error.dart';
import 'hall_bookmark.dart';
import 'hall_customer_flow_screen.dart';
import 'hall_customer_model.dart';
import 'hall_customer_ui.dart';

class HallCustomerResults extends ConsumerStatefulWidget {
  const HallCustomerResults({
    super.key,
    required this.cityId,
    required this.districtId,
    required this.location,
    required this.day,
    required this.event,
    required this.guests,
    required this.ac,
    required this.venue,
    required this.maxPrice,
    required this.onDateChanged,
    required this.onClearFilters,
  });
  final String? cityId, districtId;
  final String location, event, ac, venue;
  final DateTime day;
  final int guests;
  final int? maxPrice;
  final ValueChanged<DateTime> onDateChanged;
  final VoidCallback onClearFilters;

  @override
  ConsumerState<HallCustomerResults> createState() =>
      _HallCustomerResultsState();
}

class _HallCustomerResultsState extends ConsumerState<HallCustomerResults> {
  late DateTime _day = widget.day;
  late String _ac = widget.ac, _venue = widget.venue;
  late int? _budget = widget.maxPrice;
  String _sort = 'recommended';
  final _scroll = ScrollController();
  final _query = TextEditingController();
  bool _searching = false;
  late Future<List<Map<String, dynamic>>> _data = _load();

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (_searching) _query.clear();
    setState(() => _searching = !_searching);
  }

  Future<List<Map<String, dynamic>>> _load() =>
      ref.read(eventsRepositoryProvider).discoverHalls(
          cityId: widget.cityId,
          districtId: widget.districtId,
          day: DateFormat('yyyy-MM-dd', 'en_US').format(_day));

  void _changeDate(DateTime date) {
    if (DateUtils.isSameDay(date, _day)) return;
    setState(() {
      _day = date;
      _data = _load();
    });
    widget.onDateChanged(date);
  }

  void _clear() {
    setState(() {
      _ac = 'any';
      _venue = 'any';
      _budget = null;
    });
    widget.onClearFilters();
  }

  void _edit() {
    final route = ModalRoute.of(context);
    Navigator.of(context)
      ..popUntil((r) => r == route || r.isFirst)
      ..pop();
  }

  void _view(Map<String, dynamic> hall) {
    Navigator.push(
        context,
        MaterialPageRoute<void>(
            builder: (_) => HallCustomerProfileScreen(
                  hall: hall,
                  cityId: hall['cityId'] as String? ?? widget.cityId!,
                  eventType: widget.event,
                  date: _day,
                  guests: widget.guests,
                  acPreference: _ac,
                  maxPrice: _budget,
                  venue: _venue,
                  fromResults: true,
                  onEditSearch: _edit,
                  onDateChanged: _changeDate,
                  onClearFilters: _clear,
                )));
  }

  @override
  Widget build(BuildContext context) => HallPage(
      title: 'Available halls',
      actions: [
        IconButton(
            color: Colors.white,
            tooltip: _searching ? 'Close search' : 'Find by name',
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: _toggleSearch),
        const HallBookingsButton(),
      ],
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return GxNetworkError(
                error: snapshot.error,
                title: 'Hall search unavailable',
                onRetry: () => setState(() => _data = _load()));
          }
          final rows = HallCustomerModel.matches(snapshot.requireData,
              guests: widget.guests,
              event: widget.event,
              ac: _ac,
              venue: _venue,
              maxPrice: _budget,
              sort: _sort,
              query: _query.text);
          return RefreshIndicator(
            onRefresh: () async {
              setState(() => _data = _load());
              try {
                await _data;
              } catch (_) {/* The FutureBuilder displays the retry action. */}
            },
            child: ListView.separated(
              controller: _scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(15, 16, 15, 24),
              itemCount: rows.isEmpty ? 2 : rows.length + 1,
              separatorBuilder: (_, __) => const SizedBox(height: 14),
              itemBuilder: (_, index) {
                if (index == 0) return _summary(rows.length);
                if (rows.isEmpty) return _empty();
                final hall = rows[index - 1];
                final hasCity =
                    (hall['cityId'] ?? widget.cityId)?.toString().isNotEmpty ==
                        true;
                return _ResultCard(
                    hall: hall,
                    ac: _ac,
                    budget: _budget,
                    onView: hasCity ? () => _view(hall) : null);
              },
            ),
          );
        },
      ));

  List<String> get _filters => [
        if (_venue != 'any') _venue == 'indoor' ? 'Indoor' : 'Outdoor',
        if (_ac != 'any') _ac == 'ac' ? 'With AC' : 'Without AC',
        if (_budget != null) 'Up to ${hallMoney(_budget!)}',
      ];

  Widget _summary(int count) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 10,
          children: [
            HallPanel(
                color: hallTint,
                child: Row(children: [
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 4,
                          children: [
                        Text(widget.location,
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 16)),
                        Text(
                            '${widget.event} · ${DateFormat('EEE, d MMM yyyy').format(_day)} · ${eventGuests(widget.guests)}',
                            style: const TextStyle(
                                color: hallMuted, fontSize: 13)),
                      ])),
                  TextButton(
                      onPressed: _edit, child: const Text('Edit search')),
                ])),
            if (_searching)
              TextField(
                  controller: _query,
                  autofocus: true,
                  decoration: const InputDecoration(
                      hintText: 'Hall, venue or location',
                      prefixIcon: Icon(Icons.search)),
                  onChanged: (_) => setState(() {})),
            if (_filters.isNotEmpty)
              Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final label in _filters) HallBadge(label),
                    TextButton(onPressed: _clear, child: const Text('Clear'))
                  ]),
            Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text('$count ${count == 1 ? 'hall' : 'halls'} available',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                  DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                    value: _sort,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        color: hallGreen),
                    icon:
                        const Icon(Icons.keyboard_arrow_down, color: hallGreen),
                    items: const [
                      DropdownMenuItem(
                          value: 'recommended', child: Text('Recommended')),
                      DropdownMenuItem(
                          value: 'price', child: Text('Price: low to high')),
                      DropdownMenuItem(
                          value: 'capacity', child: Text('Largest capacity')),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _sort = value);
                    },
                  )),
                ]),
          ]);

  Widget _empty() => HallPanel(
          child: Column(
              spacing: 12,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
            const Icon(Icons.event_busy_outlined, size: 38, color: hallGreen),
            const Text('No halls match your search',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 19, fontWeight: FontWeight.w800, color: hallInk)),
            const Text(
                'Try the next day or change your search. Booked and blocked times are excluded.',
                textAlign: TextAlign.center,
                style: TextStyle(color: hallMuted)),
            FilledButton(
                onPressed: () => _changeDate(DateUtils.addDaysToDate(_day, 1)),
                child: const Text('Try next day')),
            OutlinedButton(onPressed: _edit, child: const Text('Edit search')),
            if (_filters.isNotEmpty)
              TextButton(
                  onPressed: _clear,
                  child: const Text('Clear optional filters')),
          ]));
}

class _ResultCard extends StatelessWidget {
  const _ResultCard(
      {required this.hall,
      required this.ac,
      required this.budget,
      required this.onView});
  final Map<String, dynamic> hall;
  final String ac;
  final int? budget;
  final VoidCallback? onView;

  @override
  Widget build(BuildContext context) {
    final summary = HallCustomerModel.summary(hall, ac: ac, maxPrice: budget);
    final capacity = hall['capacity'] as Map? ?? const {};
    final label = hall['hallName']?.toString() ?? 'Hall';
    final location = hall['location']?.toString() ?? '';
    return HallPanel(
        padding: EdgeInsets.zero,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
              onTap: onView,
              child: hallPhoto(hall['coverImageUrl']?.toString(), height: 180)),
          Padding(
              padding: const EdgeInsets.fromLTRB(15, 4, 15, 15),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 7,
                  children: [
                    Row(children: [
                      const Icon(Icons.verified_rounded,
                          size: 16, color: hallGreen),
                      const SizedBox(width: 5),
                      const Expanded(
                          child: Text('Verified business',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: hallGreen,
                                  fontWeight: FontWeight.w700))),
                      HallBookmarkButton(hallId: hall['hallId'] as String),
                    ]),
                    Text(label, style: Theme.of(context).textTheme.titleLarge),
                    Text(hall['businessName']?.toString() ?? '',
                        style: const TextStyle(color: hallMuted)),
                    if (location.isNotEmpty)
                      _line(Icons.place_outlined, location),
                    Wrap(spacing: 10, runSpacing: 5, children: [
                      if (capacity['seat'] != null)
                        HallBadge('${capacity['seat']} seats', muted: true),
                      if (capacity['dine'] != null)
                        HallBadge('${capacity['dine']} dining', muted: true),
                      HallBadge(
                          hall['spaceType'] == 'outdoor' ? 'Outdoor' : 'Indoor',
                          muted: true),
                    ]),
                    _line(Icons.calendar_month_outlined,
                        '${summary.slots} available time ${summary.slots == 1 ? 'slot' : 'slots'}${summary.hasAc ? ' · AC option available' : ''}',
                        color: hallGreen),
                    const Divider(color: hallBorder),
                    Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('From · GST incl.',
                                    style: TextStyle(
                                        fontSize: 12, color: hallMuted)),
                                Text(hallMoney(summary.price!),
                                    style: const TextStyle(
                                        fontSize: 20,
                                        color: hallGreen,
                                        fontWeight: FontWeight.w800)),
                              ]),
                          FilledButton.icon(
                              onPressed: onView,
                              iconAlignment: IconAlignment.end,
                              icon: const Icon(Icons.chevron_right, size: 18),
                              label: Text(onView == null
                                  ? 'Location unavailable'
                                  : 'View hall')),
                        ]),
                  ])),
        ]));
  }

  Widget _line(IconData icon, String text, {Color color = hallMuted}) =>
      Row(spacing: 5, children: [
        Icon(icon, size: 16, color: color),
        Expanded(
            child: Text(text, style: TextStyle(color: color, fontSize: 13))),
      ]);
}
