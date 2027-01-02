part of 'photography_owner_calendar_screen.dart';

class _Session {
  _Session(this.start, this.end, {this.title = '', this.original});
  DateTime start, end;
  String title;
  final Map? original;
  bool get locked =>
      original != null &&
      !PhotographyCalendarMath.inIndia(original!['startAt'])!.isAfter(_clock());

  static _Session newFor(DateTime date) {
    final now = _clock();
    var from = StudioCalendarIndex.dayKey(date).add(const Duration(hours: 9));
    if (!from.isAfter(now)) {
      from = DateTime.utc(now.year, now.month, now.day, now.hour + 1);
      if (from.hour == 0 || from.hour >= 22) {
        from = DateTime.utc(
          from.year,
          from.month,
          from.day + (from.hour == 0 ? 0 : 1),
          9,
        );
      }
    }
    return _Session(from, from.add(const Duration(hours: 2)));
  }

  _Map toJson() => locked
      ? Map<String, dynamic>.from(original!)
      : {
          'title': title.trim(),
          'startAt': StudioCalendarIndex.asInstant(start).toIso8601String(),
          'endAt': StudioCalendarIndex.asInstant(end).toIso8601String(),
        };
}

class _StudioForm extends ConsumerStatefulWidget {
  const _StudioForm({
    required this.page,
    required this.index,
    required this.date,
    required this.catalogue,
    required this.revision,
  });
  final PhotographyOwnerCalendarScreen page;
  final StudioCalendarIndex index;
  final DateTime date;
  final _Map catalogue;
  final int revision;
  @override
  ConsumerState<_StudioForm> createState() => _StudioFormState();
}

class _StudioFormState extends ConsumerState<_StudioForm> {
  String get view => widget.page.initialView;
  String get id => widget.page.business.id;
  _Map? get existing => widget.page.existingBooking;
  bool get check => view == 'availability';
  bool get edit => existing != null;
  final _form = GlobalKey<FormState>();
  final _sessions = <_Session>[];
  final _values = <String, String>{};
  final _total = TextEditingController();
  bool _saving = false,
      _close = true,
      _active = true,
      _hold = false,
      _dirty = false;
  late DateTime _first, _last;
  String? _result, _template;
  String _method = 'cash';
  late int _months;
  int? _number(String key) => int.tryParse((_values[key] ?? '').trim());
  int get _received => _number('paid') ?? 0;
  int? get _amount => int.tryParse(_total.text.trim());

  @override
  void initState() {
    super.initState();
    _first = _last = widget.date;
    final c = widget.catalogue;
    _active = c['listingActive'] != false;
    _months = (((c['maxAdvanceDays'] as num? ?? 730) / 30).round()).clamp(
      1,
      24,
    );
    _values.addAll({
      'limit': '${widget.index.limit}',
      'notice': '${c['minNoticeDays'] ?? 0}',
      'months': '$_months',
    });
    if (view == 'block') {
      final block = widget.index.day(_first).block;
      if (block != null) _values['note'] = _metadata(block)['note'] ?? '';
    } else if (edit) {
      final details = _metadata(existing!);
      _values['title'] = existing!['title'] ?? '';
      for (final key in [
        'client',
        'phone',
        'notes',
        'teamLead',
        'venue',
        'paid',
      ]) {
        _values[key] = '${details[key] ?? ''}';
      }
      _hold = details['bookingState'] == 'hold';
      _total.text = '${details['total'] ?? ''}';
      for (final x
          in (details['schedule'] as List? ?? [existing!]).whereType<Map>()) {
        final start = PhotographyCalendarMath.inIndia(x['startAt']);
        final end = PhotographyCalendarMath.inIndia(x['endAt']);
        if (start != null && end != null) {
          _sessions.add(
            _Session(start, end, title: x['title'] ?? '', original: x),
          );
        }
      }
    }
    if (_sessions.isEmpty) _sessions.add(_Session.newFor(_first));
  }

  @override
  void dispose() {
    _total.dispose();
    super.dispose();
  }

  void _change(VoidCallback update) => setState(() {
        update();
        _dirty = true;
        _result = null;
      });

