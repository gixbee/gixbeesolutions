part of 'hall_customer_flow_screen.dart';

String hallExtraHour(Map package, bool withAc) {
  final price = (package['prices'] as Map?)?[withAc ? 'extraAc' : 'extraNoAc'];
  return price is num ? hallMoney(price) : 'Confirm with hall';
}

String hallOptionName(Map hall, bool ac) => hall['spaceType'] == 'outdoor'
    ? 'Outdoor space'
    : ac
        ? 'With AC'
        : 'Without AC';

String hallSlotTime(Map row) {
  String clock(Object? raw) {
    final instant = DateTime.tryParse('$raw');
    if (instant == null) return '—';
    final ist = instant.toUtc().add(const Duration(hours: 5, minutes: 30));
    return DateFormat('h:mm a', 'en_US').format(ist);
  }

  return '${clock(row['start'])} – ${clock(row['end'])} IST';
}

String _duration(int minutes) => [
      if (minutes >= 60) '${minutes ~/ 60} h',
      if (minutes % 60 != 0) '${minutes % 60} min',
    ].join(' ');

String _slotDuration(Map row) {
  final start = DateTime.tryParse('${row['start']}');
  final end = DateTime.tryParse('${row['end']}');
  return start == null || end == null
      ? ''
      : _duration(end.difference(start).inMinutes);
}

String hallAcSummary(Map row) {
  if (row['acUsage'] != 'partial') {
    return '${_slotDuration(row)} AC · Full booking window';
  }
  final hours = row['acHours'] as num?;
  final included =
      hours == null ? '' : '${_duration((hours * 60).round())} AC · ';
  return row['acTiming'] == 'fixed'
      ? '${included}Fixed ${row['acFrom']} – ${row['acTo']}'
      : '${included}Flexible timing';
}

class HallCustomerSlotsScreen extends ConsumerStatefulWidget {
  const HallCustomerSlotsScreen({
    super.key,
    required this.hall,
    required this.cityId,
    required this.eventType,
    required this.date,
    required this.guests,
    required this.acPreference,
    this.venue = 'any',
    this.maxPrice,
    this.onEditSearch,
    this.fromResults = false,
    this.onDateChanged,
    this.onClearFilters,
  });

  final Map<String, dynamic> hall;
  final String cityId, eventType, acPreference, venue;
  final DateTime date;
  final int guests;
  final int? maxPrice;
  final VoidCallback? onEditSearch;
  final bool fromResults;
  final ValueChanged<DateTime>? onDateChanged;
  final VoidCallback? onClearFilters;

  @override
  ConsumerState<HallCustomerSlotsScreen> createState() =>
      _HallCustomerSlotsScreenState();
}

