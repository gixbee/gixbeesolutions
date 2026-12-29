import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../shared/widgets/gx_sheet.dart';
import '../../theme.dart';

enum _Period {
  all('All Applications'),
  today('Today', 1),
  week('Last 7 Days', 7),
  month('Last 30 Days', 30),
  custom('Custom Date Range');

  const _Period(this.label, [this.days]);
  final String label;
  final int? days;
}

class ApplicationDateFilter {
  const ApplicationDateFilter()
      : _period = _Period.all,
        _custom = null;
  const ApplicationDateFilter._(this._period, this._custom);

  final _Period _period;
  final DateTimeRange? _custom;

  bool get isActive => _period != _Period.all;

  String get label {
    final custom = _custom;
    if (custom == null) return _period.label;
    final date = DateFormat.yMMMd();
    return '${date.format(custom.start)} – ${date.format(custom.end)}';
  }

  // Re-evaluate presets at local midnight. Include today and both endpoints.
  DateTimeRange? range(DateTime today) {
    final days = _period.days;
    if (days == null) return _custom;
    return DateTimeRange(
      start: DateUtils.addDaysToDate(today, 1 - days),
      end: today,
    );
  }

  Future<ApplicationDateFilter?> choose(BuildContext context, DateTime today,
          {DateTime? firstDate}) =>
      showGxSheet<ApplicationDateFilter>(
        context,
        child: Material(
          type: MaterialType.transparency,
          child: _DateSheet(filter: this, today: today, firstDate: firstDate),
        ),
      );
}

class _DateSheet extends StatefulWidget {
  const _DateSheet({required this.filter, required this.today, this.firstDate});
  final ApplicationDateFilter filter;
  final DateTime today;
  final DateTime? firstDate;

  @override
  State<_DateSheet> createState() => _DateSheetState();
}

class _DateSheetState extends State<_DateSheet> {
  late _Period _period = widget.filter._period;
  late DateTime? _from = widget.filter._custom?.start;
  late DateTime? _to = widget.filter._custom?.end;

  Future<void> _pick(bool from) async {
    final today = widget.today;
    final start = widget.firstDate ?? DateTime(today.year, today.month - 3);
    final first =
        !from && _from != null && _from!.isAfter(start) ? _from! : start;
    final initial = (from ? _from : _to) ?? today;
    final picked = await showDatePicker(
      context: context,
      helpText: from ? 'From Date' : 'To Date',
      firstDate: first,
      lastDate: today,
      initialDate: initial.isBefore(first) ? first : initial,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _period = _Period.custom;
      if (from) {
        _from = picked;
        if (_to != null && _to!.isBefore(picked)) _to = null;
      } else {
        _to = picked;
      }
    });
  }

  Widget _dateButton(bool from) {
    final value = from ? _from : _to;
    final label = from ? 'From Date' : 'To Date';
    return OutlinedButton.icon(
      onPressed: () => _pick(from),
      style: OutlinedButton.styleFrom(
        foregroundColor: context.gx.ink,
        alignment: Alignment.centerLeft,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      icon: const Icon(Icons.calendar_today_outlined, size: 18),
      label: Text(value != null && _period == _Period.custom
          ? '$label  ·  ${DateFormat.yMMMd().format(value)}'
          : label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final custom = _period == _Period.custom;
    final ready = !custom || (_from != null && _to != null);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                child: Text('Filter by Date',
                    style: TextStyle(
                        color: context.gx.ink,
                        fontSize: 19,
                        fontWeight: FontWeight.w800)),
              ),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.pop(context),
              ),
            ]),
            RadioGroup<_Period>(
              groupValue: _period,
              onChanged: (value) {
                if (value != null) setState(() => _period = value);
              },
              child: Column(children: [
                for (final option in _Period.values)
                  RadioListTile<_Period>(
                    value: option,
                    activeColor: context.gxSuccessInk,
                    contentPadding: EdgeInsets.zero,
                    title: Text(option.label,
                        style: TextStyle(
                          fontWeight: option == _period
                              ? FontWeight.w800
                              : FontWeight.w500,
                        )),
                  ),
              ]),
            ),
            _dateButton(true),
            _dateButton(false),
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: GixbeeTheme.greenAction,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 48),
              ),
              onPressed: !ready
                  ? null
                  : () => Navigator.pop(
                        context,
                        ApplicationDateFilter._(
                          _period,
                          custom
                              ? DateTimeRange(start: _from!, end: _to!)
                              : null,
                        ),
                      ),
              child: const Text('Apply Filter'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.pop(context, const ApplicationDateFilter()),
              style:
                  TextButton.styleFrom(foregroundColor: context.gxSuccessInk),
              child: const Text('Reset'),
            ),
          ],
        ),
      ),
    );
  }
}
