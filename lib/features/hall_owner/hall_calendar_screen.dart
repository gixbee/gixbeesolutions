import '../../shared/widgets/business_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../repositories/hall_repository.dart';
import '../../repositories/business_repository.dart';
import 'hall_month_grid.dart';
import 'hall_booking_settings_screen.dart';
import 'hall_enquiries_inbox_screen.dart';
import '../../shared/models/business.dart';
import 'hall_access.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';

const _kolkataOffset = Duration(hours: 5, minutes: 30);

bool _isKolkata(String tz) => tz == 'Asia/Kolkata' || tz == 'Asia/Calcutta';

Duration _venueOffset(String tz) =>
    _isKolkata(tz) ? _kolkataOffset : Duration.zero;

/// Venue civil clock, stored in calendar fields only.
DateTime _venueNow(String tz) {
  final shifted = DateTime.now().toUtc().add(_venueOffset(tz));
  return DateTime(
    shifted.year,
    shifted.month,
    shifted.day,
    shifted.hour,
    shifted.minute,
    shifted.second,
  );
}

/// UTC instant of civil midnight in the venue timezone.
DateTime _venueMidnightUtc(String tz, int year, int month, [int day = 1]) {
  return DateTime.utc(year, month, day).subtract(_venueOffset(tz));
}

/// Interval calendar for a hall. Month bounds and blocks use the venue timezone.
class HallCalendarScreen extends HallAccessScreen {
  const HallCalendarScreen({
    super.key,
    required super.business,
    required this.hallId,
    this.operatorHallName,
  });
  final String hallId;
  final String? operatorHallName;

  @override
  String? get operatorHallId => operatorHallName == null ? null : hallId;

  @override
  Widget buildVerified(Business current) =>
      _HallCalendar(business: current, hallId: hallId, operatorHallName: operatorHallName);
}

class _HallCalendar extends ConsumerStatefulWidget {
  const _HallCalendar({
    required this.business,
    required this.hallId,
    this.operatorHallName,
  });
  final Business business;
  final String hallId;
  final String? operatorHallName;

  @override
  ConsumerState<_HallCalendar> createState() => _HallCalendarScreenState();
}

class _HallCalendarScreenState extends ConsumerState<_HallCalendar> {
  late DateTime _month;
  Map<String, dynamic>? _data;
  bool _loading = true;
  Object? _loadError;
  String _tz = 'Asia/Kolkata';
  bool get _operatorView => widget.operatorHallName != null;

  // Venue-wide blocks affect this hall but only the owner may release them.
  bool _canRelease(Map block) =>
      !_operatorView || block['hallId'] == widget.hallId;

  @override
  void initState() {
    super.initState();
    ref.listenManual(serviceCalendarRevisionProvider(widget.business.id), (_, __) {
      if (mounted) _load();
    });
    final now = _venueNow(_tz);
    _month = DateTime(now.year, now.month);
    _load();
  }

  DateTime get _from => _venueMidnightUtc(_tz, _month.year, _month.month);
  DateTime get _to => _venueMidnightUtc(_tz, _month.year, _month.month + 1);

