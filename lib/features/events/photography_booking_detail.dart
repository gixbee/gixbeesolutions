part of 'photography_dashboard.dart';

class _BookingDetail extends ConsumerStatefulWidget {
  const _BookingDetail(this.business, this.id, this.offline);
  final Business business;
  final String id;
  final bool offline;
  @override
  ConsumerState<_BookingDetail> createState() => _BookingDetailState();
}

class _BookingDetailState extends ConsumerState<_BookingDetail> {
  bool _busy = false;
  Future<List<StudioRow>>? _audit;
  Future<void> _dial(String phone) async {
    try {
      final number = phone.replaceAll(RegExp(r'[ ()-]'), '');
      if (await launchUrl(Uri(scheme: 'tel', path: number))) return;
    } catch (_) {
      // Desktop and tablet installs may not have a dialler.
    }
    if (mounted) {
      showGxSnack(context, 'No phone app is available on this device.');
    }
  }

  Future<void> _save(
    Business b,
    Future<void> Function(EventsRepository) save,
    String message,
  ) async {
    if (_busy || !mounted) return;
    setState(() => _busy = true);
    try {
      await save(ref.read(eventsRepositoryProvider));
      if (mounted) showGxSnack(context, message);
    } catch (e) {
      if (mounted) showGxSnack(context, eventError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _audit = null;
        });
        ref.invalidate(_studioProvider(b));
      }
    }
  }

  Future<bool> _confirm(String title, String body, String button) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(button),
          ),
        ],
      ),
    );
    return mounted && ok == true;
  }

  Future<void> _act(
    Business b,
    StudioBooking r,
    String action,
    String message, [
    StudioRow fields = const {},
  ]) =>
      _save(
        b,
        (repo) => repo.studioBookingAction(b.id, r.id, {
          'action': action,
          'revision': r.details['revision'],
          ...fields,
        }),
        message,
      );

  Future<void> _payment(
    Business b,
    StudioBooking r, {
    bool refund = false,
  }) async {
    final fields = await showDialog<StudioRow>(
      context: context,
      builder: (_) => _PaymentEntry(refund ? r.refundable : r.due, refund),
    );
    if (fields != null) {
      await _act(
        b,
        r,
        refund ? 'refund' : 'receipt',
        refund ? 'Refund recorded' : 'Payment recorded',
        fields,
      );
    }
  }

  Future<void> _delivery(Business b, StudioBooking r) async {
    final fields = await showDialog<StudioRow>(
      context: context,
      builder: (_) => _DeliveryEntry(r),
    );
    if (fields != null) {
      await _act(b, r, 'delivery', 'Delivery updated', fields);
    }
  }

  Future<void> _quote(Business b, StudioBooking r) async {
    final result = await composeEventQuote(
      context,
      'PHOTOGRAPHY',
      r.row['serviceRequest'] as Map?,
    );
    if (result != null) {
      await _save(
        b,
        (repo) => repo.offer(r.id, {
          ...result,
          'businessId': b.id,
          'serviceType': 'PHOTOGRAPHY',
        }),
        'Quote sent',
      );
    }
  }

  Future<void> _decline(Business b, StudioBooking r) async {
    final quoted = r.state == 'quoted';
    final label = quoted ? 'Withdraw quote' : 'Decline request';
    if (!await _confirm(
      '$label?',
      quoted
          ? 'The customer will no longer be able to accept this quote.'
          : 'This will close the photography request for ${r.client}.',
      label,
    )) {
      return;
    }
    await _save(
      b,
      (repo) => quoted
          ? repo.action(r.quote['id'], 'decline', {
              'updatedAt': r.quote['updatedAt'],
            })
          : repo.declineStudioRequest(b.id, r.id),
      quoted ? 'Quote withdrawn' : 'Request declined',
    );
  }

  Widget _primary(String label, VoidCallback fn) => FilledButton(
        onPressed: _busy ? null : fn,
        child: Text(label, textAlign: TextAlign.center),
      );
  Widget _secondary(String label, VoidCallback fn) => OutlinedButton(
        onPressed: _busy ? null : fn,
        child: Text(label, textAlign: TextAlign.center),
      );

  Widget _history(Business b, StudioBooking r) => ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('Activity log', style: _title),
        onExpansionChanged: (open) {
          if (open && r.offline && _audit == null) {
            setState(
              () => _audit = ref
                  .read(eventsRepositoryProvider)
                  .calendarBookingHistory(b.id, r.id),
            );
          }
        },
        children: [
          if (r.offline)
            FutureBuilder<List<StudioRow>>(
              future: _audit,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: () => setState(
                      () => _audit = ref
                          .read(eventsRepositoryProvider)
                          .calendarBookingHistory(b.id, r.id),
                    ),
                    child: const Text('Retry history'),
                  );
                }
                if (!snapshot.hasData) {
                  return const LinearProgressIndicator();
                }
                return Column(
                  children: [
                    for (final item in snapshot.data!)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${item['action']}'.replaceAll('_', ' ')),
                        subtitle: Text(
                          [
                            if (item['actorName'] != null) item['actorName'],
                            if (studioTime(item['createdAt']) case final t?)
                              _date(t),
                          ].join(' · '),
                        ),
                      ),
                  ],
                );
              },
            )
          else
            for (final e in _events(r))
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(e.label),
                subtitle: Text(_date(e.time)),
              ),
          SelectableText('Booking ID: ${r.id}'),
        ],
      );

  @override
  Widget build(BuildContext context) => _StudioView(widget.business, (
        context,
        data,
      ) {
        final b = data.business;
        final r = data.bookings
            .where((r) => r.id == widget.id && r.offline == widget.offline)
            .firstOrNull;
        if (r == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Booking details')),
            body: Center(
              child: data.calendarError != null && widget.offline
                  ? _CalendarWarning(() => ref.invalidate(_studioProvider(b)))
                  : const Text('This booking is no longer available.'),
            ),
          );
        }
        final delivery = r.details['delivery'] as Map? ?? const {};
        final request = r.row['serviceRequest'] as Map? ?? const {};
        final selected = {
          if (r.details['offerId'] != null) r.details['offerId'],
          ...?(request['itemIds'] as List?),
        };
        // A sent enquiry retains its original offer even if the catalogue changes.
        final snapshot = (request['items'] as List? ?? const [])
            .whereType<Map>()
            .map((x) => x['item'])
            .whereType<Map>();
        final items = snapshot.isNotEmpty
            ? snapshot
            : data.items.where((i) => selected.contains(i['id']));
        final canQuote = r.state == 'request' || r.state == 'quoted';
        final canEdit = r.offline && !r.closed && !r.legacy;
        final canCancel = r.offline && !r.closed;
        return Scaffold(
          appBar: AppBar(
            title: Text(canQuote ? 'Request details' : 'Booking details'),
          ),
          body: SafeArea(
            child: RefreshIndicator(
              onRefresh: () => _reloadStudio(ref, b),
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                child: Column(
                  spacing: 12,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_busy) const LinearProgressIndicator(),
                    _Panel([
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          _Pill(r.offline ? 'Offline' : 'Online'),
                          _Pill(r.label,
                              alert: r.hold || canQuote || r.task != null),
                        ],
                      ),
                      Text(
                        r.title,
                        style: Theme.of(
                          context,
                        )
                            .textTheme
                            .titleLarge
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      _Info(Icons.person_outline, r.client),
                      if (r.phone.isNotEmpty)
                        Row(
                          children: [
                            Expanded(child: SelectableText(r.phone)),
                            if (RegExp(r'^[+0-9 ()-]{7,20}$').hasMatch(r.phone))
                              TextButton.icon(
                                onPressed: () => _dial(r.phone),
                                icon: const Icon(Icons.phone_outlined),
                                label: const Text('Call'),
                              ),
                          ],
                        ),
                      if (r.venue.isNotEmpty)
                        _Info(Icons.place_outlined, r.venue),
                      const Divider(),
                      Text(
                        r.sessions.length > 1
                            ? 'Shoot schedule · ${r.sessions.length} sessions'
                            : 'Shoot schedule',
                        style: _title,
                      ),
                      for (final s in r.sessions)
                        _Info(
                          Icons.calendar_today_outlined,
                          '${r.sessions.length > 1 ? '${s.title}\n' : ''}${_schedule(s)}',
                        ),
                      if (r.details['teamLead']?.toString().isNotEmpty == true)
                        _Info(
                          Icons.groups_outlined,
                          'Team lead · ${r.details['teamLead']}',
                        ),
                      if (canEdit)
                        _secondary(
                          'Edit booking',
                          () => _visit(
                            context,
                            ref,
                            b,
                            _calendar(b,
                                initialView: 'offline', booking: r.row),
                          ),
                        ),
                    ]),
                    if (items.isNotEmpty ||
                        r.notes.isNotEmpty ||
                        r.quote['notes'] != null ||
                        request['customization'] is Map)
                      _Panel([
                        const Text('Booking notes', style: _title),
                        for (final i in items)
                          _Info(
                            Icons.camera_alt_outlined,
                            i['title'] ?? i['name'] ?? 'Photography',
                          ),
                        if (r.notes.isNotEmpty) Text(r.notes),
                        if (r.quote['notes'] != null)
                          Text('Quote · ${r.quote['notes']}'),
                        if (request['customization'] case final Map choices)
                          for (final e in choices.entries)
                            if (e.value is String &&
                                e.value.toString().isNotEmpty)
                              Text('${e.key} · ${e.value}'),
                      ]),
                    if (canQuote)
                      _Panel([
                        Text(
                          r.state == 'quoted'
                              ? 'Awaiting customer'
                              : 'New customer request',
                          style: _title,
                        ),
                        if (r.until != null)
                          Text('Quote expires ${_date(r.until!)}'),
                        const _Info(
                          Icons.info_outline,
                          'Sending a quote does not reserve the date.',
                        ),
                        _primary(
                          r.state == 'quoted'
                              ? 'Revise quote'
                              : 'Prepare quote',
                          () => _quote(b, r),
                        ),
                        _secondary(
                          r.state == 'quoted'
                              ? 'Withdraw quote'
                              : 'Decline request',
                          () => _decline(b, r),
                        ),
                      ]),
                    if (r.hold)
                      _Panel([
                        const Text('Temporary reservation', style: _title),
                        Text(
                          'Reserved until ${_date(r.until!)}. These times will be released automatically if the hold expires.',
                        ),
                        _primary('Confirm booking', () async {
                          if (await _confirm(
                            'Confirm booking?',
                            'Keep all sessions reserved for ${r.client} after the hold ends.',
                            'Confirm',
                          )) {
                            await _act(b, r, 'confirm', 'Booking confirmed');
                          }
                        }),
                      ]),
                    if (r.total != null || r.paid > 0)
                      _Panel([
                        const Text('Payments', style: _title),
                        if (r.total != null)
                          _Info(
                            Icons.receipt_long_outlined,
                            'Total · ${_money(r.total!)}',
                          ),
                        _Info(
                          Icons.check_circle_outline,
                          'Received · ${_money(r.paid)}',
                        ),
                        if (r.active && r.total != null)
                          Text(
                            'Balance due · ${_money(r.due)}',
                            style: _title.copyWith(color: _green),
                          ),
                        if (r.refunded > 0)
                          Text('Refunded · ${_money(r.refunded)}'),
                        if (r.quote['refundPending'] == true)
                          Text(
                            'Refund to record · ${_money(r.quote['refundAmount'])}',
                          ),
                        if (r.reviewPayment)
                          const Text('A customer payment needs verification.'),
                        for (final (key, name) in [
                          ('receipts', 'Payment'),
                          ('refunds', 'Refund'),
                        ])
                          for (final e in (r.details[key] as List? ?? const [])
                              .whereType<Map>())
                            Text(
                              [
                                name,
                                _money(e['amount'] ?? 0),
                                e['method'],
                                if (e['reference'] != null) e['reference'],
                                if (studioTime(e['at'] ?? e['createdAt'])
                                    case final t?)
                                  _date(t),
                              ].join(' · '),
                              style: _small,
                            ),
                        if (canEdit && r.active && r.due > 0)
                          _primary('Record payment', () => _payment(b, r)),
                        if (r.refundable > 0)
                          _secondary(
                            'Record refund',
                            () => _payment(b, r, refund: true),
                          ),
                      ]),
                    if (r.offline &&
                        !r.legacy &&
                        (r.active || r.state == 'completed'))
                      _Panel([
                        const Text('Delivery', style: _title),
                        Text(_deliveryLabels[delivery['phase']] ?? 'Pending'),
                        if (delivery['due'] != null)
                          Text('Due · ${delivery['due']}'),
                        if (delivery['note'] != null) Text(delivery['note']),
                        if (canEdit)
                          _secondary(
                              r.past
                                  ? 'Update delivery'
                                  : delivery['due'] == null
                                      ? 'Set delivery date'
                                      : 'Edit delivery date',
                              () => _delivery(b, r)),
                        if (canEdit &&
                            r.past &&
                            r.delivered &&
                            r.total != null &&
                            r.due == 0)
                          _primary('Complete booking', () async {
                            if (await _confirm(
                              'Complete booking?',
                              'The work is delivered and the balance is settled. This moves the booking to history.',
                              'Complete',
                            )) {
                              await _act(b, r, 'complete', 'Booking completed');
                            }
                          }),
                      ]),
                    if (!r.offline && r.state != 'declined')
                      _Panel([
                        if (r.task != null) Text(r.task!, style: _title),
                        if (r.quote['milestones'] case final List rows)
                          for (final m in rows.whereType<Map>())
                            _Info(
                              Icons.task_alt,
                              '${m['label']} · ${m['completedAt'] != null ? 'Completed' : m['reportStatus'] ?? m['deliveryStatus'] ?? 'Pending'}',
                            ),
                        _primary(
                          canQuote
                              ? 'View request & discussion'
                              : 'Manage online booking',
                          () => _visit(
                            context,
                            ref,
                            b,
                            EventPlanDetailScreen(business: b, planId: r.id),
                          ),
                        ),
                      ]),
                    if (canCancel)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: Theme.of(context).colorScheme.error,
                        ),
                        onPressed: _busy
                            ? null
                            : () async {
                                if (await _confirm(
                                  'Cancel booking?',
                                  'All sessions will be released.${r.paid > 0 ? ' Record any refund separately after returning the money.' : ''}',
                                  'Cancel booking',
                                )) {
                                  await _save(
                                    b,
                                    (repo) =>
                                        repo.cancelCalendarBooking(b.id, r.id),
                                    'Booking cancelled',
                                  );
                                }
                              },
                        icon: const Icon(Icons.close),
                        label: const Text('Cancel booking'),
                      ),
                    _history(b, r),
                  ],
                ),
              ),
            ),
          ),
        );
      });
}

