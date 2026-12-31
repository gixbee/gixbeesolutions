import '../../shared/widgets/module_route.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/matching_repository.dart';
import '../../repositories/talent_repository.dart';
import '../../shared/widgets/gx_empty.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../billing/platform_plans_screen.dart';
import 'find_job_module.dart';
import 'hiring_catalog.dart';
import 'job_matching_details_screen.dart';
import 'job_profile_card.dart';
import 'job_profile_details_screen.dart';
import 'job_profile_info.dart';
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
        ModuleRoute.findJob(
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

  Future<bool> _openForm({Map<String, dynamic>? existing}) async {
    final wasEmpty = _prefs.isEmpty;
    var profile = existing;
    var savedAny = false;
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
      if (!mounted) return savedAny;
      final saved = profile;
      final changed = await Navigator.push<SeekerProfileResult>(
        context,
        ModuleRoute.findJob(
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
      savedAny = savedAny || changed != null;
      if (changed != SeekerProfileResult.createAnother) return savedAny;
      profile = null;
    }
  }

  Future<bool> _delete(Map<String, dynamic> pref) async {
    final id = pref['id']?.toString();
    if (id == null) return false;
    try {
      await ref.read(matchingRepositoryProvider).deletePreference(id);
      if (!mounted) return true;
      showGxSnack(context, 'Profile removed', type: GxSnackType.success);
      await _load();
      return true;
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? (e.response!.data['message']?.toString() ?? e.message)
          : e.message;
      if (!mounted) return false;
      showGxSnack(context, msg ?? 'Could not delete', type: GxSnackType.error);
    } catch (e) {
      if (!mounted) return false;
      showGxSnack(context, '$e', type: GxSnackType.error);
    }
    return false;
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

  Future<bool> _confirmDelete(Map<String, dynamic> pref) async {
    final days = _daysUntilDeletable(pref);
    if (days > 0) {
      showGxSnack(
        context,
        'You can delete this profile in $days day${days == 1 ? '' : 's'}.',
      );
      return false;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this profile?'),
        content: Text(
          'Remove "${pref['positionLabel'] ?? pref['jobType']}" from your account? This cannot be undone.',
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
    return ok == true && mounted && await _delete(pref);
  }

  int _daysUntilDeletable(Map<String, dynamic> pref) {
    final created = DateTime.tryParse(pref['createdAt']?.toString() ?? '');
    if (created == null) return 7;
    final unlock = created.add(const Duration(days: 7));
    final remaining = unlock.difference(DateTime.now());
    return remaining.isNegative
        ? 0
        : (remaining.inMilliseconds / Duration.millisecondsPerDay).ceil();
  }

  void _view(JobProfileInfo info) {
    Navigator.push<void>(
        context,
        ModuleRoute.findJob(
          builder: (_) => JobProfileDetailsScreen(
            info: info,
            deleteInDays: _daysUntilDeletable(info.profile),
            onEdit: () => _openForm(existing: info.profile),
            onDelete: () => _confirmDelete(info.profile),
          ),
        ));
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
    return Scaffold(
      backgroundColor: context.gx.card,
      appBar: jobProfileBar(
        context,
        actions: [
          IconButton(
            tooltip: 'Job invitations',
            onPressed: () => FindJobModule.openInvitations(context),
            icon: const Icon(Icons.notifications_none_rounded),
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
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
                itemCount: _prefs.isEmpty ? 2 : _prefs.length + 1,
                itemBuilder: (_, index) {
                  if (index == 0) return _intro();
                  if (_prefs.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.only(top: 24),
                      child: GxEmptyState(
                        icon: Icons.badge_outlined,
                        title: 'No job profile yet',
                        message: 'Create a profile to find suitable jobs.',
                      ),
                    );
                  }
                  final profile = _prefs[index - 1];
                  final info =
                      JobProfileInfo(profile, catalog, ready: _canMatch);
                  final id = profile['id']?.toString();
                  final saving = _updatingPreferences.contains(id);
                  return JobProfileCard(
                    key: ValueKey(id),
                    info: info,
                    onView: saving ? null : () => _view(info),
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
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: context.gx.onAccent,
            backgroundColor: GixbeeTheme.greenAction,
            side: BorderSide.none,
            minimumSize: const Size.fromHeight(48),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          icon: const Icon(Icons.add),
          label: Text(
            _prefs.isEmpty ? 'Create Profile' : 'Add Another Job Profile',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          onPressed: _loading ? null : () => _openForm(),
        ),
      ),
    );
  }

  Widget _intro() {
    final incomplete = _matchingDetailsReady == false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text('Job Profiles',
                style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w900,
                    color: context.gx.ink,
                    letterSpacing: -.5)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                  color: GixbeeTheme.greenAction,
                  borderRadius: BorderRadius.circular(20)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.workspace_premium_outlined,
                    color: context.gx.onAccent, size: 16),
                const SizedBox(width: 4),
                Text('$_freeProfiles/2 Free',
                    semanticsLabel: '$_freeProfiles of 2 free profiles used',
                    style: TextStyle(
                        color: context.gx.onAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.w800)),
              ]),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
            'Create and manage your job profiles to get matching work opportunities.',
            style: TextStyle(
                fontSize: 13, height: 1.35, color: context.gxMutedInk)),
        const SizedBox(height: 8),
        Material(
          color: context.gxSuccessSurface,
          shape: RoundedRectangleBorder(
            side:
                BorderSide(color: context.gxSuccessInk.withValues(alpha: .15)),
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            dense: true,
            minLeadingWidth: 28,
            horizontalTitleGap: 8,
            visualDensity: const VisualDensity(vertical: -2),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            leading: Icon(Icons.manage_accounts_outlined,
                color: context.gxSuccessInk, size: 26),
            title: Text(
                incomplete
                    ? 'Complete now'
                    : _canMatch
                        ? 'Edit my details'
                        : 'Check matching details',
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: context.gxSuccessInk)),
            subtitle: Text(
                incomplete
                    ? 'Complete your job matching details to turn on matching and get alerts.'
                    : 'Personal information shared across all profiles',
                style: TextStyle(
                    fontSize: 11.5,
                    height: 1.2,
                    letterSpacing: 0,
                    color: context.gxMutedInk)),
            trailing: Icon(Icons.chevron_right, color: context.gxSuccessInk),
            onTap: _openingMatchingDetails
                ? null
                : () => _editMatchingDetails(allowEdit: !incomplete),
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

enum _BillingPage { plans, payments }
