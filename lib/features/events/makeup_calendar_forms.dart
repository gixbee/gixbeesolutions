import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../repositories/events_repository.dart';
import 'makeup_calendar_model.dart';

class MakeupBookingForm extends StatefulWidget {
  const MakeupBookingForm({
    super.key,
    required this.date,
    required this.month,
    this.booking,
    required this.onSave,
  });

  final DateTime date;
  final MakeupMonth month;
  final MakeupBooking? booking;
  final Future<void> Function(Map<String, dynamic>) onSave;

  @override
  State<MakeupBookingForm> createState() => _MakeupBookingFormState();
}

class _MakeupBookingFormState extends State<MakeupBookingForm> {
  late final data = <String, dynamic>{
    'date': makeupDate(widget.date),
    'client': widget.booking?.client ?? '',
    'event': widget.booking?.event ?? 'Wedding',
    'phone': widget.booking?.details['phone'] ?? '',
    'notes': widget.booking?.details['notes'] ?? '',
    'operatorId': widget.booking?.details['operatorId'] ?? widget.month.actorId,
    'source': widget.booking?.details['source'] ?? 'offline',
  };
  late bool hasTime = widget.booking?.hasTime ?? true;
  late int start =
      hasTime && widget.booking != null ? _minute(widget.booking!.start) : 600;
  late int end = hasTime && widget.booking != null
      ? _minute(widget.booking!.end, midnight: 1440)
      : 1080;

  int _minute(DateTime date, {int midnight = 0}) {
    final value = date.hour * 60 + date.minute;
    return value == 0 ? midnight : value;
  }

  TimeOfDay _clock(int minute) =>
      TimeOfDay(hour: minute ~/ 60 % 24, minute: minute % 60);

  Widget _time(bool first) {
    final value = _clock(first ? start : end);
    return OutlinedButton(
      onPressed: () async {
        final picked =
            await showTimePicker(context: context, initialTime: value);
        if (!mounted || picked == null) return;
        final minutes = picked.hour * 60 + picked.minute;
        setState(() {
          if (first) {
            start = minutes;
          } else {
            end = minutes == 0 ? 1440 : minutes;
          }
        });
      },
      child: Text('${first ? 'From' : 'To'} ${value.format(context)}'),
    );
  }

  Widget _field(String key, String label, int limit,
          {String? hint, int lines = 1}) =>
      TextFormField(
        initialValue: data[key],
        maxLines: lines,
        maxLength: limit,
        keyboardType: key == 'phone' ? TextInputType.phone : null,
        decoration:
            InputDecoration(labelText: label, hintText: hint, counterText: ''),
        validator: (value) => key == 'client' && (value ?? '').trim().isEmpty
            ? 'Enter client name'
            : null,
        onSaved: (value) => data[key] = value?.trim() ?? '',
      );

  @override
  Widget build(BuildContext context) {
    final operators = widget.month.operators;
    final validOperator = operators.any((op) => op['id'] == data['operatorId']);
    return _Sheet(
      title: widget.booking == null ? 'Add booking' : 'Edit booking',
      date: widget.date,
      saveLabel: 'Save booking',
      onSave: () => widget.onSave({
        ...data,
        if (data['event'] == '') 'event': 'Event',
        if (hasTime) ...{'startMinute': start, 'endMinute': end},
      }),
      children: [
        _field('client', 'Client name *', 120, hint: 'Client or family name'),
        _field('phone', 'Phone', 24, hint: '+91'),
        _field('event', 'Event type', 100),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: !hasTime,
          title: const Text('Time to be decided'),
          onChanged: (value) => setState(() => hasTime = value != true),
        ),
        if (hasTime)
          FormField<bool>(
            validator: (_) =>
                end > start ? null : 'End time must be after start time.',
            builder: (state) =>
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, children: [_time(true), _time(false)]),
              if (state.hasError)
                Text(state.errorText!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
            ]),
          ),
        DropdownButtonFormField<String>(
          initialValue: validOperator ? data['operatorId'] : null,
          decoration: const InputDecoration(labelText: 'Assigned operator *'),
          isExpanded: true,
          items: [
            for (final op in operators)
              DropdownMenuItem<String>(
                  value: op['id'],
                  child: Text(
                    '${op['name']}${op['owner'] == true ? ' (Owner)' : ''}',
                    overflow: TextOverflow.ellipsis,
                  )),
          ],
          onChanged: (id) => data['operatorId'] = id,
          validator: (id) => id == null ? 'Choose an active operator' : null,
        ),
        const Text('Source'),
        Wrap(spacing: 8, children: [
          for (final (code, label) in const [
            ('offline', 'Offline / phone'),
            ('gixbee', 'Gixbee')
          ])
            ChoiceChip(
                label: Text(label),
                selected: data['source'] == code,
                onSelected: (_) => setState(() => data['source'] = code)),
        ]),
        _field('notes', 'Notes', 1500,
            hint: 'Venue, package, special requests…', lines: 3),
      ],
    );
  }
}

class MakeupAvailabilityForm extends StatefulWidget {
  const MakeupAvailabilityForm(
      {super.key, required this.day, required this.onSave});
  final MakeupDay day;
  final Future<void> Function(String, String) onSave;

  @override
  State<MakeupAvailabilityForm> createState() => _MakeupAvailabilityFormState();
}

class _MakeupAvailabilityFormState extends State<MakeupAvailabilityForm> {
  late String status = widget.day.status;
  late String note = widget.day.note;