class _PaymentEntry extends StatefulWidget {
  const _PaymentEntry(this.limit, this.refund);
  final int limit;
  final bool refund;
  @override
  State<_PaymentEntry> createState() => _PaymentEntryState();
}

class _PaymentEntryState extends State<_PaymentEntry> {
  final _form = GlobalKey<FormState>();
  String _method = 'cash', _ref = '', _amount = '';
  @override
  Widget build(BuildContext context) {
    final title = widget.refund ? 'Record refund' : 'Record payment';
    return AlertDialog(
      scrollable: true,
      title: Text(title),
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Text(
              widget.refund
                  ? 'Record money you have already returned to the customer.'
                  : 'Record money you have already received from the customer.',
            ),
            TextFormField(
              decoration: InputDecoration(
                labelText: 'Amount (₹)',
                helperText: 'Up to ${_money(widget.limit)}',
              ),
              keyboardType: TextInputType.number,
              onChanged: (v) => _amount = v.trim(),
              validator: (v) {
                final n = int.tryParse(_amount);
                return n == null || n <= 0 || n > widget.limit
                    ? 'Enter a valid whole amount'
                    : null;
              },
            ),
            DropdownButtonFormField<String>(
              initialValue: _method,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Method'),
              items: [
                for (final e in const {
                  'cash': 'Cash',
                  'upi': 'UPI',
                  'bank': 'Bank transfer',
                  'card': 'Card',
                  'other': 'Other',
                }.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => _method = v ?? 'cash',
            ),
            TextFormField(
              decoration: const InputDecoration(
                labelText: 'Reference (optional)',
              ),
              maxLength: 100,
              onChanged: (v) => _ref = v.trim(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (_form.currentState!.validate()) {
              Navigator.pop(context, <String, dynamic>{
                'method': _method,
                'amount': int.parse(_amount),
                if (_ref.isNotEmpty) 'reference': _ref,
              });
            }
          },
          child: Text(title),
        ),
      ],
    );
  }
}

const _deliveryLabels = {
  'pending': 'Pending',
  'editing': 'Editing',
  'ready': 'Ready for delivery',
  'delivered': 'Delivered',
};

class _DeliveryEntry extends StatefulWidget {
  const _DeliveryEntry(this.booking);
  final StudioBooking booking;
  @override
  State<_DeliveryEntry> createState() => _DeliveryEntryState();
}

class _DeliveryEntryState extends State<_DeliveryEntry> {
  late final _delivery = widget.booking.details['delivery'] as Map? ?? const {};
  late String _phase = _delivery['phase'] ?? 'pending',
      _note = _delivery['note'] ?? '';
  late String? _due = _delivery['due'];
  Future<void> _datePicker() async {
    final start = DateUtils.dateOnly(widget.booking.sessions.last.end);
    final initial =
        DateTime.tryParse(_due ?? '') ?? DateUtils.dateOnly(studioNow());
    final date = await showGxCalendar(
      context,
      title: 'Delivery date',
      initialDate: initial.isBefore(start) ? start : initial,
      firstDate: start,
      lastDate: DateTime(start.year + 20),
    );
    if (date != null && mounted) {
      setState(() => _due = DateFormat('yyyy-MM-dd').format(date));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: const Text('Update delivery'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _phase,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Status'),
              items: [
                for (final e in _deliveryLabels.entries)
                  if (widget.booking.past ||
                      e.key == 'pending' ||
                      e.key == _phase)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) => _phase = v ?? 'pending',
            ),
            if (!widget.booking.past)
              const Text('Update progress after the last shoot.'),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _datePicker,
                    child: Text(_due ?? 'Set delivery date'),
                  ),
                ),
                if (_due != null)
                  IconButton(
                    tooltip: 'Clear date',
                    onPressed: () => setState(() => _due = null),
                    icon: const Icon(Icons.clear),
                  ),
              ],
            ),
            TextFormField(
              initialValue: _note,
              decoration: const InputDecoration(labelText: 'Delivery notes'),
              maxLength: 500,
              maxLines: 3,
              onChanged: (v) => _note = v.trim(),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, <String, dynamic>{
              'phase': _phase,
              'note': _note,
              if (_due != null) 'due': _due,
            }),
            child: const Text('Save'),
          ),
        ],
      );
}

