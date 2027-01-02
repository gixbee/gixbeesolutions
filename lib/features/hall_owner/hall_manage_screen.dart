import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../business/service_subscription_screen.dart';
import 'hall_access.dart';
import 'hall_calendar_screen.dart';
import 'hall_enquiries_inbox_screen.dart';
import 'hall_listing_preview.dart';
import 'hall_operators_screen.dart';
import 'hall_owner_ui.dart';
import 'hall_package_wizard_screen.dart';
import 'hall_photos_screen.dart';

class HallManageScreen extends HallAccessScreen {
  const HallManageScreen({
    super.key,
    required super.business,
    required this.hallId,
  });
  final String hallId;

  @override
  Widget buildVerified(Business current) =>
      _HallManage(business: current, hallId: hallId);
}

class _HallManage extends ConsumerStatefulWidget {
  const _HallManage({
    required this.business,
    required this.hallId,
  });
  final Business business;
  final String hallId;

  @override
  ConsumerState<_HallManage> createState() => _HallManageScreenState();
}

class _HallManageScreenState extends ConsumerState<_HallManage> {
  Business get business => widget.business;
  String get id => widget.hallId;
  bool _settings = false;
  bool _pending = false;
  late Future<Map<String, dynamic>> _hall;

  @override
  void initState() {
    super.initState();
    _hall = _load();
  }

