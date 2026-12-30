import '../../shared/widgets/module_route.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'find_job_module.dart';
import 'job_contact_consent.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/hiring_repository.dart';
import '../../repositories/matching_repository.dart';
import '../../services/hiring_offer_refresh.dart';
import '../../shared/models/job_post.dart' show CandidateApplicationStatus;
import 'live_offer_detail_screen.dart';
import 'matched_job_actions.dart' show isUnavailableOffer, refreshCandidateOffers;
import 'hiring_catalog.dart';
import 'hiring_flow.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_empty.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../business/hiring_location_pay.dart'
    show workModesLabel, workSchedulesLabel, workLocationLabel, workModeApplicable;
import '../messages/job_chat_screen.dart';

/// Smart Hiring alerts — Interested / Not Interested + employer decisions.
/// Counterpart to List My Business → Hire Employee matching.
class HiringOffersScreen extends ConsumerStatefulWidget {
  /// Jump to Profiles tab — required before employers can match you.
  final VoidCallback? onGoToProfiles;

  final ValueChanged<String?>? onOpenApplication;

  const HiringOffersScreen({
    super.key,
    this.onGoToProfiles,
    this.onOpenApplication,
  });

  @override
  ConsumerState<HiringOffersScreen> createState() => _HiringOffersScreenState();
}

