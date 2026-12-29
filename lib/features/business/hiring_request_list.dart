part of 'hiring_requests_screen.dart';

final hiringRequestsProvider = FutureProvider.autoDispose
    .family<List<HiringRequestSummary>, String?>((ref, businessId) async {
  final rows = await ref
      .watch(matchingRepositoryProvider)
      .listRequests(businessId: businessId);
  return rows.map(HiringRequestSummary.new).toList();
}, retry: (_, __) => null);

DateTime? _localTime(Object? iso) => DateTime.tryParse('$iso')?.toLocal();

class HiringRequestSummary {
  HiringRequestSummary(this.data)
      : created = _localTime(data['createdAt']),
        deadline = _localTime(data['deadlineAt']),
        completed = _localTime(data['completedAt'] ?? data['deliveredAt']),
        clockOffset =
            _localTime(data['serverNow'])?.difference(DateTime.now()) ??
                Duration.zero;

  final Map<String, dynamic> data;
  final DateTime? created, deadline, completed;
  final Duration clockOffset;
  String get id => data['id'].toString();
  String get status =>
      (data['collectionStatus'] ?? data['status'] ?? '').toString();
  bool get collecting => status == 'COLLECTING';
  bool get settled =>
      status == 'COINS_RETURNED' ||
      status == 'DELIVERED' ||
      (status == 'CLOSED' && completed != null);
}

enum _PeriodTab { all, recent, old }

class HiringRequestsScreen extends ConsumerStatefulWidget {
  const HiringRequestsScreen(
      {super.key, this.businessId, this.now = DateTime.now});

  final String? businessId;
  final DateTime Function() now;

  @override
  ConsumerState<HiringRequestsScreen> createState() =>
      _HiringRequestsScreenState();
}

