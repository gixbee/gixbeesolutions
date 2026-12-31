import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/hiring_repository.dart';
import '../../repositories/matching_repository.dart';
import '../../repositories/talent_repository.dart';
import '../../services/hiring_offer_refresh.dart';
import '../../shared/models/job_post.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../notifications/notifications_screen.dart' show notificationsProvider;
import 'find_job_module.dart';

bool isUnavailableOffer(Object error) =>
    error is DioException &&
    const {404, 409}.contains(error.response?.statusCode);

// One response can change eligibility for other positions at the same
// company. Recheck mounted feeds, saved jobs, invites and the notification
// bell even if the sender's socket is disconnected.
void refreshCandidateOffers(WidgetRef ref, {String? closedRequestId}) {
  // Board jobs have no request ID. A global refresh must recheck their
  // eligibility without marking unrelated jobs as closed.
  refreshHiringOffers(ref,
      requestId: closedRequestId, closed: closedRequestId != null);
  ref.invalidate(notificationsProvider);
}

extension MatchedJobInfo on JobPost {
  static String _value(String? text, String fallback) =>
      text == null || text.trim().isEmpty ? fallback : text.trim();

  String get position =>
      _value(matchedPosition, _value(matchedProfileName, title));
  String get profileLabel => _value(matchedProfileName, position);
  String get company => _value(businessName, 'Company name unavailable');

  Duration remainingAt(DateTime now) {
    final cutoff = createdAt?.toUtc().add(const Duration(hours: 24));
    final expiry = expiresAt;
    if (!isActive || cutoff == null) return Duration.zero;
    final end = expiry != null && expiry.isBefore(cutoff) ? expiry : cutoff;
    return end.difference(now);
  }
}

Future<bool> saveMatchedJob(WidgetRef ref, JobPost job, bool saved) async {
  final context = ref.context;
  final request = job.requestId;
  try {
    if (request == null) {
      await ref.read(talentRepositoryProvider).toggleSavedJob(job.id);
    } else {
      await ref.read(matchingRepositoryProvider).setOfferSaved(request, saved: saved);
    }
    return true;
  } catch (error) {
    if (!context.mounted) return false;
    if (isUnavailableOffer(error)) {
      refreshCandidateOffers(ref, closedRequestId: request);
      showGxSnack(context, 'This job is no longer available.');
    } else {
      showGxSnack(context, 'Could not update saved jobs. Please try again.',
          type: GxSnackType.error);
    }
    return false;
  }
}

ButtonStyle jobButtonStyle(BuildContext context, {bool outlined = false}) =>
    FilledButton.styleFrom(
      foregroundColor: outlined ? context.gxSuccessInk : context.gx.onAccent,
      backgroundColor: outlined ? context.gx.card : GixbeeTheme.greenAction,
      side: outlined ? BorderSide(color: context.gx.border) : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      minimumSize: const Size(0, 48),
    );

/// Returns true only after the server accepts the response. A cancelled sheet
/// and an optional reason left blank must be distinguishable.
Future<bool> showJobResponseSheet(
  BuildContext context, {
  required JobPost job,
  required bool interested,
  required DateTime Function() now,
  ValueChanged<String?>? onOpenApplications,
}) async {
  final open = onOpenApplications ?? FindJobModule.applicationOpener(context);
  final saved = await showModalBottomSheet<({String? applicationId})>(
    context: context,
    backgroundColor: context.gx.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    builder: (_) =>
        _JobResponseSheet(job: job, interested: interested, now: now),
  );
  if (context.mounted && saved != null && interested) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        padding: MediaQuery.sizeOf(context).width < 360
            ? const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 8)
            : null,
        content: const Text('Your profile has been shared with the employer.'),
        action: SnackBarAction(
          label: 'View Application',
          onPressed: () => open(saved.applicationId),
        ),
      ));
  }
  return saved != null;
}

class _JobResponseSheet extends ConsumerStatefulWidget {
  final JobPost job;
  final bool interested;
  final DateTime Function() now;
  const _JobResponseSheet(
      {required this.job, required this.interested, required this.now});

  @override
  ConsumerState<_JobResponseSheet> createState() => _JobResponseSheetState();
}

class _JobResponseSheetState extends ConsumerState<_JobResponseSheet> {
  static const _reasons = {
    'UNCLEAR': 'Job description is unclear',
    'INCORRECT': 'Job details are incorrect',
    'DUPLICATE': 'Duplicate job listing',
    'SUSPICIOUS': 'Employer seems suspicious',
    'FOUND_WORK': 'Already found work',
    'OTHER': 'Other',
  };

