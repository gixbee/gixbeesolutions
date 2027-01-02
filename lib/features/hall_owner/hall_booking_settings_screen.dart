import 'hall_owner_availability.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import 'hall_access.dart';
import '../business/service_subscription_screen.dart';
import '../../shared/widgets/gx_snackbar.dart';

/// Hall-specific customer booking constraints. The package is always
/// reloaded immediately before saving to preserve the other pricing fields.
class HallBookingSettingsScreen extends HallAccessScreen {
  const HallBookingSettingsScreen({
    super.key,
    required super.business,
    required this.hallId,
    this.hallName,
  });
  final String hallId;
  final String? hallName;

  @override
  Widget buildVerified(Business current) => ServiceCalendarGate(
      business: current,
      child: _HallBookingSettings(
          business: current, hallId: hallId, hallName: hallName));
}

class _HallBookingSettings extends ConsumerStatefulWidget {
  const _HallBookingSettings({
    required this.business,
    required this.hallId,
    this.hallName,
  });
  final Business business;
  final String hallId;
  final String? hallName;

  @override
  ConsumerState<_HallBookingSettings> createState() =>
      _HallBookingSettingsScreenState();
}

class _HallBookingSettingsScreenState
    extends ConsumerState<_HallBookingSettings> {
  int _months = 6;
  int _notice = 3;
  bool _loading = true;
  bool _saving = false;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final data = await ref
          .read(hallRepositoryProvider)
          .getPackage(widget.business.id, widget.hallId);
      final pkg = data['package'] as Map?;
      if (!mounted) return;
      if (pkg == null) {
        setState(() {
          _loadError =
              'Save your hall package before editing booking settings.';
          _loading = false;
        });
        return;
      }
      setState(() {
        _months = (pkg['bookWindowMonths'] as num?)?.toInt() ?? 6;
        _notice = (pkg['minNoticeDays'] as num?)?.toInt() ?? 3;
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loadError = '$error';
          _loading = false;
        });
      }
    }
  }

  Future<void> _save() async {
    if (_saving || _loading) return;
    if (_notice > _months * 31) {
      showGxSnack(context, 'Minimum notice cannot exceed the booking window.',
          type: GxSnackType.error);
      return;
    }
    setState(() => _saving = true);
    try {
      final repo = ref.read(hallRepositoryProvider);
      final latest = await repo.getPackage(widget.business.id, widget.hallId);
      final raw = latest['package'];
      if (raw is! Map) throw StateError('Hall package is missing');
      final pkg = Map<String, dynamic>.from(raw);
      pkg['bookWindowMonths'] = _months;
      pkg['minNoticeDays'] = _notice;
      await repo.savePackage(widget.business.id, widget.hallId, pkg);
      if (!mounted) return;
      showGxSnack(context, 'Booking settings saved');
      Navigator.pop(context, true);
    } catch (error) {
      if (mounted &&
          await handleServiceRestriction(
              context, ref, widget.business, error)) {
        return;
      }
      if (mounted) {
        showGxSnack(context, 'Unable to save: $error', type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _choices(BuildContext context, String title, String prompt,
      List<int> values, int current, ValueChanged<int> onChange,
      {bool days = false}) {
    final items = {...values, current}.toList()..sort();
    String label(int n) => days && n == 0
        ? 'Same Day'
        : '$n ${days ? 'Day' : 'Month'}${n == 1 ? '' : 's'}';
    return HallPanel(children: [
      Text(title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      Text(prompt),
      LayoutBuilder(builder: (context, box) {
        final cols = box.maxWidth >= 300 &&
                MediaQuery.textScalerOf(context).scale(14) < 17
            ? 3
            : 2;
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final value in items)
            SizedBox(
                width: (box.maxWidth - 8 * (cols - 1)) / cols,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      backgroundColor: value == current
                          ? Theme.of(context).colorScheme.primaryContainer
                          : null,
                      side: BorderSide(
                          color: value == current
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.outlineVariant),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 10)),
                  onPressed: _saving ? null : () => onChange(value),
                  child: Semantics(
                      selected: value == current,
                      child: Text(label(value), textAlign: TextAlign.center)),
                )),
        ]);
      }),
      Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: days
                  ? Colors.blue.withValues(alpha: .09)
                  : Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(12)),
          child: Text(days
              ? current == 0
                  ? 'Customers can request a booking on the event date before the slot starts.'
                  : 'Customers must send requests at least ${label(current).toLowerCase()} before the event.'
              : 'Customers can book up to ${label(current).toLowerCase()} ahead from today.')),
    ]);
  }

  @override
  Widget build(BuildContext context) => HallCalendarPage(
      title: 'Booking Settings',
      footer: _loading || _loadError != null
          ? null
          : FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save booking settings')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Builder(
              builder: (context) =>
                  ListView(padding: const EdgeInsets.all(16), children: [
                    if (_loadError != null)
                      HallPanel(children: [
                        Text(_loadError!),
                        TextButton(
                            onPressed: _load, child: const Text('Retry')),
                      ])
                    else ...[
                      Text(widget.hallName ?? widget.business.name,
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 12),
                      _choices(
                          context,
                          'Customer Booking Window',
                          'How far in advance can customers book?',
                          const [3, 6, 9, 12, 18, 24],
                          _months,
                          (v) => setState(() => _months = v)),
                      const SizedBox(height: 14),
                      _choices(
                          context,
                          'Minimum Booking Notice',
                          'How soon can customers book?',
                          const [0, 1, 2, 3, 7],
                          _notice,
                          (v) => setState(() => _notice = v),
                          days: true),
                    ],
                  ])));
}