class _HiringOffersScreenState extends ConsumerState<HiringOffersScreen>
    with WidgetsBindingObserver {
  List<Map<String, dynamic>> _offers = [];
  bool _loading = true;
  String _filter = 'All';
  int _prefCount = 0;
  final Set<String> _updatingSaved = {};
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() => _loading = true);
    try {
      final repo = ref.read(matchingRepositoryProvider);
      final list = await repo.listOffers();
      var prefs = <Map<String, dynamic>>[];
      try {
        prefs = await repo.listPreferences();
      } catch (_) {}
      if (!mounted || generation != _generation) return;
      setState(() {
        _offers = list;
        _prefCount = prefs.length;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      // Never restore actionable cached offers after an eligibility change.
      setState(() {
        _offers = _offers.where((offer) => offer['open'] != true ||
            offer['response'] == 'INTERESTED' || offer['applicationId'] != null).toList();
        _loading = false;
      });
      showGxSnack(context, 'Could not load offers: $e',
          type: GxSnackType.error);
    }
  }

  List<Map<String, dynamic>> get _filtered {
    switch (_filter) {
      case 'New':
        return _offers.where(_isNewInvite).toList();
      case 'Saved':
        return _offers.where((offer) => _savedUntil(offer) != null).toList();
      case 'Interested':
        return _offers
            .where((o) => o['response'] == 'INTERESTED')
            .toList();
      case 'Closed':
        return _offers
            .where((o) =>
                o['response'] == 'NOT_INTERESTED' ||
                o['decision'] == 'REJECTED' ||
                o['decision'] == 'HIRED')
            .toList();
      default:
        return _offers;
    }
  }

  bool _isNewInvite(Map<String, dynamic> offer) {
    final response = offer['response']?.toString() ?? '';
    if (response == 'INTERESTED' || response == 'NOT_INTERESTED') return false;
    if (offer['decision'] == 'REJECTED' || offer['decision'] == 'HIRED') return false;
    return offer['open'] == true && _savedUntil(offer) == null;
  }

  DateTime? _savedUntil(Map<String, dynamic> offer) {
    final until = DateTime.tryParse(offer['savedUntil']?.toString() ?? '');
    return offer['open'] == true && until != null && until.isAfter(DateTime.now())
        ? until
        : null;
  }

  Future<void> _setSaved(String requestId, {required bool saved}) async {
    if (_updatingSaved.contains(requestId)) return;
    setState(() => _updatingSaved.add(requestId));
    try {
      await ref.read(matchingRepositoryProvider).setOfferSaved(requestId, saved: saved);
      if (!mounted) return;
      if (saved) setState(() => _filter = 'Saved');
      await _load();
    } on DioException catch (error) {
      if (!mounted) return;
      if (isUnavailableOffer(error)) {
        refreshCandidateOffers(ref, closedRequestId: requestId);
      }
      final body = error.response?.data;
      showGxSnack(
        context,
        body is Map && body['message'] is String
            ? body['message'] as String
            : 'Could not update the saved alert',
        type: GxSnackType.error,
      );
    } finally {
      if (mounted) setState(() => _updatingSaved.remove(requestId));
    }
  }

  Future<bool> _confirmProfile(Map<String, dynamic> offer) async {
    final company = offer['businessName'] ?? 'this employer';
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Share your profile?'),
            scrollable: true,
            content: Text('Share your matching job profile with $company for this position. Your contact details stay private unless you choose to share them separately.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Share profile'),
              ),
            ],
          ),
        ) ??
        false;
  }

  ValueChanged<String?> get _openApplication =>
      widget.onOpenApplication ?? FindJobModule.applicationOpener(context);

  Future<void> _respond(Map<String, dynamic> offer, bool interested) async {
    final requestId = offer['requestId']?.toString();
    if (requestId == null) return;
    if (interested && !await _confirmProfile(offer)) return;
    if (!mounted) return;
    try {
      await ref.read(matchingRepositoryProvider).respondToOffer(
            requestId,
            interested: interested,
          );
      if (!mounted) return;
      refreshCandidateOffers(ref);
      showGxSnack(
        context,
        interested ? 'Marked Interested' : 'Alert skipped',
        type: GxSnackType.success,
      );
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? (e.response!.data['message']?.toString() ?? e.message)
          : e.message;
      if (!mounted) return;
      if (isUnavailableOffer(e)) _load();
      showGxSnack(context, msg ?? 'Could not respond',
          type: GxSnackType.error);
    }
  }

  Future<void> _progressAction(Map<String, dynamic> offer, String action) async {
    final interestId = offer['id']?.toString();
    if (interestId == null || interestId.isEmpty) return;
    if (action == 'accept-invite' && !await _confirmProfile(offer)) return;
    if (!mounted) return;
    try {
      await ref
          .read(matchingRepositoryProvider)
          .updateApplication(interestId, action, {
            if (offer['revision'] != null) 'revision': offer['revision'],
          });
      if (!mounted) return;
      showGxSnack(context, 'Updated', type: GxSnackType.success);
      if (action == 'accept-invite') {
        refreshCandidateOffers(ref);
      } else {
        _load();
      }
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? (e.response!.data['message']?.toString() ?? e.message)
          : e.message;
      if (!mounted) return;
      if (isUnavailableOffer(e)) _load();
      showGxSnack(context, msg ?? 'Could not update', type: GxSnackType.error);
    }
  }

  Widget _offerCard({required VoidCallback? onTap, required Widget child}) {
    final radius = BorderRadius.circular(16);
    return Material(
      color: context.gx.card,
      borderRadius: radius,
      child: InkWell(onTap: onTap, borderRadius: radius, child: child),
    );
  }

  String _statusLabel(Map<String, dynamic> o) {
    final stage = o['applicationStatus']?.toString() ?? hiringPipelineLabel(
      response: o['response']?.toString() ?? 'PENDING',
      decision: o['decision']?.toString() ?? 'PENDING',
      progress: {
        'invited': o['invited'] == true,
        'stage': o['pipelineStage'],
        'contactShared': o['contactShared'] == true,
      },
    ).replaceAll('_', ' ');
    if (o['response'] != 'INTERESTED' || stage == 'WITHDRAWN') return stage;
    return CandidateApplicationStatus.fromCode(stage).label;
  }

  Color _statusColor(Map<String, dynamic> o) {
    final d = o['decision']?.toString();
    if (d == 'HIRED' || d == 'SHORTLISTED') return context.gxSuccessInk;
    if (d == 'REJECTED') return GixbeeTheme.brandRed;
    if (o['response'] == 'INTERESTED') return context.gxWarningInk;
    if (o['open'] == true) return GixbeeTheme.brandOrange;
    return context.gx.ink.withValues(alpha: 0.45);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(hiringOfferRefreshProvider, (_, hint) {
      if (hint != null) _load();
    });
    final catalog =
        ref.watch(hiringCatalogProvider).value ?? HiringCatalog.fallback;
    final filters = ['All', 'New', 'Saved', 'Interested', 'Closed'];
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text(
              'Invites',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: context.gx.ink,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              'Review invitations from verified employers before sharing your profile.',
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: context.gx.ink.withValues(alpha: 0.55),
              ),
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final f in filters)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(f),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: _filtered.isEmpty
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              const SizedBox(height: 80),
                              GxEmptyState(
                                icon: Icons.notifications_active_outlined,
                                title: _filter == 'Saved'
                                    ? 'No saved alerts'
                                    : _prefCount == 0
                                    ? 'No job profile yet'
                                    : 'No invites yet',
                                message: _filter == 'Saved'
                                    ? 'Use Later on an open alert to save it here.'
                                    : _prefCount == 0
                                    ? 'Create a profile so employers can invite you.'
                                    : 'Invitations from verified employers will appear here.',
                                actionLabel: _prefCount == 0 &&
                                        widget.onGoToProfiles != null
                                    ? 'Go to Profile'
                                    : null,
                                onAction: _prefCount == 0
                                    ? widget.onGoToProfiles
                                    : null,
                              ),
                            ],
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                            itemCount: _filtered.length,
                            itemBuilder: (_, i) {
                              final o = _filtered[i];
                              final savedUntil = _savedUntil(o);
                              final requestId = o['requestId'] as String?;
                              final boardInvite = o['boardInvite'] == true;
                              final applicationId = (boardInvite
                                      ? o['applicationId']
                                      : o['response'] == 'INTERESTED' ? o['id'] : null)
                                  ?.toString();
                              final viewApplication = applicationId == null || applicationId.isEmpty
                                  ? null
                                  : () => _openApplication(applicationId);
                              final openOffer = !boardInvite &&
                                  requestId != null &&
                                  o['open'] == true &&
                                  o['response'] == 'PENDING';
                              final contact = pendingJobContact(
                                interestId: o['id']?.toString(),
                                chatId: o['jobChatId']?.toString(),
                                employer: o['businessName']?.toString(),
                                revision: (o['revision'] as num?)?.toInt(),
                                canChat: !boardInvite && o['canChat'] == true &&
                                    hiringCanChat(
                                      response: o['response']?.toString() ?? 'PENDING',
                                      decision: o['decision']?.toString() ?? 'PENDING',
                                    ),
                                requested: o['contactRequested'] == true,
                                shared: o['contactShared'] == true,
                              );
                              final salaryLine = formatOfferSalary(o);
                              final arrangements = workModesLabel(o);
                              final location = workLocationLabel(o['location'],
                                  applicable: workModeApplicable(o));
                              final terms = o['hiringTerms'] as Map?;
                              final empLabel = catalog
                                  .labelForCode(o['employmentType']?.toString());
                              final notified = DateTime.tryParse(
                                  o['notifiedAt']?.toString() ?? '');
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: _offerCard(
                                  onTap: viewApplication,
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '${o['jobType'] ?? 'Opening'}',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w800,
                                                  fontSize: 16,
                                                  color: context.gx.ink,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: Text(
                                                _statusLabel(o),
                                                textAlign: TextAlign.end,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                  color: _statusColor(o),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        if ((o['description'] ?? '').toString().trim().isNotEmpty) ...[
                                          Text(
                                            '${o['description']}',
                                            style: TextStyle(
                                              fontSize: 13,
                                              height: 1.35,
                                              color: context.gx.ink.withValues(alpha: 0.75),
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                        ],
                                        Text(
                                          [
                                            if ((o['businessName'] ?? '')
                                                .toString()
                                                .isNotEmpty)
                                              '${o['businessName']}',
                                            if (empLabel.isNotEmpty) empLabel,
                                            if (salaryLine.isNotEmpty) salaryLine,
                                            if (arrangements != null) arrangements,
                                            if (workSchedulesLabel(terms ?? o)
                                                case final String schedule) schedule,
                                            if (terms?['accommodation'] == true) 'Accommodation provided',
                                            if (terms?['food'] == true) 'Food provided',
                                            if (location.isNotEmpty && location != arrangements)
                                              location,
                                            if (notified != null)
                                              DateFormat.MMMd()
                                                  .add_jm()
                                                  .format(notified.toLocal()),
                                          ].where((s) => s.isNotEmpty).join(' · '),
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: context.gx.ink
                                                .withValues(alpha: 0.55),
                                          ),
                                        ),
                                        if (savedUntil != null)
                                          Text(
                                            'Saved until ${DateFormat.MMMd().add_jm().format(savedUntil.toLocal())}',
                                            style: Theme.of(context).textTheme.bodySmall,
                                          ),
                                        if ((o['skills'] as List?)
                                                ?.isNotEmpty ==
                                            true) ...[
                                          const SizedBox(height: 8),
                                          Text(
                                            (o['skills'] as List).join(', '),
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: context.gx.ink
                                                  .withValues(alpha: 0.5),
                                            ),
                                          ),
                                        ],
                                        if (openOffer ||
                                            (boardInvite &&
                                                o['open'] == true &&
                                                o['applicationId'] == null &&
                                                o['response'] != 'INTERESTED')) ...[
                                          const SizedBox(height: 12),
                                          GxButton(
                                            label: 'View job',
                                            filled: false,
                                            accent: GixbeeTheme.accentGreen,
                                            onTap: () async {
                                              if (requestId != null) {
                                                final shared = await openLiveOfferDetail(context, requestId,
                                                    onOpenApplications: _openApplication);
                                                if (mounted && shared != true) _load();
                                                return;
                                              }
                                              final jobId = o['jobId']?.toString();
                                              if (jobId == null || jobId.isEmpty) return;
                                              try {
                                                final job = await ref.read(hiringRepositoryProvider).getJob(jobId);
                                                if (!context.mounted) return;
                                                final shared = await Navigator.push<bool>(
                                                  context,
                                                  ModuleRoute.findJob(builder: (_) => LiveOfferDetailScreen.board(
                                                    boardJob: job,
                                                    onOpenApplications: _openApplication,
                                                  )),
                                                );
                                                if (shared == true) return;
                                              } on DioException {
                                                if (!context.mounted) return;
                                                showGxSnack(context, 'This job is unavailable. Please refresh your invites.');
                                              }
                                              if (mounted) _load();
                                            },
                                          ),
                                        ],
                                        if (!boardInvite && o['invited'] == true &&
                                            o['response'] == 'PENDING') ...[
                                          const SizedBox(height: 8),
                                          Text(
                                            'This employer invited you to chat.',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: context.gx.ink
                                                  .withValues(alpha: 0.6),
                                            ),
                                          ),
                                        ],
                                        if (o['jobChatId'] != null) ...[
                                          const SizedBox(height: 12),
                                          GxButton(
                                            label: 'Open chat',
                                            filled: false,
                                            accent: context.gxSuccessInk,
                                            onTap: () async {
                                              await Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) => JobChatScreen(
                                                    jobChatId: '${o['jobChatId']}',
                                                  ),
                                                ),
                                              );
                                              if (mounted) _load();
                                            },
                                          ),
                                        ],
                                        if (viewApplication != null) ...[
                                          const SizedBox(height: 8),
                                          GxButton(
                                            label: 'View Application',
                                            filled: false,
                                            onTap: viewApplication,
                                          ),
                                          if (contact != null) ...[
                                            const SizedBox(height: 8),
                                            ShareJobContactButton(
                                              request: contact,
                                              onRefresh: _load,
                                            ),
                                            const SizedBox(height: 8),
                                            GxButton(
                                              label: 'Keep contact locked',
                                              filled: false,
                                              onTap: () => _progressAction(
                                                  o, 'decline-contact'),
                                            ),
                                          ],
                                        ],
                                        if (openOffer && o['invited'] == true) ...[
                                          const SizedBox(height: 14),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: GxButton(
                                                  label: 'Skip',
                                                  filled: false,
                                                  onTap: () =>
                                                      _respond(o, false),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: GxButton(
                                                  label: 'Accept invite',
                                                  onTap: () => _progressAction(
                                                      o, 'accept-invite'),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ] else if (!boardInvite && o['response'] == 'PENDING' &&
                                            o['invited'] == true) ...[
                                          const SizedBox(height: 14),
                                          Text(
                                            'This opening is closed',
                                            style: TextStyle(
                                              color: context.gx.ink
                                                  .withValues(alpha: 0.6),
                                            ),
                                          ),
                                        ] else if (openOffer) ...[
                                          const SizedBox(height: 14),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: GxButton(
                                                  label: 'Skip',
                                                  filled: false,
                                                  onTap: () =>
                                                      _respond(o, false),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: GxButton(
                                                  label: "I'm Interested",
                                                  onTap: () =>
                                                      _respond(o, true),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                        if (openOffer)
                                          TextButton.icon(
                                            icon: Icon(savedUntil == null
                                                ? Icons.schedule
                                                : Icons.bookmark_remove_outlined),
                                            label: Text(savedUntil == null
                                                ? 'Later'
                                                : 'Remove from saved'),
                                            onPressed: _updatingSaved.contains(requestId)
                                                ? null
                                                : () => _setSaved(requestId, saved: savedUntil == null),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}
