import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/hiring_repository.dart';
import '../../repositories/matching_repository.dart';
import '../../services/hiring_offer_refresh.dart';
import '../../shared/models/job_post.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import '../../theme.dart';
import '../business/hiring_location_pay.dart'
    show
        workModesLabel,
        workSchedulesLabel,
        workLocationLabel,
        workModeApplicable;
import 'find_job_module.dart';
import 'hiring_catalog.dart';
import 'live_offer_detail_screen.dart';
import 'matched_job_actions.dart'
    show isUnavailableOffer, refreshCandidateOffers;

typedef _Offer = Map<String, dynamic>;

String _key(_Offer offer) => offer['boardInvite'] == true
    ? 'board-${offer['jobId']}'
    : 'live-${offer['requestId']}';

// Load only while expanded. Answered offers belong to the application tracker.
final pendingJobInvitationsProvider = FutureProvider.autoDispose((ref) async {
  ref.watch(hiringOfferRefreshProvider);
  final offers = await ref.watch(matchingRepositoryProvider).listOffers();
  final seen = <String>{};
  return offers.where((offer) {
    if (offer['open'] != true || offer['applicationId'] != null) return false;
    final board = offer['boardInvite'] == true;
    final response = offer['response'];
    if (response != 'PENDING' && !(board && response == null)) return false;
    final id = offer[board ? 'jobId' : 'requestId'];
    return id is String && id.isNotEmpty && seen.add(_key(offer));
  }).toList();
});

/// An inline, lazily built section of Applications. Invitations never contribute
/// to the counts or date filters for submitted applications.
class ApplicationInvitations extends ConsumerWidget {
  const ApplicationInvitations({
    super.key,
    required this.applications,
    required this.focusJobId,
    required this.onClose,
    required this.onApplied,
    this.onGoToProfiles,
  });

  final List<JobApplication> applications;
  final String? focusJobId;
  final VoidCallback onClose;
  final VoidCallback onApplied;
  final VoidCallback? onGoToProfiles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final result = ref.watch(pendingJobInvitationsProvider);
    final submitted = {
      for (final app in applications)
        app.jobPost.requestId == null
            ? 'board-${app.jobPost.id}'
            : 'live-${app.jobPost.requestId}'
    };
    // Never allow a stale response to reopen an already submitted job.
    final pending = <_Offer>[
      if (!result.isLoading && result is AsyncData<List<_Offer>>)
        for (final offer in result.value)
          if (!submitted.contains(_key(offer))) offer,
    ];
    final target = focusJobId == null
        ? -1
        : pending.indexWhere((offer) => _key(offer) == 'board-$focusJobId');
    if (target > 0) pending.insert(0, pending.removeAt(target));

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      sliver: SliverList.builder(
        itemCount: pending.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(children: [
              Row(children: [
                Expanded(
                    child: Text('Employer invitations',
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: context.gx.ink))),
                IconButton(
                    tooltip: 'Close invitations',
                    onPressed: onClose,
                    icon: const Icon(Icons.keyboard_arrow_up_rounded)),
              ]),
              if (result.isLoading)
                const LinearProgressIndicator()
              else if (result.hasError)
                TextButton(
                    onPressed: () =>
                        ref.invalidate(pendingJobInvitationsProvider),
                    child: const Text('Could not load invitations. Retry'))
              else if (focusJobId != null && target < 0)
                const Text('This invitation is no longer available.')
              else if (pending.isEmpty) ...[
                const Text('No pending invitations'),
                if (onGoToProfiles != null)
                  TextButton(
                      onPressed: onGoToProfiles,
                      child: const Text('Go to Profile')),
              ],
            ]);
          }
          final offer = pending[index - 1];
          return _InvitationCard(
            key: ValueKey('invitation-${_key(offer)}'),
            offer: offer,
            highlighted: target >= 0 && index == 1,
            onApplied: onApplied,
          );
        },
      ),
    );
  }
}

class _InvitationCard extends ConsumerStatefulWidget {
  const _InvitationCard(
      {super.key,
      required this.offer,
      required this.highlighted,
      required this.onApplied});

  final _Offer offer;
  final bool highlighted;
  final VoidCallback onApplied;

  @override
  ConsumerState<_InvitationCard> createState() => _InvitationCardState();
}