typedef _Event = ({DateTime time, String label, StudioBooking booking});

Iterable<_Event> _events(StudioBooking r) sync* {
  final changes = <String, dynamic>{
    r.offline ? 'Booking added' : 'Request received': r.row['createdAt'],
    'Quote sent': r.quote['createdAt'],
    'Booking confirmed': r.quote['confirmedAt'],
    'Payment reported': r.quote['customerPaidAt'],
    'Payment verified': r.quote['vendorReceivedAt'],
    'Booking updated': r.quote['updatedAt'] ?? r.row['updatedAt'],
    'Refund sent': r.quote['vendorRefundSentAt'],
    'Delivery updated': r.details['delivery']?['updatedAt'],
    'Booking cancelled': r.row['cancelledAt'] ?? r.quote['cancelledAt'],
    'Booking completed': r.details['completedAt'] ?? r.quote['completedAt'],
  };
  for (final e in changes.entries) {
    if (e.key == 'Booking updated' &&
        (e.value == r.row['createdAt'] || e.value == r.row['cancelledAt'])) {
      continue;
    }
    if (studioTime(e.value) case final t?) {
      yield (time: t, label: e.key, booking: r);
    }
  }
  for (final list in ['receipts', 'refunds']) {
    for (final entry
        in (r.details[list] as List? ?? const []).whereType<Map>()) {
      if (studioTime(entry['at'] ?? entry['createdAt']) case final t?) {
        yield (
          time: t,
          label:
              '${list == 'receipts' ? 'Payment' : 'Refund'} recorded · ${_money(entry['amount'])}',
          booking: r,
        );
      }
    }
  }
}

class _StudioLog extends ConsumerWidget {
  const _StudioLog(this.business);
  final Business business;
  @override
  Widget build(BuildContext context, WidgetRef ref) => _StudioView(business, (
        context,
        studio,
      ) {
        final rows = studio.bookings.expand(_events).toList()
          ..sort((a, b) => b.time.compareTo(a.time));
        return Scaffold(
          appBar: AppBar(title: const Text('Activity log')),
          body: SafeArea(
            child: rows.isEmpty
                ? const Center(child: Text('No booking activity yet'))
                : ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, i) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final e = rows[i], r = e.booking;
                      return ListTile(
                        leading: _Glyph(
                          r.offline
                              ? Icons.edit_calendar_outlined
                              : Icons.language,
                        ),
                        title: Text(e.label),
                        subtitle: Text(
                          '${r.client} · ${r.title}\n${_date(e.time)}',
                        ),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _visit(
                          context,
                          ref,
                          studio.business,
                          _BookingDetail(studio.business, r.id, r.offline),
                        ),
                      );
                    },
                  ),
          ),
        );
      });
}