class _HiringRequestsScreenState extends ConsumerState<HiringRequestsScreen> {
  _PeriodTab _tab = _PeriodTab.all;
  ApplicationDateFilter _filter = const ApplicationDateFilter();
  Timer? _tick;
  late final AppLifecycleListener _lifecycle;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _reload);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _tick?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _reload() {
    if (mounted) ref.invalidate(hiringRequestsProvider(widget.businessId));
  }

  // Only update the local clock between events. A request reaching its cutoff
  // needs a fresh server receipt even when the socket has disconnected.
  void _schedule(List<HiringRequestSummary> rows, DateTime now, bool loading) {
    _tick?.cancel();
    var delay = DateTime(now.year, now.month, now.day + 1).difference(now);
    var reconcile = false;
    for (final request in rows) {
      final deadline = request.deadline;
      if (!request.collecting || deadline == null) continue;
      final left = deadline.difference(now);
      if (left <= Duration.zero && loading) continue;
      final next = left <= Duration.zero
          ? const Duration(seconds: 15)
          : Duration(
              microseconds:
                  (left.inMicroseconds - 1) % Duration.microsecondsPerMinute +
                      1);
      if (next < delay || (next == delay && left <= next)) {
        reconcile = left <= next;
        delay = next;
      }
    }
    _tick = Timer(delay, () {
      if (reconcile) _reload();
      setState(() {});
    });
  }

  Future<void> _chooseDate(BuildContext context, DateTime today,
      List<HiringRequestSummary> requests) async {
    final first = requests.fold(
        DateTime(today.year, today.month - 3),
        (day, entry) => entry.created?.isBefore(day) == true
            ? DateUtils.dateOnly(entry.created!)
            : day);
    final selection = await _filter.choose(context, today, firstDate: first);
    if (!mounted || selection == null) return;
    setState(() {
      _filter = selection;
      final range = selection.range(today);
      if (range == null ||
          (_tab == _PeriodTab.recent && range.end.isBefore(today)) ||
          (_tab == _PeriodTab.old && !range.start.isBefore(today))) {
        _tab = _PeriodTab.all;
      }
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Widget _filters(BuildContext context, VoidCallback filter, int total,
      int recent, int old, bool hasError) {
    final gx = context.gx;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const _TrackBanner(),
      const SizedBox(height: 14),
      Row(children: [
        for (final (tab, label, count) in [
          (_PeriodTab.all, 'All', total),
          (_PeriodTab.recent, 'Recent', recent),
          (_PeriodTab.old, 'Old', old),
        ]) ...[
          if (tab != _PeriodTab.all) const SizedBox(width: 6),
          Expanded(
              child: Semantics(
            selected: _tab == tab,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 40),
                backgroundColor: _tab == tab ? businessActionGreen : gx.card,
                foregroundColor: _tab == tab ? Colors.white : gx.ink,
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 8),
                side: BorderSide(
                    color: _tab == tab ? businessActionGreen : gx.border),
                shape: const StadiumBorder(),
                textStyle: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              onPressed: () => setState(() => _tab = tab),
              child: Text('$label ($count)', textAlign: TextAlign.center),
            ),
          )),
        ],
      ]),
      const SizedBox(height: 6),
      OutlinedButton(
        onPressed: filter,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          foregroundColor: gx.ink,
          side: BorderSide(color: gx.border),
        ),
        child: Row(children: [
          const Icon(Icons.calendar_today_outlined, size: 20),
          const SizedBox(width: 10),
          Expanded(
              child: Text(_filter.isActive ? _filter.label : 'Filter by Date',
                  style: const TextStyle(fontWeight: FontWeight.w700))),
          const Icon(Icons.chevron_right_rounded),
        ]),
      ),
      const SizedBox(height: 6),
      if (hasError)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(total == 0
              ? 'Could not load requests.'
              : 'Could not refresh requests. Showing saved results.'),
          trailing: TextButton(onPressed: _reload, child: const Text('Retry')),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final result = ref.watch(hiringRequestsProvider(widget.businessId));
    final rows = result.value ?? const <HiringRequestSummary>[];
    final now = widget
        .now()
        .toLocal()
        .add(rows.firstOrNull?.clockOffset ?? Duration.zero);
    final today = DateUtils.dateOnly(now);
    final range = _filter.range(today);
    _schedule(rows, now, result.isLoading);
    final visible = <HiringRequestSummary>[];
    var recent = 0, old = 0, total = 0;
    for (final request in rows) {
      final date =
          request.created == null ? null : DateUtils.dateOnly(request.created!);
      if (range != null &&
          (date == null ||
              date.isBefore(range.start) ||
              date.isAfter(range.end))) {
        continue;
      }
      total++;
      final isToday = DateUtils.isSameDay(date, today);
      final isOld = date != null && date.isBefore(today);
      if (isToday) recent++;
      if (isOld) old++;
      if (_tab == _PeriodTab.all ||
          (_tab == _PeriodTab.recent && isToday) ||
          (_tab == _PeriodTab.old && isOld)) {
        visible.add(request);
      }
    }

    return BusinessWorkspace(builder: (context) {
      final gx = context.gx;
      void filter() => _chooseDate(context, today, rows);
      return Scaffold(
        backgroundColor: gx.card,
        appBar: AppBar(
          centerTitle: true,
          titleSpacing: 0,
          leading: const BackButton(),
          title: const FittedBox(child: Text('Hiring Requests')),
          actions: [
            IconButton(
              tooltip: 'Pending payments',
              icon: const Icon(Icons.receipt_long_outlined),
              onPressed: () async {
                await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => BusinessWorkspace(
                          builder: (_) => const PendingPaymentsScreen()),
                    ));
                _reload();
              },
            ),
            IconButton(
                tooltip: 'Filter by Date',
                icon: const Icon(Icons.calendar_month_outlined),
                onPressed: filter),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: RefreshIndicator(
                onRefresh: () async {
                  try {
                    _reload();
                    await ref
                        .read(hiringRequestsProvider(widget.businessId).future);
                  } catch (_) {
                    // The provider exposes the error and retry action above the list.
                  }
                },
                child: ListView.builder(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
                  itemCount: 1 + (visible.isEmpty ? 1 : visible.length),
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return _filters(
                          context, filter, total, recent, old, result.hasError);
                    }
                    if (visible.isEmpty) {
                      if (result.isLoading) {
                        return const Padding(
                            padding: EdgeInsets.all(40),
                            child: Center(child: CircularProgressIndicator()));
                      }
                      if (result.hasError) return const SizedBox.shrink();
                      return GxEmptyState(
                        icon: Icons.work_outline,
                        title: rows.isEmpty
                            ? 'No hiring requests'
                            : 'No matching requests',
                        message: rows.isEmpty
                            ? 'Start a hiring request in Hire Employee.'
                            : 'Choose another tab or date range.',
                        accent: businessAccent(context),
                      );
                    }
                    final request = visible[index - 1];
                    return _RequestCard(
                      key: ValueKey(request.id),
                      request: request,
                      now: now,
                      onTap: () async {
                        await Navigator.push(
                            context,
                            ModuleRoute.hireService(
                              builder: (_) => HiringRequestDetailScreen(
                                  requestId: request.id, now: widget.now),
                            ));
                        _reload();
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _TrackBanner extends StatelessWidget {
  const _TrackBanner();

  @override
  Widget build(BuildContext context) {
    final green = businessAccent(context);
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: RadialGradient(
          center: const Alignment(1.28, 2.5),
          radius: 1.5,
          colors: [
            Color.alphaBlend(green.withValues(alpha: .1), context.gx.card2),
            context.gx.card2,
            context.gx.card2
          ],
          stops: const [.8, .81, 1],
        ),
      ),
      child: Row(children: [
        Icon(Icons.assignment_outlined, color: green, size: 38),
        const SizedBox(width: 12),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Track your hiring',
              style: TextStyle(
                  color: green, fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 3),
          Text('Review requests, interested candidates and coin returns.',
              style: TextStyle(color: context.gx.ink, height: 1.3)),
        ])),
      ]),
    );
  }
}

String _timeLeft(Duration remaining) {
  final total =
      (remaining.inMilliseconds / Duration.millisecondsPerMinute).ceil();
  if (total < 1) return 'less than a minute';
  final hours = total ~/ 60;
  final minutes = total % 60;
  return [
    if (hours > 0) '$hours hour${hours == 1 ? '' : 's'}',
    if (minutes > 0) '$minutes minute${minutes == 1 ? '' : 's'}',
  ].join(' ');
}

class _RequestCard extends StatelessWidget {
  const _RequestCard(
      {super.key,
      required this.request,
      required this.now,
      required this.onTap});

  final HiringRequestSummary request;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final data = request.data;
    final green = businessAccent(context);
    final accent = request.settled ? context.gxInfoInk : green;
    final label = switch (request.status) {
      _ when request.settled => 'COINS RETURNED',
      'COLLECTING' when request.deadline?.isAfter(now) == false => 'FINALISING',
      final status => status.replaceAll('_', ' '),
    };
    final radius = BorderRadius.circular(17);
    final terms = data['hiringTerms'] as Map?;
    final mode = workModesLabel(data);
    final schedules = readWorkSchedules(terms ?? data);
    final coins = NumberFormat('0.##');
    final reserved =
        num.tryParse('${data['hiringCoinsReserved'] ?? data['feeAmount']}');
    final returned = num.tryParse('${data['hiringCoinsReturned']}');
    final used = num.tryParse('${data['hiringCoinsUsed']}') ??
        (reserved != null && returned != null ? reserved - returned : null);
    String amount(num? value) => value == null ? '—' : coins.format(value);
    final metrics = [
      (
        Icons.people_outline_rounded,
        '${data['interestedCount'] ?? 0}',
        'Interested'
      ),
      (
        Icons.track_changes_rounded,
        '${data['targetInterested'] ?? data['candidatePackage'] ?? '—'}',
        'Target'
      ),
      if (request.settled) ...[
        (Icons.toll_outlined, amount(used), 'Coins Used'),
        (Icons.undo_rounded, amount(returned), 'Coins Returned'),
      ] else if (request.collecting)
        (Icons.toll_outlined, amount(reserved), 'Coins Reserved'),
    ];
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
          color: accent.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(18)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(
            request.settled
                ? Icons.check_circle_rounded
                : Icons.access_time_rounded,
            color: accent,
            size: 15),
        const SizedBox(width: 4),
        Flexible(
            child: Text(label,
                style: TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w800, color: accent))),
      ]),
    );
    final title = Text('${data['jobType'] ?? ''}',
        style: TextStyle(
            fontSize: 17, fontWeight: FontWeight.w800, color: context.gx.ink));
    Widget arrangement(IconData icon, String label) =>
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: green),
          const SizedBox(width: 4),
          Flexible(
              child: Text(label,
                  style: TextStyle(
                      color: context.gx.ink,
                      fontSize: 12,
                      fontWeight: FontWeight.w500))),
        ]);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: context.gx.card,
        shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(color: accent.withValues(alpha: .45))),
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      decoration: BoxDecoration(
                          color: accent.withValues(alpha: .11),
                          borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.all(9),
                      child: Icon(Icons.work_outline_rounded,
                          color: green, size: 25),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          LayoutBuilder(builder: (context, constraints) {
                            if (constraints.maxWidth <
                                245 *
                                    MediaQuery.textScalerOf(context).scale(1)) {
                              return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    title,
                                    const SizedBox(height: 4),
                                    chip
                                  ]);
                            }
                            return Row(children: [
                              Expanded(child: title),
                              const SizedBox(width: 5),
                              chip
                            ]);
                          }),
                          if (mode != null || schedules.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Wrap(spacing: 10, runSpacing: 4, children: [
                              if (mode != null)
                                arrangement(Icons.location_on_outlined, mode),
                              for (final code in schedules)
                                arrangement(
                                    switch (code) {
                                      'DAY' => Icons.wb_sunny_outlined,
                                      'SHIFT' => Icons.sync_rounded,
                                      _ => Icons.nightlight_outlined,
                                    },
                                    workScheduleLabels[code]!),
                            ]),
                          ],
                        ])),
                  ]),
                  Divider(height: 24, color: context.gx.border),
                  _hiringMetrics(context, metrics),
                  if (request.collecting || request.settled) ...[
                    const SizedBox(height: 13),
                    _CollectionTime(request: request, now: now),
                  ],
                ]),
          ),
        ),
      ),
    );
  }
}

