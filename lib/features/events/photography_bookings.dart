part of 'photography_dashboard.dart';

class PhotographyBookingsScreen extends ConsumerStatefulWidget {
  const PhotographyBookingsScreen({
    super.key,
    required this.business,
    this.initialFilter = StudioFilter.requests,
  });
  final Business business;
  final StudioFilter initialFilter;
  @override
  ConsumerState<PhotographyBookingsScreen> createState() =>
      _PhotographyBookingsState();
}

class _PhotographyBookingsState
    extends ConsumerState<PhotographyBookingsScreen> {
  late StudioFilter _tab = widget.initialFilter;
  final _query = TextEditingController();
  String _source = 'All sources', _when = 'All dates', _task = 'All actions';
  DateTimeRange? _dates;
  bool get _filtered =>
      _source != 'All sources' ||
      _dates != null ||
      (_tab == StudioFilter.attention && _task != 'All actions');
  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _reset() => setState(() {
        _query.clear();
        _source = 'All sources';
        _when = 'All dates';
        _task = 'All actions';
        _dates = null;
      });

  Future<void> _chooseDates(String mode) async {
    final today = DateUtils.dateOnly(studioNow());
    final first = DateTime(today.year - 10);
    final last = DateTime(today.year + 10);
    DateTimeRange? dates;
    if (mode == 'Specific date') {
      final picked = await showGxCalendar(
        context,
        title: 'Event date',
        initialDate: _dates?.start ?? today,
        firstDate: first,
        lastDate: last,
      );
      if (picked == null) return;
      dates = DateTimeRange(start: picked, end: picked);
    } else if (mode == 'Date range') {
      dates = await showDateRangePicker(
        context: context,
        firstDate: first,
        lastDate: last,
        initialDateRange: _dates,
      );
      if (dates == null) return;
    } else if (mode != 'All dates') {
      dates = DateTimeRange(
        start: today,
        end: today.add(
          Duration(
            days: mode == 'Today'
                ? 0
                : mode == 'Next 7 days'
                    ? 6
                    : 29,
          ),
        ),
      );
    }
    if (mounted) {
      setState(() {
        _when = mode;
        _dates = dates;
      });
    }
  }

  bool _dateMatches(Shoot s) {
    final range = _dates;
    if (range == null) return true;
    final day = DateUtils.dateOnly(s.start);
    return !day.isBefore(range.start) && !day.isAfter(range.end);
  }

  Widget _choice(
    String title,
    String selected,
    List<String> items,
    ValueChanged<String> onChanged,
  ) =>
      DropdownButtonFormField<String>(
        key: ValueKey((title, selected)),
        initialValue: selected,
        isExpanded: true,
        decoration: InputDecoration(labelText: title),
        items: [
          for (final name in items)
            DropdownMenuItem(
              value: name,
              child: Text(name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      );

  @override
  Widget build(BuildContext context) => _StudioView(widget.business, (
        context,
        data,
      ) {
        const primary = [
          StudioFilter.requests,
          StudioFilter.upcoming,
          StudioFilter.waiting,
          StudioFilter.all,
        ];
        final rows = data.bookings
            .where(
              (r) =>
                  r.matches(_tab) &&
                  (_source == 'All sources' ||
                      r.offline == (_source == 'Offline')) &&
                  (_tab != StudioFilter.attention ||
                      _task == 'All actions' ||
                      r.task == _task) &&
                  (_dates == null || r.sessions.any(_dateMatches)) &&
                  r.contains(_query.text),
            )
            .toList();
        final now = studioNow();
        Shoot? selected(StudioBooking b) {
          final sessions = b.sessions.where(_dateMatches);
          return sessions.where((s) => s.end.isAfter(now)).firstOrNull ??
              sessions.firstOrNull;
        }

        rows.sort((a, b) {
          final c = (selected(a)?.start ?? now).compareTo(
            selected(b)?.start ?? now,
          );
          return _tab == StudioFilter.history ? -c : c;
        });
        final hint = switch (_tab) {
          StudioFilter.requests =>
            'Review customer inquiries and send a quote. A request does not reserve the date.',
          StudioFilter.waiting =>
            'Sent quotes do not reserve dates. Temporary holds reserve a space until their deadline.',
          StudioFilter.attention =>
            'Review payments, booking changes and completed shoots.',
          StudioFilter.production =>
            'Track editing and delivery after each shoot.',
          StudioFilter.balance => 'Payments still due directly to your studio.',
          _ => null,
        };
        final filter = _dates;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Bookings'),
            actions: [
              IconButton(
                tooltip: 'Refresh',
                onPressed: () => ref.invalidate(_studioProvider(data.business)),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          body: SafeArea(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
              itemCount: rows.length + 1,
              itemBuilder: (context, index) {
                if (index > 0) {
                  final r = rows[index - 1];
                  return _BookingTile(
                    r,
                    selected(r),
                    () => _visit(
                      context,
                      ref,
                      data.business,
                      _BookingDetail(data.business, r.id, r.offline),
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: [
                    _BookingTabs(
                      tabs: primary,
                      selected: _tab,
                      count: data.count,
                      change: (tab) => setState(() => _tab = tab),
                    ),
                    if (!primary.contains(_tab))
                      Text(_tab.label, style: _title),
                    if (hint != null)
                      Text(hint, style: Theme.of(context).textTheme.bodyMedium),
                    if (data.calendarError != null)
                      _CalendarWarning(
                        () => ref.invalidate(_studioProvider(data.business)),
                      ),
                    TextField(
                      controller: _query,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Search name, phone or event',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _query.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear search',
                                onPressed: () => setState(_query.clear),
                                icon: const Icon(Icons.clear),
                              ),
                      ),
                    ),
                    Card(
                      margin: EdgeInsets.zero,
                      child: ExpansionTile(
                        leading: const Icon(Icons.tune),
                        title:
                            Text(_filtered ? 'Filters · Applied' : 'Filters'),
                        childrenPadding: const EdgeInsets.all(12),
                        children: [
                          Column(
                            spacing: 14,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _choice(
                                'Show bookings',
                                _tab.label,
                                StudioFilter.values
                                    .map((f) => f.label)
                                    .toList(),
                                (v) => setState(
                                  () => _tab = StudioFilter.values.firstWhere(
                                    (f) => f.label == v,
                                  ),
                                ),
                              ),
                              _choice(
                                'Booking source',
                                _source,
                                ['All sources', 'Online', 'Offline'],
                                (s) => setState(() => _source = s),
                              ),
                              _choice(
                                  'Event dates',
                                  _when,
                                  [
                                    'All dates',
                                    'Today',
                                    'Next 7 days',
                                    'Next 30 days',
                                    'Specific date',
                                    'Date range',
                                  ],
                                  _chooseDates),
                              if (filter != null)
                                TextButton.icon(
                                  onPressed: () => _chooseDates(_when),
                                  icon: const Icon(Icons.date_range_outlined),
                                  label: Text(
                                    DateUtils.isSameDay(
                                            filter.start, filter.end)
                                        ? DateFormat(
                                            'd MMM yyyy',
                                          ).format(filter.start)
                                        : '${DateFormat('d MMM yyyy').format(filter.start)} – ${DateFormat('d MMM yyyy').format(filter.end)}',
                                  ),
                                ),
                              if (_tab == StudioFilter.attention)
                                _choice(
                                    'Action needed',
                                    _task,
                                    [
                                      'All actions',
                                      'Verify payments',
                                      'Cancellation / date changes',
                                      'Record refunds',
                                      'Close finished bookings',
                                    ],
                                    (v) => setState(() => _task = v)),
                              TextButton(
                                onPressed: _reset,
                                child: const Text('Clear filters'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (rows.isEmpty)
                      _Panel([
                        const Center(
                          child: _Glyph(Icons.event_note_outlined, size: 28),
                        ),
                        Text(
                          _filtered || _query.text.isNotEmpty
                              ? 'No matching bookings'
                              : switch (_tab) {
                                  StudioFilter.requests => 'No new requests',
                                  StudioFilter.upcoming => 'No upcoming shoots',
                                  StudioFilter.attention =>
                                    'You’re all caught up',
                                  _ => 'No bookings in this view',
                                },
                          textAlign: TextAlign.center,
                          style: _title,
                        ),
                        if (_filtered || _query.text.isNotEmpty)
                          TextButton(
                            onPressed: _reset,
                            child: const Text('Show unfiltered results'),
                          ),
                      ]),
                  ],
                );
              },
            ),
          ),
        );
      });
}

class _BookingTabs extends StatelessWidget {
  const _BookingTabs(
      {required this.tabs,
      required this.selected,
      required this.count,
      required this.change});
  final List<StudioFilter> tabs;
  final StudioFilter selected;
  final int Function(StudioFilter) count;
  final ValueChanged<StudioFilter> change;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget button(StudioFilter tab) {
      final active = tab == selected;
      return Semantics(
        button: true,
        selected: active,
        child: Material(
          color: active ? _green : colors.surface,
          shape: RoundedRectangleBorder(
              side: BorderSide(color: active ? _green : colors.outlineVariant),
              borderRadius: BorderRadius.circular(12)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
              onTap: () => change(tab),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(4),
                child: Text('${tab.label} (${count(tab)})',
                    textAlign: TextAlign.center,
                    style: _small.copyWith(
                        fontSize: 12,
                        color: active ? Colors.white : colors.onSurface)),
              )),
        ),
      );
    }

    return LayoutBuilder(builder: (context, box) {
      final large =
          MediaQuery.textScalerOf(context).scale(12) > box.maxWidth / 26;
      Widget line(Iterable<StudioFilter> values) => IntrinsicHeight(
              child: Row(
                  spacing: 5,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                for (final t in values)
                  Expanded(
                      flex: large
                          ? 1
                          : switch (t) {
                              StudioFilter.waiting => 32,
                              StudioFilter.all => 18,
                              _ => 25
                            },
                      child: button(t)),
              ]));
      return large
          ? Column(
              spacing: 5, children: [line(tabs.take(2)), line(tabs.skip(2))])
          : line(tabs);
    });
  }
}

class _BookingTile extends StatelessWidget {
  const _BookingTile(this.r, this.session, this.onTap);
  final StudioBooking r;
  final Shoot? session;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(top: 12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 5,
                  children: [
                    _Pill(r.offline ? 'Offline' : 'Online'),
                    _Pill(
                      r.label,
                      alert: r.hold || r.state == 'request' || r.task != null,
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(child: Text(r.title, style: _title)),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                Text([r.client, if (r.venue.isNotEmpty) r.venue].join(' · ')),
                if (session != null)
                  _Info(Icons.calendar_today_outlined, _schedule(session!)),
                if (r.sessions.length > 1)
                  Text('${r.sessions.length} sessions', style: _small),
                if (r.until != null && (r.hold || r.state == 'quoted'))
                  Text(
                    '${r.hold ? 'Reserved' : 'Quote valid'} until ${_date(r.until!)}',
                  ),
                if (r.total != null)
                  Text(
                    [
                      _money(r.total!),
                      if (r.active && r.due > 0) '${_money(r.due)} due',
                    ].join(' · '),
                    style: _small,
                  ),
                if (r.task != null)
                  Text(r.task!, style: _small.copyWith(color: _amber)),
              ],
            ),
          ),
        ),
      );
}

class _Info extends StatelessWidget {
  const _Info(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
        spacing: 8,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: businessAccent(context), size: 18),
          Expanded(child: Text(text)),
        ],
      );
}