class _InvitationCardState extends ConsumerState<_InvitationCard> {
  bool _busy = false;
  _Offer get offer => widget.offer;
  bool get board => offer['boardInvite'] == true;
  String get company => offer['businessName']?.toString().trim() ?? '';

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      final unavailable = isUnavailableOffer(error) ||
          (error is DioException && error.response?.statusCode == 400);
      if (unavailable) refreshCandidateOffers(ref);
      showGxSnack(
          context,
          unavailable
              ? 'This job is no longer available.'
              : 'Could not update this invitation. Please try again.',
          type: GxSnackType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _view() async {
    final open = FindJobModule.applicationOpener(context);
    final bool? shared;
    if (board) {
      final job =
          await ref.read(hiringRepositoryProvider).getJob(offer['jobId']);
      if (!mounted) return;
      if (job.id != offer['jobId'] || job.requestId != null) {
        ref.invalidate(pendingJobInvitationsProvider);
        showGxSnack(context, 'This job is no longer available.');
        return;
      }
      shared = await Navigator.push<bool>(
          context,
          ModuleRoute.findJob(
            builder: (_) => LiveOfferDetailScreen.board(
                boardJob: job, onOpenApplications: open),
          ));
    } else {
      shared = await openLiveOfferDetail(context, offer['requestId'],
          onOpenApplications: open);
    }
    if (!mounted) return;
    if (shared == true) {
      widget.onApplied();
    } else {
      ref.invalidate(pendingJobInvitationsProvider);
    }
  }

  Future<void> _respond(bool interested) async {
    final current = offer;
    if (interested) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Share your profile?'),
          scrollable: true,
          content: Text(
              'Share your matching job profile with ${company.isEmpty ? "this employer" : company} for this position. Your contact details stay private unless you choose to share them separately.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Share profile')),
          ],
        ),
      );
      if (!mounted || confirmed != true || current != offer) return;
    }
    final matching = ref.read(matchingRepositoryProvider);
    if (board) {
      // Board jobs require choosing the matching profile in Job Details.
      await ref
          .read(hiringRepositoryProvider)
          .notInterested(current['jobId'], null);
    } else if (interested && current['invited'] == true) {
      await matching.updateApplication(current['id'], 'accept-invite', {
        if (current['revision'] != null) 'revision': current['revision'],
      });
    } else {
      await matching.respondToOffer(current['requestId'],
          interested: interested);
    }
    if (!mounted) return;
    refreshCandidateOffers(ref);
    if (interested) widget.onApplied();
    showGxSnack(
        context,
        interested
            ? 'Your profile has been shared with the employer.'
            : 'Invitation skipped',
        type: GxSnackType.success);
  }

  Future<void> _save(bool saved) async {
    await ref
        .read(matchingRepositoryProvider)
        .setOfferSaved(offer['requestId'], saved: saved);
    if (mounted) ref.invalidate(pendingJobInvitationsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    final savedUntil = DateTime.tryParse(offer['savedUntil']?.toString() ?? '');
    final saved = savedUntil != null && savedUntil.isAfter(DateTime.now());
    final notified = DateTime.tryParse(offer['notifiedAt']?.toString() ?? '');
    final mode = workModesLabel(offer);
    final location = workLocationLabel(offer['location'],
        applicable: workModeApplicable(offer));
    final terms = offer['hiringTerms'] as Map? ?? offer;
    final pay = formatOfferSalary(offer);
    final employment =
        HiringCatalog.fallback.labelForCode(offer['employmentType']);
    final date = DateFormat('MMM d, h:mm a');
    final details = [
      if (employment.isNotEmpty) employment,
      if (pay.isNotEmpty) pay,
      if (mode != null) mode,
      if (workSchedulesLabel(terms) case final String schedule) schedule,
      if (terms['accommodation'] == true) 'Accommodation provided',
      if (terms['food'] == true) 'Food provided',
      if (location.isNotEmpty && location != mode) location,
      if (notified != null) date.format(notified.toLocal()),
    ];
    final skip = TextButton(
      onPressed: _busy ? null : () => _run(() => _respond(false)),
      child: const Text('Skip'),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: widget.highlighted ? context.gxSuccessSurface : context.gx.card,
        border:
            Border.all(color: widget.highlighted ? green : context.gx.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
              child: Text(offer['jobType'] ?? 'Job invitation',
                  style: TextStyle(
                      color: context.gx.ink,
                      fontWeight: FontWeight.w800,
                      fontSize: 17))),
          Text(saved ? 'Saved' : 'Pending',
              style: TextStyle(
                  color: saved ? green : context.gxWarningInk,
                  fontWeight: FontWeight.w700)),
        ]),
        if (company.isNotEmpty)
          Text(company,
              style: TextStyle(
                  color: context.gx.ink, fontWeight: FontWeight.w600)),
        if (details.isNotEmpty)
          Text(details.join(' · '),
              style: TextStyle(color: context.gxMutedInk)),
        if (saved) Text('Saved until ${date.format(savedUntil.toLocal())}'),
        if (!board && offer['invited'] == true)
          const Text('This employer invited you to chat.'),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: OutlinedButton(
                  onPressed: _busy ? null : () => _run(_view),
                  child: const Text('View job', textAlign: TextAlign.center))),
          const SizedBox(width: 8),
          Expanded(
              child: board
                  ? skip
                  : TextButton.icon(
                      onPressed: _busy ? null : () => _run(() => _save(!saved)),
                      icon: Icon(saved
                          ? Icons.bookmark_remove_outlined
                          : Icons.schedule_rounded),
                      label: Text(saved ? 'Remove from saved' : 'Later',
                          textAlign: TextAlign.center))),
        ]),
        if (!board)
          Row(children: [
            Expanded(child: skip),
            const SizedBox(width: 8),
            Expanded(
                child: FilledButton(
              style: FilledButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  backgroundColor: GixbeeTheme.greenAction,
                  foregroundColor: Colors.white),
              onPressed: _busy ? null : () => _run(() => _respond(true)),
              child: Text(
                  offer['invited'] == true ? 'Accept invite' : "I'm Interested",
                  textAlign: TextAlign.center),
            )),
          ]),
      ]),
    );
  }
}