  @override
  Widget build(BuildContext context) => _Sheet(
        title: 'Day availability',
        date: widget.day.date,
        saveLabel: 'Save',
        onSave: () => widget.onSave(status, note),
        children: [
          RadioGroup<String>(
              groupValue: status,
              onChanged: (value) {
                if (value != null) setState(() => status = value);
              },
              child: Column(children: [
                for (final (code, title, hint) in const [
                  ('OPEN', 'Open', 'Accept bookings up to the daily limit.'),
                  ('FULL', 'Full', 'Stop all new bookings for the day.'),
                  (
                    'UNAVAILABLE',
                    'Not available',
                    'Hide from customers. You can still add offline bookings up to the daily limit.'
                  ),
                ])
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: code,
                    title: Text(title),
                    subtitle: Text(hint),
                  ),
              ])),
          TextFormField(
            initialValue: note,
            decoration: const InputDecoration(
                labelText: 'Note (optional)',
                hintText: 'Shown to your team on this date'),
            maxLines: 2,
            maxLength: 500,
            onSaved: (v) => note = v?.trim() ?? '',
          ),
        ],
      );
}

class _Sheet extends StatefulWidget {
  const _Sheet(
      {required this.title,
      required this.date,
      required this.saveLabel,
      required this.children,
      required this.onSave});
  final String title, saveLabel;
  final DateTime date;
  final List<Widget> children;
  final Future<void> Function() onSave;

  @override
  State<_Sheet> createState() => _SheetState();
}

class _SheetState extends State<_Sheet> {
  final _form = GlobalKey<FormState>();
  bool _busy = false;
  String? _error;

  Future<void> _save() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final form = _form.currentState!;
    final invalid = form.validateGranularly();
    if (invalid.isNotEmpty) {
      await Scrollable.ensureVisible(invalid.first.context);
      return;
    }
    form.save();
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await widget.onSave();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = eventError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy,
        child: SafeArea(
            child: Padding(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.viewInsetsOf(context).bottom),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                      child: SingleChildScrollView(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
                    child: Form(
                        key: _form,
                        child: AbsorbPointer(
                            absorbing: _busy,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(children: [
                                  Expanded(
                                      child: Text(widget.title,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleLarge)),
                                  CloseButton(
                                      onPressed: () => Navigator.pop(context)),
                                ]),
                                Text(
                                    DateFormat.yMMMMEEEEd('en_US')
                                        .format(widget.date),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium),
                                for (final field in widget.children)
                                  Padding(
                                      padding: const EdgeInsets.only(top: 12),
                                      child: field),
                                if (_error != null)
                                  Text(_error!,
                                      style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error)),
                              ],
                            ))),
                  )),
                  Padding(
                      padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
                      child: Row(children: [
                        Expanded(
                            child: TextButton(
                          onPressed:
                              _busy ? null : () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        )),
                        const SizedBox(width: 8),
                        Expanded(
                            flex: 2,
                            child: FilledButton(
                              onPressed: _busy ? null : _save,
                              child: Text(_busy ? 'Saving…' : widget.saveLabel),
                            )),
                      ])),
                ]))),
      );
}

class MakeupSettingsForm extends StatefulWidget {
  const MakeupSettingsForm(
      {super.key, required this.settings, required this.onSave});

  final Map settings;
  final Future<void> Function(Map<String, int>) onSave;

  @override
  State<MakeupSettingsForm> createState() => _MakeupSettingsFormState();
}

class _MakeupSettingsFormState extends State<MakeupSettingsForm> {
  late final settings = <String, int>{
    'maxBookingsPerDay': widget.settings['maxBookingsPerDay'] ?? 3,
    'maxAdvanceDays': widget.settings['maxAdvanceDays'] ?? 180,
    'minNoticeDays': widget.settings['minNoticeDays'] ?? 2,
  };
  bool busy = false;
  String? error;

  Future<void> _save() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.onSave(settings);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = eventError(e);
          busy = false;
        });
      }
    }
  }

  Widget _choices(
          String label, String title, Map<int, String> choices, String hint) =>
      Card(
          child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, children: [
                    for (final option in choices.entries)
                      ChoiceChip(
                          label: Text(option.value),
                          selected: settings[label] == option.key,
                          onSelected: busy
                              ? null
                              : (_) =>
                                  setState(() => settings[label] = option.key)),
                  ]),
                  const SizedBox(height: 6),
                  Text(hint),
                ],
              )));

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 10),
        _choices(
            'maxBookingsPerDay',
            'Max bookings per day',
            {for (var n = 1; n <= 6; n++) n: '$n'},
            'Accept up to ${settings['maxBookingsPerDay']} appointments on the same date.'),
        _choices(
            'maxAdvanceDays',
            'Customer booking window',
            const {90: '3 mo', 180: '6 mo', 270: '9 mo', 365: '12 mo'},
            'Customers can book up to ${settings['maxAdvanceDays']} days ahead.'),
        _choices(
            'minNoticeDays',
            'Minimum notice',
            const {
              0: 'Same day',
              1: '1 day',
              2: '2 days',
              3: '3 days',
              7: '7 days'
            },
            settings['minNoticeDays'] == 0
                ? 'Same-day bookings are allowed.'
                : 'Customers must book at least ${settings['minNoticeDays']} day(s) in advance.'),
        if (error != null)
          Text(error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 12),
        FilledButton(
            onPressed: busy ? null : _save,
            child: Text(busy ? 'Saving…' : 'Save booking settings')),
      ]);
}
