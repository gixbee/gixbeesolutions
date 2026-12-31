import 'package:flutter/material.dart';

import '../../shared/models/job_post.dart';
import '../../shared/widgets/module_route.dart';
import '../../theme.dart';
import '../messages/job_chat_screen.dart';
import 'job_contact_consent.dart';

class ApplicationActions extends StatelessWidget {
  const ApplicationActions({
    super.key,
    required this.application,
    required this.onRefresh,
    this.onShared,
    this.promptForContact = false,
  });

  final JobApplication application;
  final ValueChanged<Map<String, dynamic>>? onShared;
  final bool promptForContact;
  final Future<void> Function() onRefresh;

  Future<void> _openChat(BuildContext context, String chatId) async {
    await Navigator.of(context).push(ModuleRoute<void>.findJob(
      builder: (_) => JobChatScreen(jobChatId: chatId),
    ));
    if (context.mounted) await onRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final app = application;
    final chatId = app.jobChatId;
    final green = context.gxSuccessInk;
    if (chatId == null || chatId.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text('Chat unavailable for this application',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.gx.ink.withValues(alpha: .7))),
      );
    }
    final request = pendingJobContact(
      interestId: app.id,
      chatId: chatId,
      employer: app.jobPost.businessName,
      employerId: app.jobPost.employerId,
      revision: app.revision,
      canChat: app.canChat &&
          app.jobPost.requestId != null &&
          app.candidateStatus != CandidateApplicationStatus.rejected,
      requested: app.contactRequested,
      shared: app.contactShared,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (request != null)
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
          onPressed: () => _openChat(context, chatId),
          icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
          label: const Text('Open Chat',
              style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        if (request != null) ...[
          const SizedBox(height: 4),
          ShareJobContactButton(
              request: request,
              onRefresh: onRefresh,
              onShared: onShared,
              promptOnOpen: promptForContact),
        ],
      ],
    );
  }
}