  Future<Map<String, dynamic>> _load() =>
      ref.read(hallRepositoryProvider).getHall(business.id, id);
  void _reload() {
    if (!mounted) return;
    setState(() {
      _hall = _load();
    });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => screen));
    _reload();
  }

  Future<void> _edit([HallPackageSection? section]) async {
    if (section == null &&
        !await allowServiceFeature(
            context, ref, business, ServiceFeature.packages)) {
      return;
    }
    if (mounted) {
      await _open(HallPackageWizardScreen(
          business: business, hallId: id, section: section));
    }
  }

  Future<void> _rename(String current) async {
    final key = GlobalKey<FormState>();
    var value = current;
    final name = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
              title: const Text('Edit hall name'),
              content: Form(
                  key: key,
                  child: TextFormField(
                      initialValue: current,
                      autofocus: true,
                      maxLength: 80,
                      decoration: const InputDecoration(labelText: 'Hall name'),
                      onChanged: (s) => value = s,
                      validator: (s) => (s ?? '').trim().length < 2
                          ? 'Enter at least 2 characters'
                          : null)),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () {
                      if (key.currentState!.validate()) {
                        Navigator.pop(dialog, value.trim());
                      }
                    },
                    child: const Text('Save')),
              ],
            ));
    if (!mounted || name == null || name == current) return;
    setState(() => _pending = true);
    try {
      await ref
          .read(hallRepositoryProvider)
          .patchHall(business.id, id, {'name': name, 'useHallName': true});
      _reload();
    } catch (_) {
      if (mounted) {
        showGxSnack(context, 'Could not rename this hall.',
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  Future<void> _archive(String name, bool draft) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
              title: Text(draft ? 'Remove draft?' : 'Remove hall?'),
              content: Text(
                  'Remove $name from this venue? Only halls without booking history or active calendar holds can be removed.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('Cancel')),
                FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('Remove')),
              ],
            ));
    if (!mounted || ok != true) return;
    setState(() => _pending = true);
    try {
      await ref.read(hallRepositoryProvider).archiveHall(business.id, id);
      if (!mounted) return;
      ref.invalidate(serviceSubscriptionProvider(business.id));
      Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _pending = false);
      showGxSnack(context,
          'Could not remove the hall. Check for bookings or calendar holds and try again.',
          type: GxSnackType.error);
    }
  }

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
      builder: (context) => PopScope(
          canPop: !_settings && !_pending,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && !_pending && _settings) {
              setState(() => _settings = false);
            }
          },
          child: Scaffold(
            appBar: AppBar(
                title: Text(_settings ? 'Business settings' : 'Manage hall')),
            body: SafeArea(
                child: FutureBuilder<Map<String, dynamic>>(
                    future: _hall,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return GxNetworkError(
                            title: 'Could not open this hall',
                            error: snapshot.error!,
                            onRetry: _reload);
                      }
                      if (!snapshot.hasData || _pending) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final hall = snapshot.requireData;
                      final name = hall['name'] as String? ?? 'Hall';
                      final draft = hall['packageSaved'] != true;
                      final capacity =
                          hall['package']?['capacity'] as Map? ?? const {};
                      final rename = HallMenuRow(
                          Icons.edit_outlined,
                          'Edit hall name',
                          'Change the name of this event space',
                          () => _rename(name));
                      final remove = HallMenuRow(
                          Icons.delete_outline,
                          draft ? 'Remove draft' : 'Remove hall',
                          draft
                              ? 'Discard this unfinished hall'
                              : 'Remove this hall if it has no booking history',
                          () => _archive(name, draft),
                          danger: true);
                      return ListView(
                          key: ValueKey(_settings),
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                          children: [
                            HallIdentity(name, business.name,
                                status: draft
                                    ? 'Setup required'
                                    : hall['listingActive'] == false
                                        ? 'Listing paused'
                                        : 'Active listing'),
                            if (draft) ...[
                              const SizedBox(height: 18),
                              OwnerPanel([
                                OwnerHeading('Finish setting up $name'),
                                const Text(
                                    'Your listing is not visible to customers until you save its package.')
                              ]),
                              const SizedBox(height: 12),
                              HallMenu([
                                rename,
                                HallMenuRow(
                                    Icons.task_alt,
                                    'Complete hall setup',
                                    'Continue with the event types and package',
                                    () => _edit()),
                                remove,
                              ]),
                            ] else if (_settings) ...[
                              ..._group('Listing & bookings', [
                                HallMenuRow(
                                    Icons.celebration_outlined,
                                    'Event types',
                                    'Choose which events you accept',
                                    () => _edit(HallPackageSection.events)),
                                HallMenuRow(
                                    Icons.payments_outlined,
                                    'Payment & policies',
                                    'Advance, due dates and refund rules',
                                    () => _edit(HallPackageSection.policies)),
                                HallMenuRow(
                                    Icons.photo_library_outlined,
                                    'Photos & gallery',
                                    'Manage photos customers see',
                                    () => _open(HallPhotosScreen(
                                        business: business, hallId: id))),
                              ]),
                              ..._group('Team access', [
                                HallMenuRow(
                                    Icons.groups_outlined,
                                    'Operators',
                                    'Manage staff access to this hall',
                                    () => _open(HallOperatorsScreen(
                                        business: business, hallId: id))),
                              ]),
                              const SizedBox(height: 18),
                              HallHistory(business.id, hallId: id),
                              ..._group('Hall management', [
                                rename,
                                HallMenuRow(
                                    Icons.workspace_premium_outlined,
                                    'Service plans',
                                    'Package, photo and operator limits',
                                    () => _open(ServiceSubscriptionScreen(
                                        business: business))),
                                remove,
                              ]),
                            ] else ...[
                              ..._group('Manage bookings', [
                                HallMenuRow(
                                    Icons.event_note_outlined,
                                    'Bookings',
                                    'Enquiries and reservations',
                                    () => _open(HallEnquiriesInboxScreen(
                                        business: business,
                                        hallId: id,
                                        halls: [hall]))),
                                HallMenuRow(
                                    Icons.calendar_month_outlined,
                                    'Calendar',
                                    'Manage dates and availability',
                                    () => _open(HallCalendarScreen(
                                        business: business, hallId: id))),
                              ]),
                              ..._group('Manage listing', [
                                HallMenuRow(
                                    Icons.currency_rupee,
                                    'Pricing & packages',
                                    'Slot times, prices, discounts and AC hours',
                                    () => _edit(HallPackageSection.pricing)),
                                HallMenuRow(
                                    Icons.account_balance_outlined,
                                    'Edit hall profile & amenities',
                                    '${capacity['seat'] ?? 0} seating · ${capacity['dine'] ?? 0} dining',
                                    () => _edit(HallPackageSection.venue)),
                                HallMenuRow(
                                    Icons.open_in_new,
                                    'View customer listing',
                                    'Preview your saved hall information',
                                    () => _open(HallListingPreview(
                                        business: business, hall: hall))),
                                HallMenuRow(
                                    Icons.settings_outlined,
                                    'Business settings',
                                    'Policies, event types, photos and operators',
                                    () => setState(() => _settings = true)),
                              ]),
                            ],
                          ]);
                    })),
          )));

  List<Widget> _group(String title, List<Widget> rows) => [
        const SizedBox(height: 18),
        OwnerHeading(title),
        const SizedBox(height: 9),
        HallMenu(rows)
      ];
}