class _HallCustomerSlotsScreenState
    extends ConsumerState<HallCustomerSlotsScreen> {
  late DateTime _day = DateUtils.dateOnly(widget.date);
  bool _cleared = false;
  String? _selected;

  void _change(DateTime day, {bool clear = false}) {
    setState(() {
      _day = day;
      _cleared = _cleared || clear;
      _selected = null;
    });
    if (clear) {
      widget.onClearFilters?.call();
    } else {
      widget.onDateChanged?.call(_day);
    }
  }

  Future<void> _pickDay(
      BuildContext context, DateTime first, DateTime last) async {
    final picked = await showGxCalendar(
      context,
      title: 'Event date',
      initialDate: _day.isBefore(first)
          ? first
          : _day.isAfter(last)
              ? last
              : _day,
      firstDate: first,
      lastDate: last,
      accent: hallGreen,
      accentGradient: const [hallGreen, hallInk],
    );
    if (mounted && picked != null && !DateUtils.isSameDay(picked, _day)) {
      _change(picked);
    }
  }

  String _key(Map row) => '${row['slotId']}|${row['withAc']}';

  Future<void> _review(_Hall detail, _Hall row) async {
    final request = HallCustomerModel.request(detail: detail, slot: row);
    final option = hallOptionName(detail, row['withAc'] == true);
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => HallBookingReviewScreen(
            hall: detail,
            guests: widget.guests,
            eventType: widget.eventType,
            eventDate: _day,
            fromResults: widget.fromResults,
            selection: EventServiceSelection(
              businessId: detail['businessId'] as String,
              cityId: widget.cityId,
              start: DateTime.parse(row['start'] as String),
              end: DateTime.parse(row['end'] as String),
              address: detail['location']?.toString(),
              summary: '${detail['hallName']} · ${row['label']} · $option\n'
                  '${hallMoney(row['price'] as int)}',
              request: request,
            ),
            slot: row,
          ),
        ));
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      setState(() => _selected = null);
      ref.invalidate(_details((widget.hall['hallId'] as String, _day)));
    }
  }

  void _otherHalls() {
    final nav = Navigator.of(context);
    if (widget.fromResults) {
      nav.popUntil(
          (route) => route.settings.name == '/halls/results' || route.isFirst);
    } else {
      nav.maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = _details((widget.hall['hallId'] as String, _day));
    final result = ref.watch(provider);
    void refresh() {
      setState(() => _selected = null);
      ref.invalidate(provider);
    }

    return result.when(
      skipLoadingOnRefresh: false,
      loading: () => const HallPage(
          title: 'Choose time & price',
          body: Center(child: CircularProgressIndicator())),
      error: (error, _) => HallPage(
          title: 'Choose time & price',
          body: GxNetworkError(
              error: error,
              title: 'Availability unavailable',
              onRetry: refresh)),
      data: (detail) => _page(detail, refresh),
    );
  }

  Widget _page(_Hall detail, VoidCallback refresh) {
    final window = HallCustomerModel.bookingWindow(detail);
    final issue = HallCustomerModel.eligibilityIssue(detail,
        date: _day, guests: widget.guests, event: widget.eventType);
    final filters = <String>[
      if (widget.venue != 'any')
        widget.venue == 'indoor' ? 'Indoor' : 'Outdoor',
      if (widget.acPreference != 'any')
        widget.acPreference == 'ac' ? 'With AC' : 'Without AC',
      if (widget.maxPrice != null) 'Up to ${hallMoney(widget.maxPrice!)}',
    ];
    final rows = issue != null
        ? <_Hall>[]
        : HallCustomerModel.availableSlots(
            detail,
            ac: _cleared ? 'any' : widget.acPreference,
            maxPrice: _cleared ? null : widget.maxPrice,
          );
    final chosen = rows.where((row) => _key(row) == _selected).firstOrNull;
    final offers = (detail['slots'] as List? ?? const []).whereType<Map>();
    final next = _day.isBefore(window.first)
        ? window.first
        : DateUtils.addDaysToDate(_day, 1);
    final canAdvance = !next.isAfter(window.last);
    final filtered = filters.isNotEmpty && !_cleared;
    return HallPage(
      title: 'Choose time & price',
      actions: const [HallBookingsButton()],
      body: _body([
        const HallSteps(2),
        HallVenueMini(detail),
        _datePanel(window.first, window.last),
        if (filtered)
          Row(children: [
            Expanded(
                child: Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: [for (final f in filters) HallBadge(f)])),
            TextButton(
                onPressed: () => _change(_day, clear: true),
                child: const Text('Clear')),
          ]),
        if (issue != null)
          Text(issue,
              style: const TextStyle(
                  color: Color(0xFF983421), fontWeight: FontWeight.w600)),
        Row(children: [
          const Expanded(child: Text('Available packages', style: _heading)),
          const Flexible(
              fit: FlexFit.loose, child: Text('GST included', style: _hint)),
          IconButton(
              onPressed: refresh,
              tooltip: 'Refresh availability',
              icon: const Icon(Icons.refresh, color: hallGreen)),
        ]),
        if (rows.isNotEmpty)
          const Text('Select one price option for your preferred time.',
              style: _hint),
        for (final slot in offers)
          if (slot['offer'] is Map && slot['offer']['enabled'] != false)
            _slotCard(detail, slot, rows, issue),
        if (rows.isEmpty)
          HallPanel(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                Text(
                    'No selectable packages. Try another event date${filtered ? ' or clear your filters' : ''}.'),
                if (canAdvance)
                  OutlinedButton(
                      onPressed: () => _change(next),
                      child: Text(_day.isBefore(window.first)
                          ? 'Try first eligible day'
                          : 'Try next day'))
                else if (widget.onEditSearch != null)
                  OutlinedButton(
                      onPressed: widget.onEditSearch,
                      child: const Text('Edit search')),
              ]))
        else
          _extraHours(detail, rows),
      ]),
      footer: rows.isEmpty
          ? HallFooter(
              label: widget.fromResults
                  ? 'View other halls'
                  : 'Back to hall details',
              onPressed: _otherHalls,
            )
          : HallFooter(
              label: 'Review booking',
              onPressed: chosen == null ? null : () => _review(detail, chosen),
              summary: chosen == null
                  ? _summary('Choose a price option')
                  : _summary(
                      '${chosen['label']} · ${hallOptionName(detail, chosen['withAc'] == true)}',
                      chosen['price'] as int),
            ),
    );
  }

  Widget _datePanel(DateTime first, DateTime last) {
    final valid = !first.isAfter(last);
    return HallPanel(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            const Text('Event date', style: _hint),
            Row(spacing: 7, children: [
              IconButton.outlined(
                tooltip: 'Previous day',
                icon: const Icon(Icons.chevron_left),
                onPressed: !valid || !_day.isAfter(first)
                    ? null
                    : () => _change(_day.isAfter(last)
                        ? last
                        : DateUtils.addDaysToDate(_day, -1)),
              ),
              Expanded(
                  child: Builder(
                      builder: (context) => OutlinedButton(
                            onPressed: valid
                                ? () => _pickDay(context, first, last)
                                : null,
                            style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                    vertical: 8, horizontal: 6)),
                            child: Text(
                                DateFormat('d MMM yyyy', 'en_US').format(_day),
                                textAlign: TextAlign.center),
                          ))),
              IconButton.outlined(
                tooltip: 'Next day',
                icon: const Icon(Icons.chevron_right),
                onPressed: !valid || !_day.isBefore(last)
                    ? null
                    : () => _change(_day.isBefore(first)
                        ? first
                        : DateUtils.addDaysToDate(_day, 1)),
              ),
            ]),
            Row(children: [
              Expanded(
                  child: Text('${widget.eventType} · ${widget.guests} guests')),
              if (widget.onEditSearch != null)
                Flexible(
                    fit: FlexFit.loose,
                    child: TextButton(
                        onPressed: widget.onEditSearch,
                        child: const Text('Edit search'))),
            ]),
            Text(
                valid
                    ? 'Choose a date from ${_date(first)} to ${_date(last)}.'
                    : 'This hall has no open booking window.',
                style: _hint),
          ],
        ));
  }

  Widget _slotCard(_Hall detail, Map slot, List<_Hall> rows, String? issue) {
    final offer = slot['offer'] as Map;
    final options = rows.where((row) => row['slotId'] == offer['id']).toList();
    final unavailable = issue != null || slot['available'] != true;
    final selected = options.any((row) => _key(row) == _selected);
    final ac = options.where((row) => row['withAc'] == true).firstOrNull;
    final duration = _slotDuration(slot);
    return HallPanel(
      color: options.isEmpty ? const Color(0xFFF0F4F1) : null,
      padding: const EdgeInsets.all(13),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 9,
          children: [
            Row(spacing: 6, children: [
              Expanded(
                  child: Text('${offer['label'] ?? 'Time slot'}',
                      style: _heading)),
              Flexible(
                  fit: FlexFit.loose,
                  child: HallBadge(
                      unavailable
                          ? 'Unavailable'
                          : options.isEmpty
                              ? 'Not in filters'
                              : selected
                                  ? 'Selected'
                                  : 'Available',
                      muted: options.isEmpty)),
            ]),
            Text(
                [hallSlotTime(slot), if (duration.isNotEmpty) duration]
                    .join(' · '),
                style: _hint),
            if (options.isEmpty)
              Text(
                  issue ??
                      (unavailable
                          ? 'This time is unavailable or already booked.'
                          : 'No pricing option matches your filters.'),
                  style: _hint)
            else if (options.length == 1)
              _priceTile(detail, options.first)
            else
              _columns([for (final row in options) _priceTile(detail, row)]),
            if (ac != null)
              DecoratedBox(
                decoration: BoxDecoration(
                    color: hallTint, borderRadius: BorderRadius.circular(9)),
                child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        const Text('With AC includes', style: _hint),
                        Text(hallAcSummary(ac),
                            style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: hallGreen)),
                        if (ac['acUsage'] == 'partial')
                          Text(
                              ac['acTiming'] == 'fixed'
                                  ? 'AC operates at the listed times only.'
                                  : 'Agree on the AC timing directly with the hall.',
                              style: _hint),
                      ],
                    )),
              ),
          ]),
    );
  }

  Widget _priceTile(_Hall detail, _Hall row) {
    final key = _key(row);
    final selected = key == _selected;
    final price = row['price'] as int;
    final base = row['basePrice'] as int;
    return Material(
      color: selected ? hallTint : Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
            color: selected ? hallGreen : hallBorder, width: selected ? 2 : 1),
      ),
      child: Semantics(
        selected: selected,
        button: true,
        inMutuallyExclusiveGroup: true,
        child: InkWell(
          key: ValueKey('hall-slot-$key'),
          onTap: () => setState(() => _selected = key),
          child: Container(
            constraints: const BoxConstraints(minHeight: 87),
            padding: const EdgeInsets.all(10),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 5,
                children: [
                  Row(spacing: 3, children: [
                    Expanded(
                        child: Text(
                            hallOptionName(detail, row['withAc'] == true),
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w700))),
                    Icon(
                        selected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: selected ? hallGreen : hallMuted,
                        size: 18),
                  ]),
                  Text(hallMoney(price),
                      style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: hallGreen)),
                  if (base > price)
                    Wrap(spacing: 6, runSpacing: 3, children: [
                      Text(hallMoney(base),
                          style: _hint.copyWith(
                              decoration: TextDecoration.lineThrough)),
                      if ((row['discountPercent'] as int) > 0)
                        Text('${row['discountPercent']}% off',
                            style: _hint.copyWith(
                                color: hallGreen, fontWeight: FontWeight.w700)),
                    ]),
                ]),
          ),
        ),
      ),
    );
  }

  Widget _extraHours(_Hall detail, List<_Hall> rows) {
    final package = detail['package'] as Map? ?? const {};
    return _section('Extra hours (optional)', [
      for (final withAc in [false, true])
        if (rows.any((row) => row['withAc'] == withAc))
          HallFact('${hallOptionName(detail, withAc)} / hour',
              hallExtraHour(package, withAc)),
      const Text(
          'Extra time requires approval from the hall and is separate from the booking price.',
          style: _hint),
    ]);
  }
}
