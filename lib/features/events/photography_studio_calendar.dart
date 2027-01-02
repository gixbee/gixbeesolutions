part of 'photography_owner_calendar_screen.dart';

typedef _Map = Map<String, dynamic>;
String _ymd(DateTime date) => DateFormat('yyyy-MM-dd').format(date);
String _dayLabel(DateTime date) => DateFormat('EEE, d MMM yyyy').format(date);
String _timeLabel(DateTime date) => DateFormat('h:mm a').format(date);
String _money(num value) => NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: 0,
    ).format(value);
DateTime _clock() => StudioCalendarIndex.indiaClock(DateTime.now());
DateTime _today() => StudioCalendarIndex.dayKey(_clock());
Map _metadata(Map row) => row['details'] as Map? ?? const {};
Widget _title(String text) => Text(
      text,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
    );
Widget _panel(
  List<Widget> children, {
  Color? color,
  EdgeInsetsGeometry padding = const EdgeInsets.all(14),
}) =>
    Card(
      color: color,
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: children,
        ),
      ),
    );
Widget _badge(String label, {Color tone = const Color(0xff08713b)}) =>
    DecoratedBox(
      decoration: BoxDecoration(
        color: tone.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 9),
        child: Text(
          label,
          style: TextStyle(
            color: tone,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );

class _StudioCalendar extends ConsumerStatefulWidget {
  const _StudioCalendar(this.page);
  final PhotographyOwnerCalendarScreen page;
  @override
  ConsumerState<_StudioCalendar> createState() => _StudioCalendarState();
}

class _StudioCalendarState extends ConsumerState<_StudioCalendar> {
  PhotographyOwnerCalendarScreen get page => widget.page;
  String get id => page.business.id;
  String get view => page.initialView;
  String get heading => switch (view) {
        'capacity' => 'Daily booking limit',
        'settings' => 'Booking preferences',
        'block' => 'Block / reopen dates',
        'offline' => page.existingBooking == null
            ? 'Add offline booking'
            : 'Edit offline booking',
        'availability' => 'Check availability',
        _ => 'Booking calendar',
      };
  final _scroll = ScrollController();
  late DateTime _selected = StudioCalendarIndex.dayKey(
    page.initialDate ?? _today(),
  );
  bool _week = false, _loading = true;
  String _source = 'all';
  int _revision = 0, _loadId = 0;
  _Map _catalogue = {};
  StudioCalendarIndex? _index;
  Timer? _timer;
  Object? _error;
  List<_Map> _entries = [], _inquiries = [];

  @override
  void initState() {
    super.initState();
    if (view == 'calendar') {
      ref.listenManual(
        serviceCalendarRevisionProvider(id),
        (_, __) => _reload(),
      );
    }
    _reload();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final counter = ++_loadId;
    final repo = ref.read(eventsRepositoryProvider);
    if (_error != null) {
      setState(() {
        _error = null;
        _loading = true;
      });
    }
    try {
      final (raw, entries, requests) = await (
        repo.catalogue(id, 'PHOTOGRAPHY'),
        repo.studioCalendar(id),
        view == 'calendar'
            ? repo.studioPlans(id)
            : Future.value(<_Map>[]),
      ).wait;
      if (!mounted || counter != _loadId) return;
      _catalogue = Map<String, dynamic>.from(raw['catalogue'] as Map? ?? {});
      _revision = (raw['revision'] as num?)?.toInt() ?? 0;
      _entries = entries;
      _inquiries = requests;
      _reindex();
    } catch (e) {
      if (mounted && counter == _loadId) {
        setState(() {
          _loading = false;
          _error = e;
        });
      }
    }
  }

  void _reindex() {
    final index = StudioCalendarIndex(
      businessId: id,
      entries: _entries,
      plans: _inquiries,
      limit: (_catalogue['maxBookingsPerDay'] as num?)?.toInt() ?? 1,
    );
    setState(() {
      _index = index;
      _loading = false;
      _error = null;
    });
    _timer?.cancel();
    final midnight = StudioCalendarIndex.asInstant(
      _today().add(const Duration(days: 1)),
    );
    final expiry = index.refreshAt;
    final next =
        expiry != null && expiry.isBefore(midnight) ? expiry : midnight;
    _timer = Timer(
      next.difference(DateTime.now()) + const Duration(seconds: 1),
      () {
        if (mounted) _reindex();
      },
    );
  }

  Future<void> _open(String section, {_Map? edit}) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => PhotographyOwnerCalendarScreen(
          business: page.business,
          initialDate: _selected,
          initialView: section,
          existingBooking: edit,
          onOpenBooking: page.onOpenBooking,
        ),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _details(_Map row) async {
    final offline = row['source'] == 'offline';
    if (offline && _metadata(row)['service'] != 'PHOTOGRAPHY') {
      await Navigator.push(
        context,
        ModuleRoute.business(
          builder: (_) => EventVendorCalendarScreen(businessId: id),
        ),
      );
    } else if (page.onOpenBooking != null) {
      await page.onOpenBooking!(context, row);
    } else if (!offline) {
      final plan = row['planId'];
      if (plan is String) {
        await Navigator.push(
          context,
          ModuleRoute.business(
            builder: (_) => EventPlanDetailScreen(planId: plan),
          ),
        );
      }
    } else {
      final choice = await showModalBottomSheet<String>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        builder: (ctx) => ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: _title(row['title'] ?? 'Offline booking'),
              subtitle: Text(
                [
                  _metadata(row)['client'],
                  _metadata(row)['venue'],
                ].whereType<String>().join(' · '),
              ),
            ),
            if (row['cancelledAt'] == null &&
                _metadata(row)['bookingState'] != 'completed')
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit offline booking'),
                onTap: () => Navigator.pop(ctx, 'edit'),
              ),
            ListTile(
              leading: const Icon(Icons.history),
              title: const Text('Change history'),
              onTap: () => Navigator.pop(ctx, 'history'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return;
      if (choice == 'edit') return _open('offline', edit: row);
      await Navigator.push(
        context,
        ModuleRoute.business(
          builder: (_) => CalendarBookingHistoryScreen(
            businessId: id,
            entryId: StudioCalendarIndex.idOf(row),
            title: row['title'] ?? 'Booking',
          ),
        ),
      );
    }
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(heading),
          actions: [
            if (view == 'calendar') ...[
              IconButton(
                tooltip: 'Refresh calendar',
                onPressed: _loading ? null : _reload,
                icon: const Icon(Icons.refresh),
              ),
              PopupMenuButton<String>(
                onSelected: _open,
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'availability',
                    child: Text('Check availability'),
                  ),
                  PopupMenuItem(
                    value: 'settings',
                    child: Text('Booking preferences'),
                  ),
                ],
              ),
            ],
          ],
        ),
        body: SafeArea(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? GxNetworkError(
                      title: 'Calendar unavailable',
                      error: _error,
                      onRetry: _reload,
                    )
                  : view == 'calendar'
                      ? _calendar(_index!)
                      : _StudioForm(
                          page: page,
                          index: _index!,
                          date: _selected,
                          catalogue: _catalogue,
                          revision: _revision,
                        ),
        ),
      );

  void _jump(DateTime day) {
    setState(() => _selected = day);
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  void _move(int step) {
    if (_week) {
      _jump(_selected.add(Duration(days: step * 7)));
    } else {
      final last = DateTime.utc(_selected.year, _selected.month + step + 1, 0);
      _jump(
        DateTime.utc(last.year, last.month, _selected.day.clamp(1, last.day)),
      );
    }
  }

  Future<void> _pickMonth() async {
    var year = _selected.year;
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (context, rebuild) => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: year > 1900 ? () => rebuild(() => year--) : null,
                    tooltip: 'Previous year',
                    icon: const Icon(Icons.chevron_left),
                  ),
                  _title('$year'),
                  IconButton(
                    onPressed: year < 2100 ? () => rebuild(() => year++) : null,
                    tooltip: 'Next year',
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              for (var group = 0; group < 4; group++)
                Row(
                  children: [
                    for (var i = 1; i <= 3; i++)
                      Expanded(
                        child: TextButton(
                          onPressed: () => Navigator.pop(
                            sheet,
                            DateTime.utc(year, group * 3 + i),
                          ),
                          child: Text(
                            DateFormat(
                              'MMM',
                            ).format(DateTime.utc(year, group * 3 + i)),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) _jump(picked);
  }

  Widget _calendar(StudioCalendarIndex index) {
    final day = index.day(_selected), today = _today();
    final past = _selected.isBefore(today), blocked = day.block != null;
    final note = blocked ? _metadata(day.block!)['note'] as String? : null;
    bool matches(_Map row) => _source == 'all' || _source == row['source'];
    final inquiries = day.inquiries.where(matches).toList();
    final closed = day.closed.values.where(matches).toList();
    final reserved = day.reserved.entries.toList();
    final status = past
        ? 'Past date'
        : blocked
            ? 'Blocked'
            : day.available == 0
                ? 'Fully booked'
                : '${day.available} available';
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
        children: [
          _grid(index, today),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _title(_dayLabel(_selected))),
              TextButton(
                onPressed: () => _jump(_selected),
                child: const Text('Change date'),
              ),
            ],
          ),
          _panel([
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                _title('${reserved.length} of ${index.limit} reserved'),
                _badge(
                  status,
                  tone: past
                      ? Colors.grey.shade600
                      : day.available == 0
                          ? Colors.red.shade700
                          : businessAccent(context),
                ),
              ],
            ),
            if (note != null && note.isNotEmpty) Text(note),
            if (!past && day.available == 0)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () {
                    final next = index.nextOpen(_selected);
                    if (next == null) {
                      showGxSnack(
                        context,
                        'No free dates in the next two years.',
                      );
                    } else {
                      _jump(next);
                    }
                  },
                  child: const Text('Find next available date'),
                ),
              ),
          ]),
          const SizedBox(height: 8),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              DropdownButton<String>(
                value: _source,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('All sources')),
                  DropdownMenuItem(value: 'gixbee', child: Text('Online')),
                  DropdownMenuItem(value: 'offline', child: Text('Offline')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _source = v);
                },
              ),
              if (!past)
                TextButton(
                  onPressed: () => _open('block'),
                  child: Text(blocked ? 'Edit block' : 'Block date'),
                ),
              TextButton(
                onPressed: () => _open('capacity'),
                child: const Text('Edit limit'),
              ),
            ],
          ),
          if (_source != 'all')
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text(
                'Capacity includes both online and offline bookings.',
              ),
            ),
          for (final (i, entry) in reserved.indexed)
            if (matches(entry.value.first))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _reserved(i + 1, entry.value),
              ),
          if (!past)
            for (var i = reserved.length; i < index.limit; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _panel([
                  Row(
                    spacing: 8,
                    children: [
                      Icon(
                        blocked ? Icons.block : Icons.add_circle_outline,
                        color: businessAccent(context),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Booking ${i + 1}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(blocked ? 'Blocked' : 'Available'),
                          ],
                        ),
                      ),
                      if (!blocked)
                        Flexible(
                          child: OutlinedButton(
                            onPressed: () => _open('offline'),
                            child: const Text(
                              '+ Add booking',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                    ],
                  ),
                ]),
              ),
          if (!reserved.any((r) => matches(r.value.first)) &&
              (past || _source != 'all'))
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('No matching bookings on this date.'),
            ),
          if (inquiries.isNotEmpty)
            _panel([
              _title('Inquiries · ${inquiries.length}'),
              const Text('These do not reserve booking spaces yet.'),
              for (final row in inquiries) _sessionRow(row),
            ]),
          if (closed.isNotEmpty)
            Card(
              margin: const EdgeInsets.only(top: 12),
              child: ExpansionTile(
                title: Text('Released / closed requests · ${closed.length}'),
                children: [for (final row in closed) _sessionRow(row)],
              ),
            ),
        ],
      ),
    );
  }

  String _when(_Map row) {
    final start = PhotographyCalendarMath.inIndia(row['startAt'])!;
    final end = PhotographyCalendarMath.inIndia(row['endAt'])!;
    String clock(DateTime instant) =>
        StudioCalendarIndex.dayKey(instant) == _selected
            ? _timeLabel(instant)
            : DateFormat('d MMM h:mm a').format(instant);
    return '${clock(start)} – ${clock(end)}';
  }

  Widget _sessionRow(_Map row) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        title: Text(row['title'] ?? 'Photography'),
        subtitle: Text(_when(row)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _details(row),
      );

  Widget _reserved(int number, List<_Map> sessions) {
    final row = sessions.first, meta = _metadata(row);
    final held = meta['bookingState'] == 'hold';
    final expiry =
        held ? PhotographyCalendarMath.inIndia(meta['holdUntil']) : null;
    final online = row['source'] == 'gixbee';
    final done =
        meta['bookingState'] == 'completed' || row['status'] == 'COMPLETED';
    final status = done
        ? 'Completed'
        : held
            ? 'Hold'
            : row['status'] == 'CANCEL_REQUESTED'
                ? 'Cancellation requested'
                : 'Confirmed';
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _details(row),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Booking $number',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  _badge(
                    status,
                    tone:
                        held ? Colors.orange.shade900 : businessAccent(context),
                  ),
                  _badge(
                    online ? 'Online' : 'Offline',
                    tone: Colors.blueGrey.shade600,
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(child: _title(row['title'] ?? 'Photography')),
                  const Icon(Icons.chevron_right),
                ],
              ),
              if ((meta['client'] ?? '').toString().isNotEmpty)
                Text(meta['client']),
              for (final session in sessions.take(2))
                Row(
                  spacing: 7,
                  children: [
                    const Icon(Icons.schedule, size: 17),
                    Expanded(child: Text(_when(session))),
                  ],
                ),
              if (sessions.length > 2)
                Text('+${sessions.length - 2} more sessions'),
              Row(
                spacing: 7,
                children: [
                  const Icon(Icons.person_outline, size: 17),
                  Expanded(
                    child: Text(
                      (meta['teamLead'] as String?)?.trim().isNotEmpty == true
                          ? meta['teamLead']
                          : 'Team lead not assigned',
                    ),
                  ),
                ],
              ),
              if (expiry != null)
                Text(
                  'Held until ${DateFormat('d MMM, h:mm a').format(expiry)}',
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _grid(StudioCalendarIndex index, DateTime today) {
    final first = DateTime.utc(_selected.year, _selected.month);
    final start = _week
        ? _selected.subtract(Duration(days: _selected.weekday % 7))
        : first;
    final count = _week ? 7 : DateTime.utc(first.year, first.month + 1, 0).day;
    final caption = _week
        ? '${DateFormat('d MMM').format(start)} – ${DateFormat('d MMM y').format(start.add(const Duration(days: 6)))}'
        : DateFormat('MMMM yyyy').format(first);
    final pad = _week ? 0 : first.weekday % 7;
    return _panel([
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('Month')),
              ButtonSegment(value: true, label: Text('Week')),
            ],
            selected: {_week},
            onSelectionChanged: (s) => setState(() => _week = s.single),
          ),
          TextButton(onPressed: () => _jump(today), child: const Text('Today')),
        ],
      ),
      Row(
        children: [
          IconButton(
            tooltip: 'Previous period',
            onPressed: () => _move(-1),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: TextButton(
              onPressed: _pickMonth,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      caption,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  const Icon(Icons.expand_more, size: 20),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Next period',
            onPressed: () => _move(1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
      Row(
        children: [
          for (final day in ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'])
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  day,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ),
        ],
      ),
      Column(
        spacing: 4,
        children: [
          for (var offset = 0; offset < pad + count; offset += 7)
            Row(
              spacing: 4,
              children: [
                for (var i = offset - pad; i < offset - pad + 7; i++)
                  Expanded(
                    child: i < 0 || i >= count
                        ? const SizedBox.shrink()
                        : _cell(index, start.add(Duration(days: i)), today),
                  ),
              ],
            ),
        ],
      ),
      Wrap(
        spacing: 10,
        runSpacing: 5,
        children: [
          Text(
            'Reserved / limit',
            style: Theme.of(context).textTheme.labelSmall,
          ),
          for (final (label, tone) in [
            ('Full', Colors.red),
            ('Hold', Colors.orange),
            ('Inquiry', Colors.blue),
            ('Blocked', Colors.grey),
          ])
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Icon(Icons.circle, size: 9, color: tone),
                Text(label, style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
        ],
      ),
    ], padding: const EdgeInsets.all(10));
  }

  Widget _cell(StudioCalendarIndex index, DateTime date, DateTime today) {
    final d = index.day(date);
    final selected = _selected == date;
    final count = '${d.reserved.length}/${index.limit}';
    final label = d.block != null ? 'Blocked' : count;
    final tone = d.block != null
        ? Colors.grey
        : d.held
            ? Colors.orange
            : d.available == 0
                ? Colors.red
                : businessAccent(context);
    final ink = selected ? Colors.white : null;
    return Semantics(
      button: true,
      selected: selected,
      label: '${_dayLabel(date)}, $label, ${d.inquiries.length} inquiries',
      onTap: () => setState(() => _selected = date),
      excludeSemantics: true,
      child: Material(
        color: selected
            ? businessActionGreen
            : tone.withValues(alpha: date.isBefore(today) ? .03 : .09),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: date == today || d.available == 0
              ? BorderSide(
                  color: selected ? businessActionGreen : tone,
                  width: 1.4,
                )
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('photo-day-${_ymd(date)}'),
          onTap: () => setState(() => _selected = date),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
            child: Column(
              children: [
                Text(
                  '${date.day}',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: ink,
                    fontSize: 13,
                  ),
                ),
                SizedBox(
                  height: 16,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color:
                            ink ?? (d.available == 0 || d.held ? tone : null),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: 6,
                  child: d.inquiries.isEmpty
                      ? null
                      : const Icon(Icons.circle, size: 6, color: Colors.blue),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
