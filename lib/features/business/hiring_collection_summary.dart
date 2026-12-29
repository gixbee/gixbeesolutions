part of 'hiring_requests_screen.dart';

class _HiringCollectionSummary extends StatelessWidget {
  const _HiringCollectionSummary({required this.request, required this.now});
  final HiringRequestSummary request;
  final DateTime now;

  String _amount(Object? value) {
    final n = num.tryParse('$value');
    return n == null ? '—' : NumberFormat('0.##').format(n);
  }

  String _date(DateTime value) =>
      DateFormat('d MMM yyyy, h:mm a').format(value);

  @override
  Widget build(BuildContext context) {
    final data = request.data;
    final gx = context.gx;
    final green = businessAccent(context);
    final blue = context.gxInfoInk;
    final mode = workModesLabel(data);
    final schedules = readWorkSchedules(data['hiringTerms'] as Map? ?? data);
    final salary = formatOfferSalary(data).replaceAllMapped(
        RegExp(r'₹(\d+)'),
        (m) =>
            '₹${NumberFormat.decimalPattern('en_IN').format(int.parse(m[1]!))}');
    final interested = (data['interestedCount'] as num?)?.toInt() ?? 0;
    final target =
        (data['targetInterested'] ?? data['candidatePackage']) as num?;
    final settled = request.settled;
    final remaining = request.deadline?.difference(now);
    final finalising =
        request.collecting && remaining != null && remaining <= Duration.zero;
    final label = settled
        ? 'COINS RETURNED'
        : finalising
            ? 'Finalising collection'
            : request.collecting
                ? 'Collecting Responses'
                : request.status.replaceAll('_', ' ');
    final returned = data['hiringCoinsReturned'] as num?;
    final used = data['hiringCoinsUsed'] as num?;
    final reserved = data['hiringCoinsReserved'] as num?;
    final refundable = data['hiringCoinsRefundable'] as num? ??
        (reserved != null && used != null ? reserved - used : null);
    final created = request.created;
    final completed = request.completed;

    Widget detail(IconData icon, String text) =>
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: green, size: 16),
          const SizedBox(width: 4),
          Flexible(
              child: Text(text,
                  style: TextStyle(
                      color: gx.ink,
                      fontWeight: FontWeight.w600,
                      fontSize: 13))),
        ]);
    Widget notice(IconData icon, Color color, Widget content) => Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
              color: color.withValues(alpha: .09),
              borderRadius: BorderRadius.circular(15)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: color, size: 25),
            const SizedBox(width: 10),
            Expanded(child: content)
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        decoration: BoxDecoration(
            border: Border.all(color: gx.border),
            borderRadius: BorderRadius.circular(17)),
        clipBehavior: Clip.antiAlias,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ColoredBox(
            color: green.withValues(alpha: .07),
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                    color: green.withValues(alpha: .12),
                                    borderRadius: BorderRadius.circular(9)),
                                child: Icon(Icons.work_outline_rounded,
                                    color: green, size: 21)),
                            const SizedBox(width: 7),
                            Flexible(
                                child: Text('${data['jobType'] ?? ''}',
                                    style: TextStyle(
                                        fontSize: 17,
                                        color: gx.ink,
                                        fontWeight: FontWeight.w800))),
                          ]),
                          Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 5),
                              decoration: BoxDecoration(
                                  color: blue.withValues(alpha: .12),
                                  borderRadius: BorderRadius.circular(20)),
                              child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                        settled
                                            ? Icons.check_circle
                                            : Icons.schedule,
                                        color: blue,
                                        size: 15),
                                    const SizedBox(width: 4),
                                    Flexible(
                                        child: Text(label,
                                            style: TextStyle(
                                                color: blue,
                                                fontWeight: FontWeight.w800,
                                                fontSize: 11.5))),
                                  ])),
                        ]),
                    const SizedBox(height: 8),
                    Wrap(spacing: 10, runSpacing: 5, children: [
                      if (mode != null)
                        detail(Icons.location_on_outlined, mode),
                      for (final code in schedules)
                        detail(
                            switch (code) {
                              'DAY' => Icons.wb_sunny_outlined,
                              'SHIFT' => Icons.sync_rounded,
                              _ => Icons.nightlight_outlined,
                            },
                            schedules.length > 1
                                ? JobProfileInfo.scheduleNames[code]!
                                : workScheduleLabels[code]!),
                      if (salary.isNotEmpty)
                        Text(salary,
                            style: TextStyle(
                                color: green, fontWeight: FontWeight.bold)),
                    ]),
                  ]),
            ),
          ),
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
              child: _hiringMetrics(context, [
                (Icons.people_outline_rounded, '$interested', 'Interested'),
                (Icons.track_changes_rounded, _amount(target), 'Target'),
                (Icons.toll_outlined, _amount(used), 'Coins Used'),
                if (settled)
                  (Icons.undo_rounded, _amount(returned), 'Coins Returned')
                else if (request.collecting)
                  (Icons.undo_rounded, _amount(refundable), 'Coins Refundable'),
              ])),
          if (settled) ...[
            Divider(height: 1, color: gx.border),
            Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(spacing: 14, runSpacing: 5, children: [
                  if (created != null)
                    detail(Icons.calendar_today_outlined,
                        'Requested on ${_date(created)}'),
                  if (completed != null)
                    detail(Icons.event_available_outlined,
                        'Completed on ${_date(completed)}'),
                  if (created != null &&
                      completed != null &&
                      completed.isAfter(created))
                    detail(Icons.schedule,
                        'Collection period: ${_timeLeft(completed.difference(created))}'),
                ])),
          ]
        ]),
      ),
      if (request.collecting) ...[
        Container(
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: blue.withValues(alpha: .09),
              borderRadius: BorderRadius.circular(16)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.schedule_rounded, color: blue, size: 25),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(
                      finalising
                          ? 'Confirming the coin return…'
                          : 'Collecting candidate responses…',
                      style: TextStyle(
                          color: gx.ink,
                          fontWeight: FontWeight.w800,
                          fontSize: 15))),
            ]),
            const SizedBox(height: 9),
            SizedBox(
                width: double.infinity,
                child: Wrap(
                    spacing: 8,
                    runSpacing: 5,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (target != null && target > 0)
                        Text('$interested of ${_amount(target)} responses',
                            style: TextStyle(
                                color: gx.ink, fontWeight: FontWeight.bold)),
                      if (remaining != null && !finalising)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                              color: gx.card,
                              borderRadius: BorderRadius.circular(18)),
                          child: Text('${_timeLeft(remaining)} left',
                              style: TextStyle(
                                  color: blue,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800)),
                        ),
                    ])),
            if (target != null && target > 0) ...[
              const SizedBox(height: 6),
              LinearProgressIndicator(
                  value: (interested / target).clamp(0.0, 1.0),
                  minHeight: 10,
                  color: green,
                  backgroundColor: gx.border,
                  borderRadius: BorderRadius.circular(12)),
            ],
          ]),
        ),
        if (interested > 0 && !finalising)
          notice(
              Icons.info_outline,
              blue,
              const Text(
                  'After 24 hours, unused coins will be automatically returned to your balance.')),
      ] else if (settled && returned != null)
        notice(
            Icons.toll_outlined,
            green,
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_amount(returned)} Hiring Coins Returned',
                  style: TextStyle(
                      color: green, fontWeight: FontWeight.w800, fontSize: 17)),
              const SizedBox(height: 4),
              Text(returned > 0
                  ? 'Unused coins were automatically returned to your balance. You can use these coins towards your next Hire Employee fee.'
                  : 'All reserved coins were used for candidate responses.'),
            ])),
    ]);
  }
}

class _NoResponses extends StatelessWidget {
  const _NoResponses();

  @override
  Widget build(BuildContext context) {
    final green = businessAccent(context);
    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 30),
        child: Column(children: [
          CircleAvatar(
              radius: 46,
              backgroundColor: green.withValues(alpha: .10),
              child: Icon(Icons.groups_outlined, size: 62, color: green)),
          const SizedBox(height: 18),
          Text('No interested candidates yet',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 19,
                  color: context.gx.ink,
                  fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(
              'Your job is live and we’re collecting candidate responses. Suitable candidates will appear here soon.',
              textAlign: TextAlign.center,
              style: TextStyle(color: context.gxMutedInk, fontSize: 15)),
        ]));
  }
}
