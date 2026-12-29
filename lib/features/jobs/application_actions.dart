import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/matching_repository.dart';
import '../../shared/models/job_post.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import '../../theme.dart';
import '../messages/chat_thread_screen.dart';
import 'matched_job_actions.dart' show MatchedJobInfo;

class ApplicationActions extends ConsumerStatefulWidget {
  const ApplicationActions({
    super.key,
    required this.application,
    required this.onRefresh,
  });

  final JobApplication application;
  final Future<void> Function() onRefresh;

  @override
  ConsumerState<ApplicationActions> createState() => _ApplicationActionsState();
}

class _ApplicationActionsState extends ConsumerState<ApplicationActions> {
  bool _sharing = false;

  Future<void> _openChat() async {
    final job = widget.application.jobPost;
    await Navigator.of(context).push(ModuleRoute<void>.findJob(
      builder: (_) => ChatThreadScreen(
        otherUserId: job.employerId,
        otherUserName: job.company,
      ),
    ));
    if (mounted) await widget.onRefresh();
  }

  Future<void> _shareContact() async {
    if (_sharing) return;
    final app = widget.application;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Share your phone number?'),
        content: Text(
          '${app.jobPost.company} will see your registered phone number. '
          'You can also keep your number private and use chat.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Share contact'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    // A socket refresh may have replaced this request while consent was open.
    final current = widget.application;
    if (current.id != app.id ||
        current.revision != app.revision ||
        !current.canChat ||
        !_canShare(current)) {
      showGxSnack(context, 'The application changed. Please review it again.');
      return;
    }
    setState(() => _sharing = true);
    try {
      await ref.read(matchingRepositoryProvider).updateApplication(
        app.id,
        'share-contact',
        {'revision': app.revision},
      );
      if (mounted) {
        showGxSnack(context, 'Phone number shared', type: GxSnackType.success);
      }
    } catch (_) {
      if (mounted) {
        showGxSnack(context, 'Could not share your number. Please try again.',
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) await widget.onRefresh();
      if (mounted) setState(() => _sharing = false);
    }
  }

  // An existing conversation may remain accessible after rejection.
  bool _canShare(JobApplication app) =>
      app.jobPost.requestId != null &&
      app.revision != null &&
      app.candidateStatus != CandidateApplicationStatus.rejected &&
      app.contactRequested &&
      !app.contactShared;

  @override
  Widget build(BuildContext context) {
    final app = widget.application;
    final green = context.gxSuccessInk;
    if (!app.canChat || app.jobPost.employerId.trim().isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text('Chat unavailable for this application',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.gx.ink.withValues(alpha: .7))),
      );
    }
    final requested = _canShare(app);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (requested)
          Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: GixbeeTheme.brandOrange.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(children: [
              Icon(Icons.people_outline_rounded, color: context.gxWarningInk),
              const SizedBox(width: 10),
              Expanded(
                child: Text('The employer has requested your contact number.',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: context.gx.ink)),
              ),
            ]),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: green,
            side: BorderSide(color: green),
            shape: const StadiumBorder(),
          ),
          onPressed: _openChat,
          icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
          label: const Text('Open Chat',
              style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        if (requested) ...[
          const SizedBox(height: 4),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: GixbeeTheme.greenAction,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            onPressed: _sharing ? null : _shareContact,
            icon: const Icon(Icons.phone_rounded, size: 18),
            label: Text(_sharing ? 'Sharing…' : 'Share My Contact Number',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ],
    );
  }
}