  String? _reason;
  bool _shareContact = false;
  bool _sending = false;

  Future<void> _submit() async {
    if (_sending) return;
    final job = widget.job;
    if (job.remainingAt(widget.now()) <= Duration.zero) {
      showGxSnack(context, 'This job has expired.');
      Navigator.pop(context);
      return;
    }

    setState(() => _sending = true);
    final request = job.requestId;
    String? applicationId;
    try {
      if (request != null) {
        final result =
            await ref.read(matchingRepositoryProvider).respondToOffer(
                  request,
                  interested: widget.interested,
                );
        // Older APIs already key live offers by the candidate's interest ID.
        applicationId = result['applicationId']?.toString() ?? job.id;
      } else if (widget.interested) {
        final result = await ref.read(hiringRepositoryProvider).expressInterest(
              job.id,
              profileId: job.matchedProfileId!,
              shareContact: _shareContact,
            );
        if (!mounted) return;
        applicationId = result.applicationId;
        if (result.status != 'APPLIED') {
          showGxSnack(context, 'This application was not shared again.');
          Navigator.pop(context);
          return;
        }
      } else {
        await ref.read(hiringRepositoryProvider).notInterested(job.id, _reason);
      }
      if (!mounted) return;
      refreshCandidateOffers(ref);
      Navigator.pop(context, (applicationId: applicationId,));
    } catch (error) {
      if (!mounted) return;
      if (isUnavailableOffer(error) ||
          (request != null &&
              error is DioException &&
              error.response?.statusCode == 400)) {
        refreshCandidateOffers(ref, closedRequestId: request);
        showGxSnack(context, 'This job is no longer available.');
        Navigator.pop(context);
        return;
      }
      setState(() => _sending = false);
      showGxSnack(
          context,
          widget.interested
              ? 'Could not share your profile. Please try again.'
              : 'Could not save feedback. Please try again.',
          type: GxSnackType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final interested = widget.interested;
    final job = widget.job;
    final color =
        interested ? context.gxSuccessInk : Theme.of(context).colorScheme.error;
    final close = _sending ? null : () => Navigator.pop(context);
    return PopScope(
      canPop: !_sending,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    backgroundColor: color.withValues(alpha: .1),
                    radius: 26,
                    child: Icon(
                        interested
                            ? Icons.badge_outlined
                            : Icons.work_off_outlined,
                        color: color,
                        size: 28),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(interested ? 'Interested?' : 'Not Interested?',
                            style: TextStyle(
                                color: context.gx.ink,
                                fontSize: 20,
                                fontWeight: FontWeight.w800)),
                        const SizedBox(height: 4),
                        Text(
                            interested
                                ? 'Share your ${job.profileLabel} profile with ${job.company} for this job.'
                                : job.requestId != null
                                    ? 'Remove this opening from your available jobs?'
                                    : 'Would you like to tell us why? (Optional)',
                            style: TextStyle(
                                color: context.gxMutedInk, fontSize: 14)),
                      ],
                    ),
                  ),
                  IconButton(
                      tooltip: 'Close',
                      onPressed: close,
                      icon: const Icon(Icons.close_rounded)),
                ],
              ),
              const SizedBox(height: 14),
              if (job.requestId != null) ...[
                if (interested)
                  const Text(
                      'Your contact details stay private unless you choose to share them separately.'),
              ] else if (interested)
                CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  activeColor: GixbeeTheme.greenAction,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Share my contact details'),
                  subtitle: const Text(
                      'Optional. Leave this unchecked to share your profile without contact details.'),
                  value: _shareContact,
                  onChanged: _sending
                      ? null
                      : (value) =>
                          setState(() => _shareContact = value == true),
                )
              else
                RadioGroup<String>(
                  groupValue: _reason,
                  onChanged: (value) => setState(() => _reason = value),
                  child: Column(
                    children: [
                      for (final option in _reasons.entries) ...[
                        RadioListTile<String>(
                          value: option.key,
                          enabled: !_sending,
                          toggleable: true,
                          activeColor: GixbeeTheme.greenAction,
                          contentPadding: EdgeInsets.zero,
                          title: Text(option.value,
                              style: const TextStyle(fontSize: 15)),
                        ),
                        if (option.key != 'OTHER')
                          Divider(
                              height: 1, indent: 50, color: context.gx.border),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: jobButtonStyle(context, outlined: true),
                      onPressed: close,
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: jobButtonStyle(context),
                      onPressed: _sending ? null : _submit,
                      child: _sending
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : Text(interested ? 'Share Profile' : 'Submit',
                              textAlign: TextAlign.center),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
