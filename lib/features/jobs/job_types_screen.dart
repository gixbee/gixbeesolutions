import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/matching_repository.dart';
import '../../repositories/talent_repository.dart';
import '../../shared/widgets/gx_empty.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../billing/platform_plans_screen.dart';
import 'hiring_catalog.dart';
import 'job_matching_details_screen.dart';
import 'job_profile_card.dart';
import 'pending_payments_screen.dart';
import 'seeker_profile_wizard.dart';

/// Candidate career profiles (FRD: first 2 free Job Types, +₹50/mo after).
/// These prefs power Hire Employee matching — without them, employers cannot
/// notify you on the Alerts tab.
class JobTypesScreen extends ConsumerStatefulWidget {
  final VoidCallback? onCreatedHint;
  const JobTypesScreen({super.key, this.onCreatedHint});

  @override
  ConsumerState<JobTypesScreen> createState() => _JobTypesScreenState();
}

class _JobTypesScreenState extends ConsumerState<JobTypesScreen> {
  List<Map<String, dynamic>> _prefs = [];
  bool _loading = true;
  bool _openingMatchingDetails = false;
  bool? _matchingDetailsReady;
  final Set<String> _updatingPreferences = {};

  bool get _canMatch => !_loading && _matchingDetailsReady == true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final repository = ref.read(matchingRepositoryProvider);
      final list = await repository.listPreferences();
      bool? detailsReady;
      try {
        final details = await repository.jobMatchingDetails();
        detailsReady = details['ready'] == true;
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _prefs = list;
        _matchingDetailsReady = detailsReady;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showGxSnack(context, 'Could not load profiles: $e',
          type: GxSnackType.error);
    }
  }

  int get _freeProfiles => _prefs
      .where((profile) =>
          profile['isPaid'] != true && profile['requiresCareerPlan'] != true)
      .length;

  Future<void> _editMatchingDetails({bool allowEdit = true}) async {
    if (_openingMatchingDetails) return;
    setState(() => _openingMatchingDetails = true);
    try {
      final repository = ref.read(matchingRepositoryProvider);
      final details = await repository.jobMatchingDetails();
      if (!mounted) return;
      setState(() => _matchingDetailsReady = details['ready'] == true);
      if (_matchingDetailsReady == true && !allowEdit) return;
      final catalogue = await repository.hiringCatalogue();
      if (!mounted) return;
      final saved = await Navigator.push<Map<String, dynamic>>(
        context,
        MaterialPageRoute(
            builder: (_) => JobMatchingDetailsScreen(
                  details: details,
                  languages: (catalogue['languages'] as List? ?? [])
                      .whereType<Map>()
                      .map((row) => Map<String, dynamic>.from(row))
                      .toList(),
                )),
      );
      if (mounted && saved != null) {
        setState(() => _matchingDetailsReady = saved['ready'] == true);
      }
    } catch (_) {
      if (mounted) {
        showGxSnack(context, 'Could not load your job matching details.',
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _openingMatchingDetails = false);
    }
  }

  Future<void> _openForm({Map<String, dynamic>? existing}) async {
    final wasEmpty = _prefs.isEmpty;
    var profile = existing;
    // Legacy custom dates were saved on the shared talent profile.
    if (existing != null &&
        existing['noticePeriod'] == 'CUSTOM_DATE' &&
        existing['seekerDetails']?['availableOn'] == null &&
        existing['availableOn'] == null) {
      try {
        final talent = await ref.read(talentRepositoryProvider).getProfile();
        profile = {...existing, 'availableOn': talent['availableOn']};
      } catch (_) {}
    }
    while (true) {
      if (!mounted) return;
      final saved = profile;
      final changed = await Navigator.push<SeekerProfileResult>(
        context,
        MaterialPageRoute(
          builder: (_) => SeekerProfileWizard(
            existing: saved,
            freeSlotsLeft: (2 - _freeProfiles).clamp(0, 2),
          ),
        ),
      );
      if (mounted && (changed != null || _matchingDetailsReady != true)) {
        await _load();
        if (changed != null &&
            wasEmpty &&
            _prefs.isNotEmpty &&
            widget.onCreatedHint != null &&
            mounted) {
          showGxSnack(
            context,
            'Profile saved. Matching jobs are on the Jobs tab.',
            type: GxSnackType.success,
          );
        }
      }
      if (changed != SeekerProfileResult.createAnother) return;
      profile = null;
    }
  }

  Future<void> _delete(Map<String, dynamic> pref) async {
    final id = pref['id']?.toString();
    if (id == null) return;
    try {
      await ref.read(matchingRepositoryProvider).deletePreference(id);
      if (!mounted) return;
      showGxSnack(context, 'Profile removed', type: GxSnackType.success);
      _load();
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? (e.response!.data['message']?.toString() ?? e.message)
          : e.message;
      if (!mounted) return;
      showGxSnack(context, msg ?? 'Could not delete', type: GxSnackType.error);
    } catch (e) {
      if (!mounted) return;
      showGxSnack(context, '$e', type: GxSnackType.error);
    }
  }

  Future<void> _setPreferencePaused(
      Map<String, dynamic> pref, bool paused) async {
    final id = pref['id']?.toString();
    if (!_canMatch || id == null || _updatingPreferences.contains(id)) return;
    setState(() => _updatingPreferences.add(id));
    try {
      final saved =
          await ref.read(matchingRepositoryProvider).updatePreference(id, {
        'matchingPaused': paused,
      });
      if (!mounted) return;
      setState(() {
        _prefs = [
          for (final profile in _prefs)
            if (profile['id']?.toString() == id)
              {...profile, 'matchingPaused': saved['matchingPaused'] ?? paused}
            else
              profile,
        ];
      });
    } catch (_) {
      if (!mounted) return;
      showGxSnack(context, 'Could not update availability. Please try again.',
          type: GxSnackType.error);
    } finally {
      if (mounted) setState(() => _updatingPreferences.remove(id));
    }
  }

  Future<void> _confirmDelete(Map<String, dynamic> pref) async {
    final days = _daysUntilDeletable(pref);
    if (days > 0) {
      showGxSnack(
        context,
        'Profiles can be deleted $days day${days == 1 ? '' : 's'} after creation (anti-spam rule).',
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this profile?'),
        content: Text(
          'Remove "${pref['jobType']}" from your account? This cannot be undone.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) await _delete(pref);
  }

  int _daysUntilDeletable(Map<String, dynamic> pref) {
    final created = DateTime.tryParse(pref['createdAt']?.toString() ?? '');
    if (created == null) return 7;
    final unlock = created.add(const Duration(days: 7));
    final left = unlock.difference(DateTime.now()).inDays;
    return left < 0 ? 0 : left + (unlock.isAfter(DateTime.now()) ? 1 : 0);
  }

  Future<void> _openBilling(_BillingPage page) async {
    await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => page == _BillingPage.plans
              ? const PlatformPlansScreen(family: 'CAREER')
              : const PendingPaymentsScreen(),
        ));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final catalog =
        ref.watch(hiringCatalogProvider).value ?? HiringCatalog.fallback;
    final compact = MediaQuery.sizeOf(context).width < 380 ||
        MediaQuery.textScalerOf(context).scale(12) > 14;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        titleSpacing: Navigator.canPop(context) ? 0 : 16,
        title: const Text('Job Profiles',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
        actions: [
          if (!_loading)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: context.gxSuccessSurface,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Text(
                compact || _prefs.length > _freeProfiles
                    ? '$_freeProfiles/2 free'
                    : '$_freeProfiles/2 Profiles Used',
                semanticsLabel: '$_freeProfiles of 2 free profiles used',
                style: TextStyle(
                    color: context.gxSuccessInk,
                    fontSize: 12,
                    fontWeight: FontWeight.w800),
              ),
            ),
          PopupMenuButton<_BillingPage>(
            tooltip: 'Plans and payments',
            onSelected: _openBilling,
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: _BillingPage.plans, child: Text('Career plans')),
              PopupMenuItem(
                  value: _BillingPage.payments,
                  child: Text('Pending payments')),
            ],
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              notificationPredicate: (notification) =>
                  _updatingPreferences.isEmpty &&
                  defaultScrollNotificationPredicate(notification),
              onRefresh: _load,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                itemCount: _prefs.length + 2,
                itemBuilder: (_, index) {
                  if (index == 0) return _intro();
                  if (index > _prefs.length) {
                    return _prefs.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.only(top: 48),
                            child: GxEmptyState(
                              icon: Icons.badge_outlined,
                              title: 'No job profile yet',
                              message:
                                  'Create a profile to find suitable jobs.',
                              actionLabel: 'Create Profile',
                              onAction: () => _openForm(),
                            ),
                          )
                        : OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: context.gxSuccessInk,
                              backgroundColor: context.gxSuccessSurface,
                              side: BorderSide(color: context.gxSuccessInk),
                              minimumSize: const Size.fromHeight(52),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14)),
                            ),
                            icon: const Icon(Icons.add),
                            label: const Text('Add Another Job Profile',
                                style: TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.w800)),
                            onPressed: () => _openForm(),
                          );
                  }
                  final profile = _prefs[index - 1];
                  final id = profile['id']?.toString();
                  final saving = _updatingPreferences.contains(id);
                  return JobProfileCard(
                    key: ValueKey(id),
                    profile: profile,
                    catalog: catalog,
                    ready: _canMatch,
                    deleteInDays: _daysUntilDeletable(profile),
                    onChanged: saving || id == null || !_canMatch
                        ? null
                        : (enabled) => _setPreferencePaused(profile, !enabled),
                    onEdit: saving ? null : () => _openForm(existing: profile),
                    onDelete: saving ? null : () => _confirmDelete(profile),
                  );
                },
              ),
            ),
    );
  }

  Widget _intro() {
    final incomplete = _matchingDetailsReady == false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
            'Create and manage your job profiles to get matching work opportunities.',
            style: TextStyle(
                fontSize: 13, height: 1.35, color: context.gxMutedInk)),
        const SizedBox(height: 12),
        Material(
          color: context.gxSuccessSurface,
          shape: RoundedRectangleBorder(
            side:
                BorderSide(color: context.gxSuccessInk.withValues(alpha: .15)),
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            leading: Icon(Icons.manage_accounts_outlined,
                color: context.gxSuccessInk, size: 30),
            title: Text(
                incomplete
                    ? 'Complete now'
                    : _canMatch
                        ? 'Edit my details'
                        : 'Check matching details',
                style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(
                incomplete
                    ? 'Complete your job matching details to turn on matching and get alerts.'
                    : 'Personal information shared across all profiles',
                style: TextStyle(fontSize: 12, color: context.gxMutedInk)),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openingMatchingDetails
                ? null
                : () => _editMatchingDetails(allowEdit: !incomplete),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

enum _BillingPage { plans, payments }