  int _generation = 0;
  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final data = await ref.read(hallRepositoryProvider).getCalendar(
            widget.business.id,
            widget.hallId,
            from: _from,
            to: _to,
          );
      if (!mounted || generation != _generation) return;
      final tz = (data['venueTimezone'] as String?) ?? 'Asia/Kolkata';
      if (tz != _tz) {
        final now = _venueNow(tz);
        setState(() {
          _tz = tz;
          _month = DateTime(now.year, now.month);
        });
        await _load();
        return;
      }
      setState(() {
        _data = data;
        _loading = false;
        _loadError = null;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _data = null;
        _loading = false;
        _loadError = e;
      });
    }
  }

  Future<void> _blockDay(DateTime day) async {
    await _blockDays(day, day);
  }

  Future<void> _blockDays(DateTime startDay, DateTime endDay) async {
    var from = startDay;
    var to = endDay;
    if (to.isBefore(from)) {
      final swap = from;
      from = to;
      to = swap;
    }
    final startUtc = _venueMidnightUtc(_tz, from.year, from.month, from.day);
    final endUtc =
        _venueMidnightUtc(_tz, to.year, to.month, to.day).add(const Duration(days: 1));
    await _createBlock(startUtc, endUtc);
  }

  (DateTime first, DateTime last, DateTime initial) _pickerBounds() {
    final today = _venueNow(_tz);
    final first = DateTime(today.year, today.month, today.day);
    final last = first.add(const Duration(days: 730));
    var initial = DateTime(_month.year, _month.month, 1);
    if (initial.isBefore(first)) initial = first;
    if (initial.isAfter(last)) initial = last;
    return (first, last, initial);
  }

  Future<DateTimeRange?> _pickRange({DateTime? start}) async {
    final (first, last, initial) = _pickerBounds();
    final begin = start ?? initial;
    return showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: DateTimeRange(start: begin, end: begin),
      helpText: 'Choose start and end dates',
      saveText: 'Apply',
    );
  }

  Future<void> _chooseBlock(DateTime day) async {
    try {
      final data = await ref
          .read(hallRepositoryProvider)
          .getPackage(widget.business.id, widget.hallId);
      if (!mounted) return;
      final package = data['package'] as Map?;
      final slots = ((package?['slotOffers'] as List?) ?? [])
          .whereType<Map>()
          .where((slot) => slot['enabled'] != false)
          .toList();
      final selection = await showDialog<Map>(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: const Text('Block availability'),
          children: [
            SimpleDialogOption(
                onPressed: () => Navigator.pop(dialogContext, const {}),
                child: const Text('This day only')),
            SimpleDialogOption(
                onPressed: () =>
                    Navigator.pop(dialogContext, const {'range': true}),
                child: const Text('From this date through another date')),
            for (final slot in slots)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialogContext, slot),
                child: Text(
                    '${slot['label']} · ${slot['hallFrom']}–${slot['hallTo']}'),
              ),
          ],
        ),
      );
      if (!mounted || selection == null) return;
      if (selection['range'] == true) {
        final range = await _pickRange(start: day);
        if (range != null && mounted) {
          await _blockDays(range.start, range.end);
        }
        return;
      }
      if (selection.isEmpty) {
        await _blockDay(day);
        return;
      }
      final midnight = _venueMidnightUtc(_tz, day.year, day.month, day.day);
      DateTime at(String value) {
        final parts = value.split(':');
        return midnight.add(
            Duration(hours: int.parse(parts[0]), minutes: int.parse(parts[1])));
      }

      await _createBlock(at(selection['hallFrom'] as String),
          at(selection['hallTo'] as String));
    } catch (error) {
      if (!mounted) return;
      showGxSnack(context, apiErrorMessage(error), type: GxSnackType.error);
      if (_operatorView) await _load();
    }
  }

  Future<void> _createBlock(DateTime startUtc, DateTime endUtc) async {
    try {
      await ref.read(hallRepositoryProvider).createBlock(
        widget.business.id,
        widget.hallId,
        {
          'startAt': startUtc.toIso8601String(),
          'endAt': endUtc.toIso8601String(),
          'reason': 'offline',
          'notes': 'Blocked from app',
        },
      );
      if (mounted) await _load();
    } catch (e) {
      if (!mounted) return;
      showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
      if (_operatorView) await _load();
    }
  }

  String _venueStamp(Object? raw) {
    final parsed = DateTime.tryParse('${raw ?? ''}');
    if (parsed == null) return '${raw ?? ''}';
    final kolkata = _isKolkata(_tz);
    final local = parsed.toUtc().add(_venueOffset(_tz));
    String two(int n) => n.toString().padLeft(2, '0');
    final clock =
        '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
    return kolkata ? clock : '$clock UTC';
  }

  Future<void> _release(String blockId) async {
    try {
      await ref
          .read(hallRepositoryProvider)
          .releaseBlock(widget.business.id, blockId);
      if (mounted) await _load();
    } catch (e) {
      if (!mounted) return;
      showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
      if (_operatorView) await _load();
    }
  }

  Future<void> _releaseRange(DateTime startDay, DateTime endDay) async {
    var from = startDay;
    var to = endDay;
    if (to.isBefore(from)) {
      final swap = from;
      from = to;
      to = swap;
    }
    final startUtc = _venueMidnightUtc(_tz, from.year, from.month, from.day);
    final endUtc =
        _venueMidnightUtc(_tz, to.year, to.month, to.day).add(const Duration(days: 1));
    final blocks = (_data?['blocks'] as List?) ?? [];
    final ids = blocks
        .whereType<Map>()
        .where(_canRelease)
        .where((b) => b['releasedAt'] == null)
        .where((b) {
          final start = DateTime.tryParse('${b['startAt'] ?? ''}')?.toUtc();
          final end = DateTime.tryParse('${b['endAt'] ?? ''}')?.toUtc();
          if (start == null || end == null) return false;
          return start.isBefore(endUtc) && end.isAfter(startUtc);
        })
        .map((b) => b['id'] as String?)
        .whereType<String>()
        .toList();
    if (ids.isEmpty) {
      showGxSnack(context, 'No blocked dates in that range');
      return;
    }
    try {
      for (final id in ids) {
        await ref
            .read(hallRepositoryProvider)
            .releaseBlock(widget.business.id, id);
      }
      if (mounted) {
        showGxSnack(context, 'Released ${ids.length} block(s)');
      }
      if (mounted) await _load();
    } catch (e) {
      if (!mounted) return;
      showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
      _load();
    }
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final kolkata = _isKolkata(_tz);
    final tzLabel = kolkata
        ? ((_data?['timezoneLabel'] as String?) ??
            'Times shown in IST (Kolkata)')
        : 'Times shown in UTC ($_tz)';
    final blocks = (_data?['blocks'] as List?) ?? [];
    final reservations = (_data?['reservations'] as List?) ?? [];
    final activeBlocks = blocks
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .where((b) => b['releasedAt'] == null)
        .toList();
    final bookingRows = reservations
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Hall calendar'),
        actions: [
          if (!_operatorView)
            IconButton(
              tooltip: 'Booking settings',
              icon: const Icon(Icons.tune),
              onPressed: () async {
                await Navigator.of(context).push<void>(MaterialPageRoute(
                    builder: (_) => HallBookingSettingsScreen(
                        business: widget.business, hallId: widget.hallId)));
                if (mounted) await _load();
              },
            ),
          IconButton(
            tooltip: 'Refresh calendar',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _loadError != null
              ? GxNetworkError(error: _loadError,
                  title: 'Hall calendar unavailable', onRetry: _load)
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                BusinessSectionHeading(
                  icon: Icons.calendar_month_outlined,
                  title: widget.operatorHallName ?? widget.business.name,
                  subtitle: _operatorView
                      ? widget.business.name
                      : 'Availability and bookings',
                ),
                if (_operatorView)
                  ListTile(
                    leading: const Icon(Icons.inbox_outlined),
                    title: const Text('Assigned booking requests'),
                    subtitle: const Text('View only'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      await Navigator.push<void>(context, MaterialPageRoute(
                        builder: (_) => HallEnquiriesInboxScreen(
                          business: widget.business,
                          hallId: widget.hallId,
                          operatorHallName: widget.operatorHallName,
                        ),
                      ));
                      if (mounted) await _load();
                    },
                  ),
                const SizedBox(height: 10),
                Row(children: [
                  IconButton(
                    tooltip: 'Previous month',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () {
                      setState(() => _month = DateTime(_month.year, _month.month - 1));
                      _load();
                    },
                  ),
                  Expanded(child: Text(
                    DateFormat('MMMM yyyy').format(_month),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800),
                  )),
                  IconButton(
                    tooltip: 'Next month',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () {
                      setState(() => _month = DateTime(_month.year, _month.month + 1));
                      _load();
                    },
                  ),
                ]),
                Text(tzLabel, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 12),
                HallMonthGrid(
                  month: _month,
                  venueOffset: _venueOffset(_tz),
                  blocks: activeBlocks,
                  reservations: bookingRows,
                  onSelectDate: _chooseBlock,
                ),
                const Divider(height: 32),
                Text('Active blocks (${activeBlocks.length})',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                ...activeBlocks.map((b) {
                  return ListTile(
                    title: Text(
                        '${_venueStamp(b['startAt'])} → ${_venueStamp(b['endAt'])}'),
                    subtitle: Text('${b['reason']} · ${b['notes'] ?? ''}'),
                    trailing: _canRelease(b)
                        ? TextButton(
                            onPressed: () => _release(b['id'] as String),
                            child: const Text('Release'),
                          )
                        : const Tooltip(
                            message: 'Venue block managed by the owner',
                            child: Icon(Icons.lock_outline),
                          ),
                  );
                }),
                const SizedBox(height: 12),
                Text('Reservations (${reservations.length})',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                ...reservations.whereType<Map>().map((r) {
                  final m = Map<String, dynamic>.from(r);
                  return ListTile(
                    title: Text('${m['status']}: ${_venueStamp(m['startAt'])}'),
                    subtitle: Text('→ ${_venueStamp(m['endAt'])}'),
                  );
                }),
                const SizedBox(height: 16),
                GxButton(
                  label: 'Block a date range',
                  onTap: () async {
                    final range = await _pickRange();
                    if (range != null && mounted) {
                      await _blockDays(range.start, range.end);
                    }
                  },
                ),
                const SizedBox(height: 8),
                GxButton(
                  label: 'Release a date range',
                  onTap: () async {
                    final range = await _pickRange();
                    if (range != null && mounted) {
                      await _releaseRange(range.start, range.end);
                    }
                  },
                ),
                const SizedBox(height: 8),
                GxButton(
                  label: 'Block today (full day, venue TZ)',
                  onTap: () {
                    final today = _venueNow(_tz);
                    _blockDay(DateTime(today.year, today.month, today.day));
                  },
                ),
              ],
            ),
    );
  }
}
