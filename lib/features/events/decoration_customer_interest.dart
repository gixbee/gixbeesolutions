part of 'decoration_customer_screen.dart';

class _Interest extends ConsumerStatefulWidget {
  const _Interest(this.vendor, this.query, this.items,
      {required this.customise});
  final Decorator vendor;
  final DecorSearch query;
  final List<DecorItem> items;
  final bool customise;

  @override
  ConsumerState<_Interest> createState() => _InterestState();
}

class _InterestState extends ConsumerState<_Interest> {
  // Keep the idempotency key on retry if the connection dropped after saving.
  final _requestId = const Uuid().v4();
  final _custom = <String, String>{};
  late String _location = widget.query.city.displayName;
  String _notes = '';
  TimeOfDay _start = const TimeOfDay(hour: 10, minute: 0);
  TimeOfDay _end = const TimeOfDay(hour: 16, minute: 0);
  bool _sending = false;
  String? _sentId;

  Widget _time(bool start) {
    final time = start ? _start : _end;
    return Expanded(
        child: OutlinedButton(
            onPressed: () async {
              final result =
                  await showTimePicker(context: context, initialTime: time);
              if (result != null && mounted) {
                setState(() {
                  if (start) {
                    _start = result;
                  } else {
                    _end = result;
                  }
                });
              }
            },
            child: Text('${start ? 'Start' : 'End'} · ${time.format(context)}',
                textAlign: TextAlign.center)));
  }

  Future<void> _send() async {
    if (_sending || _sentId != null) return;
    final day = widget.query.day;
    final start = decorInstant(day, _start.hour, _start.minute);
    final end = decorInstant(day, _end.hour, _end.minute);
    if (_location.trim().isEmpty) {
      _message(context, 'Enter the venue or area.');
      return;
    }
    if (!start.isAfter(DateTime.now()) || !end.isAfter(start)) {
      _message(context, 'Choose a future start time and a later end time.');
      return;
    }
    setState(() => _sending = true);
    try {
      final result =
          await ref.read(eventsRepositoryProvider).create(widget.query.request(
                requestId: _requestId,
                vendor: widget.vendor,
                items: widget.items,
                start: start,
                end: end,
                location: _location,
                notes: _notes,
                customization: _custom,
              ));
      if (mounted) setState(() => _sentId = result['id'] as String);
    } catch (error) {
      if (mounted) _message(context, eventError(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _success() => ListView(padding: const EdgeInsets.all(24), children: [
        Icon(Icons.check_circle, size: 64, color: context.gxSuccessInk),
        _title('Interest sent to ${widget.vendor.name}'),
        const Text('The decorator can respond on your Gixbee account.'),
        const SizedBox(height: 20),
        FilledButton(
            onPressed: () =>
                _open(context, EventPlanDetailScreen(planId: _sentId!)),
            child: const Text('View Interest Details')),
        OutlinedButton(
            onPressed: () => _open(
                context, const EventPlansScreen(interestService: 'DECORATION')),
            child: const Text('View My Interests')),
      ]);

  @override
  Widget build(BuildContext context) {
    final q = widget.query;
    return PopScope(
        canPop: !_sending,
        child: Scaffold(
          appBar: AppBar(
              title:
                  Text(_sentId != null ? 'Interest sent' : 'Review Interest')),
          body: _sentId != null
              ? _success()
              : AbsorbPointer(
                  absorbing: _sending,
                  child: ListView(padding: const EdgeInsets.all(16), children: [
                    _title(widget.vendor.name),
                    Text(
                        '${q.function} · ${decorDate(q.day)} · ${q.guests} guests'),
                    _title('Selected Requirements'),
                    for (final item in widget.items)
                      ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text('${item['name']}'),
                          subtitle: _price(context, item)),
                    const Divider(),
                    _title(
                        'Estimated total · ${decorPrice(decorTotal(widget.items))}'),
                    const Text(
                        'The decorator confirms the final price, including any extras, in their quote.'),
                    _title('Event time (IST)'),
                    Row(children: [
                      _time(true),
                      const SizedBox(width: 10),
                      _time(false)
                    ]),
                    const SizedBox(height: 16),
                    TextFormField(
                        initialValue: _location,
                        maxLength: 400,
                        onChanged: (value) => _location = value,
                        decoration:
                            const InputDecoration(labelText: 'Venue / area *')),
                    ExpansionTile(
                        key: const PageStorageKey(
                            'decoration-custom-requirements'),
                        initiallyExpanded: widget.customise,
                        maintainState: true,
                        tilePadding: EdgeInsets.zero,
                        title: const Text('Customise Requirement'),
                        children: [
                          for (final field in decorCustomFields.entries)
                            TextFormField(
                                initialValue: _custom[field.key],
                                maxLength: 200,
                                decoration:
                                    InputDecoration(labelText: field.value),
                                onChanged: (value) =>
                                    _custom[field.key] = value),
                        ]),
                    const SizedBox(height: 12),
                    TextFormField(
                        initialValue: _notes,
                        maxLength: 500,
                        maxLines: 3,
                        onChanged: (value) => _notes = value,
                        decoration: const InputDecoration(
                            labelText: 'Notes',
                            hintText:
                                'Venue, theme colours, timing, add-ons you want, etc.')),
                  ])),
          bottomNavigationBar: _sentId != null
              ? null
              : _footer(FilledButton(
                  onPressed: _sending ? null : _send,
                  child: Text(_sending ? 'Sending…' : 'Send Interest'))),
        ));
  }
}