  Future<void> _leave() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your changes have not been saved.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (mounted && yes == true) Navigator.pop(context);
  }

  Future<void> _date(
    DateTime date,
    ValueChanged<DateTime> change, {
    DateTime? min,
  }) async {
    final first = min ?? _today();
    final current = date.isBefore(first) ? first : date;
    final chosen = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: first,
      lastDate: DateTime.utc(current.year + 5, 12, 31),
    );
    if (chosen != null && mounted) {
      _change(() => change(StudioCalendarIndex.dayKey(chosen)));
    }
  }

  Future<void> _time(_Session x, bool start) async {
    final old = start ? x.start : x.end;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(old),
    );
    if (time == null || !mounted) return;
    _change(() {
      final clock = DateTime.utc(
        old.year,
        old.month,
        old.day,
        time.hour,
        time.minute,
      );
      if (start) {
        x.start = clock;
      } else {
        x.end = clock;
      }
    });
  }

  Widget _field(
    String key,
    String label, {
    bool required = false,
    bool numeric = false,
    int? max,
    int? min,
    int? length,
    int lines = 1,
  }) =>
      TextFormField(
        key: ValueKey(key),
        initialValue: _values[key],
        maxLength: length,
        maxLines: lines,
        keyboardType: key == 'phone'
            ? TextInputType.phone
            : numeric
                ? TextInputType.number
                : null,
        textCapitalization:
            numeric ? TextCapitalization.none : TextCapitalization.sentences,
        decoration: InputDecoration(labelText: label, counterText: ''),
        onChanged: (v) => _change(() => _values[key] = v),
        validator: (value) {
          final text = value?.trim() ?? '';
          if (text.isEmpty) return required ? 'Enter $label' : null;
          if (numeric) {
            final amount = int.tryParse(text);
            if (amount == null ||
                amount < (min ?? 0) ||
                amount > (max ?? 100000000)) {
              return 'Enter a whole number from ${min ?? 0} to ${max ?? 100000000}';
            }
          }
          if (key == 'phone' &&
              (!RegExp(r'^\+?[0-9 ()-]+$').hasMatch(text) ||
                  text.replaceAll(RegExp(r'\D'), '').length < 7)) {
            return 'Enter a valid mobile number';
          }
          return null;
        },
      );

  Widget _pick(String label, String value, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: InputDecorator(
          decoration: InputDecoration(labelText: label),
          child: Text(value),
        ),
      );

  Widget _session(int i, _Session x) => Card(
        key: ObjectKey(x),
        margin: EdgeInsets.zero,
        color: businessAccent(context).withValues(alpha: .045),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            spacing: 10,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      check ? 'Coverage time' : 'Session ${i + 1}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (!x.locked && _sessions.length > 1)
                    TextButton(
                      onPressed: () => _change(() => _sessions.remove(x)),
                      child: const Text('Remove'),
                    ),
                ],
              ),
              if (x.locked) ...[
                Text(
                  [
                    x.title,
                    _dayLabel(x.start),
                    '${_timeLabel(x.start)} – ${_timeLabel(x.end)}',
                  ].where((s) => s.isNotEmpty).join(' · '),
                ),
                const Text('Started or past coverage is locked.'),
              ] else ...[
                if (_sessions.length > 1)
                  TextFormField(
                    initialValue: x.title,
                    maxLength: 80,
                    decoration: const InputDecoration(
                      labelText: 'Session name',
                      counterText: '',
                    ),
                    onChanged: (text) => _change(() => x.title = text),
                  ),
                _pick(
                  'Date',
                  _dayLabel(x.start),
                  () => _date(x.start, (d) {
                    x.start = DateTime.utc(
                      d.year,
                      d.month,
                      d.day,
                      x.start.hour,
                      x.start.minute,
                    );
                    x.end = DateTime.utc(
                      d.year,
                      d.month,
                      d.day,
                      x.end.hour,
                      x.end.minute,
                    );
                  }),
                ),
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: _pick(
                        'Start',
                        _timeLabel(x.start),
                        () => _time(x, true),
                      ),
                    ),
                    Expanded(
                      child: _pick(
                          'End', _timeLabel(x.end), () => _time(x, false)),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );

  List<Widget> _settings() {
    final limit = view == 'capacity';
    return [
      _panel([
        if (limit) ...[
          _title('How many bookings can you handle in a day?'),
          const Text(
            'Set the total number of online and offline bookings your studio can handle per day.',
          ),
        ] else
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Accept new online inquiries'),
            value: _active,
            onChanged: (value) => _change(() => _active = value),
          ),
        _field(
          'limit',
          'Maximum bookings per day',
          numeric: true,
          required: true,
          min: 1,
          max: widget.index.limit > 20 ? 50 : 20,
        ),
        if (!limit) ...[
          _field(
            'months',
            'Accept bookings up to (months)',
            numeric: true,
            required: true,
            min: 1,
            max: 24,
          ),
          _field(
            'notice',
            'Minimum notice (days)',
            numeric: true,
            required: true,
            max: (widget.catalogue['minNoticeDays'] ?? 0) > 90 ? 365 : 90,
          ),
        ],
        Text(
          limit
              ? 'Multiple functions in one booking use one space on each booked date. Existing reservations are protected.'
              : 'Daily limits and blocks apply to both online and offline bookings. Pausing inquiries keeps existing bookings.',
        ),
      ]),
    ];
  }

  List<Widget> _block() => [
        _panel([
          _title('Select date range'),
          _pick(
            'From',
            _dayLabel(_first),
            () => _date(_first, (d) {
              _first = d;
              if (_last.isBefore(d)) _last = d;
            }),
          ),
          _pick(
            'Through',
            _dayLabel(_last),
            () => _date(_last, (d) => _last = d, min: _first),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _close,
            onChanged: (v) => _change(() => _close = v),
            title: const Text('Close entire studio'),
          ),
          if (!_close)
            const Text('Leave off to reopen these dates for bookings.'),
          if (_close)
            _field('note', 'Reason (optional)', length: 200, lines: 2),
          const Text(
            'Select up to 31 days. If a date conflicts with an existing reservation, no dates will change.',
          ),
        ]),
      ];

  List<Widget> _schedule() => [
        _panel([
          _title(check ? 'Check booking availability' : 'Date & time'),
          for (final (i, x) in _sessions.indexed) _session(i, x),
          if (!check && _sessions.length < 20)
            TextButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('Add another function / date'),
              onPressed: () => _change(
                () => _sessions.add(
                  _Session.newFor(
                    _sessions.last.start.add(const Duration(days: 1)),
                  ),
                ),
              ),
            ),
          if (check && _result != null)
            Text(
              _result!,
              style: TextStyle(
                color: businessAccent(context),
                fontWeight: FontWeight.w700,
              ),
            ),
        ]),
      ];

  List<Map> get _offers => (widget.catalogue['items'] as List? ?? [])
      .whereType<Map>()
      .where((m) => m['active'] != false && m['id'] != null)
      .toList();
  List<Widget> _offline() {
    final offers = _offers;
    return [
      if (!edit && offers.isNotEmpty)
        _panel([
          DropdownButtonFormField<String>(
            initialValue: _template ?? '',
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Package or service (optional)',
            ),
            items: [
              const DropdownMenuItem(value: '', child: Text('Custom booking')),
              for (final x in offers)
                DropdownMenuItem(
                  value: x['id'],
                  child: Text(
                    x['name'] ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) => _change(() {
              _template = value;
              final item = offers.where((e) => e['id'] == value).firstOrNull;
              _total.text = '${item?['price'] ?? ''}';
            }),
          ),
        ]),
      _panel([
        _title('Event & customer'),
        _field('title', 'Event name', required: true, length: 100),
        _field('client', 'Customer name', length: 100),
        _field('phone', 'Mobile number (optional)', length: 20),
      ]),
      ..._schedule(),
      _panel([
        _title('Booking & payment'),
        if (!edit)
          DropdownButtonFormField<bool>(
            decoration: const InputDecoration(labelText: 'Reservation type'),
            isExpanded: true,
            initialValue: false,
            items: const [
              DropdownMenuItem(value: false, child: Text('Confirmed booking')),
              DropdownMenuItem(
                value: true,
                child: Text(
                  'Temporary hold · up to 24 hours',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            onChanged: (v) => _change(() => _hold = v ?? false),
          ),
        if (_hold)
          const Text(
            'Reserve this space temporarily. Record payments after confirmation.',
          ),
        TextFormField(
          controller: _total,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Agreed total (₹)'),
          onChanged: (_) => _change(() {}),
          validator: (text) {
            if ((text ?? '').trim().isNotEmpty &&
                (_amount == null || _amount! < 0 || _amount! > 100000000)) {
              return 'Enter a valid amount in whole rupees';
            }
            if (!_hold && _received > (_amount ?? 0)) {
              return 'Advance exceeds the agreed total';
            }
            return null;
          },
        ),
        if (edit)
          Text('Already received  ${_money(_received)}')
        else if (!_hold) ...[
          _field('paid', 'Advance received (₹)', numeric: true),
          if (_received > 0) ...[
            DropdownButtonFormField<String>(
              initialValue: _method,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Payment method'),
              items: [
                for (final m in {
                  'cash': 'Cash',
                  'upi': 'UPI',
                  'bank': 'Bank transfer',
                  'card': 'Card',
                  'other': 'Other',
                }.entries)
                  DropdownMenuItem(value: m.key, child: Text(m.value)),
              ],
              onChanged: (v) => _change(() => _method = v ?? 'cash'),
            ),
            _field(
              'reference',
              'Reference / receipt no. (optional)',
              length: 100,
            ),
          ],
        ],
        Text(
          'Remaining balance   ${_amount == null ? 'Price not set' : _money((_amount! - (_hold ? 0 : _received)).clamp(0, 100000000))}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ]),
      Card(
        margin: EdgeInsets.zero,
        child: ExpansionTile(
          title: const Text('Venue, team lead & notes (optional)'),
          initiallyExpanded: edit,
          childrenPadding: const EdgeInsets.all(14),
          children: [
            _field('venue', 'Event venue / location', length: 200),
            const SizedBox(height: 12),
            _field('teamLead', 'Crew / team lead', length: 100),
            const SizedBox(height: 12),
            _field('notes', 'Booking notes', length: 1000, lines: 3),
          ],
        ),
      ),
    ];
  }

  String? _problem() {
    if (view == 'settings') {
      if (_number('notice')! > _advance) {
        return 'Minimum notice exceeds the booking window.';
      }
    } else if (view == 'block') {
      if (_last.difference(_first).inDays >= 31) return 'Choose up to 31 days.';
      if (_close) {
        for (var day = _first;
            !day.isAfter(_last);
            day = day.add(const Duration(days: 1))) {
          if (widget.index.day(day).reserved.isNotEmpty) {
            return '${_dayLabel(day)} already has a reservation. No dates were changed.';
          }
        }
      }
    } else if (view == 'offline' || check) {
      final ordered = [..._sessions]
        ..sort((a, b) => a.start.compareTo(b.start));
      DateTime? previous;
      for (final x in ordered) {
        if (previous != null && x.start.isBefore(previous)) {
          return 'Session times cannot overlap.';
        }
        previous = x.end;
        if (x.locked) continue;
        if (!x.start.isAfter(_clock())) return 'Choose a future start time.';
        final problem = widget.index.conflict(
          x.start,
          x.end,
          editingId: edit ? StudioCalendarIndex.idOf(existing!) : null,
        );
        if (problem != null) return '${_dayLabel(x.start)} · $problem';
      }
    }
    return null;
  }

  int get _advance {
    final months = _number('months')!;
    if (months == _months && widget.catalogue['maxAdvanceDays'] != null) {
      return widget.catalogue['maxAdvanceDays'];
    }
    return months == 24
        ? 730
        : months == 12
            ? 365
            : months * 30;
  }

  _Map _payload() {
    final meta = edit ? _metadata(existing!) : null;
    final offer = _offers.where((x) => x['id'] == _template).firstOrNull;
    return {
      for (final k in [
        'title',
        'client',
        'venue',
        'phone',
        'teamLead',
        'notes',
      ])
        k: (_values[k] ?? '').trim(),
      if (meta?['revision'] != null) 'revision': meta!['revision'],
      'bookingState': _hold ? 'hold' : 'confirmed',
      'schedule': _sessions.map((s) => s.toJson()).toList(),
      'total': _amount,
      if (!edit && !_hold) ...{
        'paid': _received,
        if (_received > 0) ...{
          'method': _method,
          'reference': _values['reference']?.trim(),
        },
      },
      if (offer != null) ...{
        'offerId': offer['id'],
        'offerMode': offer['kind'] == 'PACKAGE' ? 'package' : 'service',
      } else if (meta?['offerId'] != null) ...{
        'offerId': meta!['offerId'],
        'offerMode': meta['offerMode'],
      },
    };
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final issue = _problem();
    if (issue != null) {
      showGxSnack(context, issue, type: GxSnackType.error);
      return;
    }
    if (check) {
      setState(
        () => _result =
            'Booking space available. Select a space on the calendar to reserve it.',
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final repo = ref.read(eventsRepositoryProvider);
      switch (view) {
        case 'offline':
          await repo.saveStudioBooking(
            id,
            _payload(),
            id: edit ? StudioCalendarIndex.idOf(existing!) : null,
          );
        case 'block':
          await repo.setStudioBlock(id, {
            'start': _ymd(_first),
            'end': _ymd(_last),
            'blocked': _close,
            'note': _values['note']?.trim() ?? '',
          });
        default:
          await repo.saveCatalogue(id, 'PHOTOGRAPHY', widget.revision, {
            ...widget.catalogue,
            'maxBookingsPerDay': _number('limit'),
            if (view == 'settings') ...{
              'maxAdvanceDays': _advance,
              'minNoticeDays': _number('notice'),
              'listingActive': _active,
            },
          });
      }
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (!mounted ||
          await handleServiceRestriction(
            context,
            ref,
            widget.page.business,
            error,
          ) ||
          !mounted) {
        return;
      }
      showGxSnack(context, eventError(error), type: GxSnackType.error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fields = switch (view) {
      'block' => _block(),
      'offline' => _offline(),
      'availability' => _schedule(),
      _ => _settings(),
    };
    final action = switch (view) {
      'block' => 'Save availability',
      'capacity' => 'Save daily limit',
      'settings' => 'Save preferences',
      'availability' => 'Check availability',
      _ => edit
          ? 'Save changes'
          : _hold
              ? 'Reserve for up to 24 hours'
              : 'Confirm offline booking',
    };
    return PopScope(
      canPop: !_saving && (!_dirty || check),
      onPopInvokedWithResult: (pop, _) {
        if (!pop && !_saving && _dirty && !check) _leave();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Form(
              key: _form,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: fields,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(
                _saving ? 'Saving…' : action,
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