class _CollectionTime extends StatelessWidget {
  const _CollectionTime({required this.request, required this.now});

  final HiringRequestSummary request;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final collecting = request.collecting;
    final time = collecting ? request.deadline : request.completed;
    final stamp = time == null
        ? null
        : DateFormat(
                time.year == now.year ? 'd MMM, h:mm a' : 'd MMM y, h:mm a')
            .format(time);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = collecting
        ? (dark ? const Color(0xFFFFCA70) : const Color(0xFF8B5000))
        : context.gxInfoInk;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
          color: collecting && !dark
              ? const Color(0xFFFFF6D8)
              : color.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        Icon(
            collecting
                ? Icons.access_time_rounded
                : Icons.event_available_outlined,
            color: color,
            size: 22),
        const SizedBox(width: 9),
        Expanded(
            child: DefaultTextStyle.merge(
          style: TextStyle(color: context.gx.ink, fontSize: 13, height: 1.35),
          child: collecting
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                      time == null
                          ? 'Collecting candidates'
                          : time.isAfter(now)
                              ? 'Collection ends in: ${_timeLeft(time.difference(now))}'
                              : 'Collection ended. Updating coin totals…',
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  if (stamp != null) Text('(by $stamp)'),
                ])
              : Text(
                  stamp == null
                      ? 'Collection completed'
                      : 'Collection completed on: $stamp',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
        )),
      ]),
    );
  }
}

Widget _hiringMetrics(
    BuildContext context, List<(IconData, String, String)> metrics) {
  final green = businessAccent(context);
  return LayoutBuilder(builder: (context, bounds) {
    final width = bounds.maxWidth / MediaQuery.textScalerOf(context).scale(1);
    final columns =
        width >= metrics.length * 74 ? metrics.length : (width >= 156 ? 2 : 1);
    return Wrap(runSpacing: 12, children: [
      for (final (i, metric) in metrics.indexed)
        Container(
          width: bounds.maxWidth / columns,
          padding: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
              border: i % columns == 0
                  ? null
                  : Border(left: BorderSide(color: context.gx.border))),
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(metric.$1, size: 20, color: green),
              const SizedBox(width: 5),
              Flexible(
                  child: Text(metric.$2,
                      style: TextStyle(
                          color: context.gx.ink,
                          fontSize: 17,
                          fontWeight: FontWeight.w800))),
            ]),
            const SizedBox(height: 3),
            Text(metric.$3,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: context.gx.ink)),
          ]),
        ),
    ]);
  });
}
