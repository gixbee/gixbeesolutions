import 'package:flutter/material.dart';

import '../../theme.dart';
import '../profile/support_tickets_screen.dart';

/// Available before sign-in as well as from both sides of a conversation.
class ChatPoliciesScreen extends StatelessWidget {
  const ChatPoliciesScreen({
    super.key,
    this.chatOnly = false,
    this.signedIn = true,
  });

  final bool chatOnly;
  final bool signedIn;

  static const _officer = String.fromEnvironment('GIXBEE_GRIEVANCE_OFFICER');
  static const _email = String.fromEnvironment('GIXBEE_GRIEVANCE_EMAIL');
  static const _chatTitle = 'Chat & Communication Policy';

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(chatOnly ? _chatTitle : 'Privacy & Terms',
            maxLines: 2,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
              children: [
                Text('Gixbee  /  Find a Job & Hire Employee',
                    style: TextStyle(color: colors.onSurfaceVariant)),
                if (!chatOnly) ...[
                  const _Section(
                    Icons.lock_outline,
                    'Privacy Policy',
                    'Gixbee uses your account ID, name, profile photo, employer verification, job position and the record of your interest or application to connect you with the right person. We process the messages you send, delivery and read information, times, reports and block choices to run chat, prevent abuse and resolve complaints.\n\n'
                        'Your registered mobile number stays private in chat. If an employer requests it, choose Confirm & Share to let Gixbee share it with that employer for recruitment about this application. Cancel dismisses the prompt. Decline request keeps your number private and records your decision. You can still chat. When applying directly, sharing contact details is optional.\n\n'
                        'Sharing contact details for one application does not grant permission for another. Blocking stops new messages. It cannot recall information someone has already seen or saved.\n\n'
                        'To request access, correction or erasure of personal data, withdraw consent or complain about its use, contact support below. We may need to verify your account. Some records must be kept to comply with law.',
                  ),
                  const _Section(
                    Icons.description_outlined,
                    'Terms & Conditions',
                    'Use job chat only for genuine recruitment. Send accurate information and respect the other person’s choices. Do not impersonate others, harass, spam, solicit money, share unlawful material or disclose another person’s private details. Report suspected abuse. Access may be restricted for violations. A verified business badge does not guarantee a job or payment.',
                  ),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: Icon(Icons.shield_outlined,
                          color: context.gxSuccessInk),
                      title: const Text(_chatTitle),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () =>
                          Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => ChatPoliciesScreen(
                            chatOnly: true, signedIn: signedIn),
                      )),
                    ),
                  ),
                ] else ...[
                  const _Section(
                    Icons.forum_outlined,
                    'Who can read your messages?',
                    'Gixbee stores text messages on its servers with the job, participant IDs, time sent, delivery and read status. When you attach a text file, you can review its text before sending. Only the message text is sent. Access checks limit the conversation to its candidate and verified employer. If you report a user, authorised Gixbee reviewers can inspect messages sent up to the report time while the case is open. Review access is logged.',
                  ),
                  const _Section(
                    Icons.phone_locked_outlined,
                    'You control your phone number',
                    'Chat does not send your account number to the other person. Only approve a contact request or type your number if you want to share it. Check the message before sending. Phone number warnings cannot detect every format.',
                  ),
                  const _Section(
                    Icons.event_outlined,
                    'When this chat is cleared',
                    'Both people lose access exactly 90 days after the candidate accepts the interest request or submits the application. New messages do not extend that time. The dates appear in the chat. Access may end earlier if consent is withdrawn.\n\n'
                        'Expired messages are automatically removed from the live message store. Application and block records are separate. Resolved reports and review records are generally cleared 180 days after closure.\n\n'
                        'Where required by Indian law, Gixbee preserves removed or disabled material and related records for 180 days, or longer under a valid order. Where the one-year data retention rule applies, covered records are preserved separately for a year from processing. These exceptions never extend access to chat.',
                  ),
                  const _Section(
                    Icons.health_and_safety_outlined,
                    'Stay safe on Gixbee',
                    'Never share OTPs, passwords or banking details. Do not send money to unknown users. Choose Report User to tell Gixbee about fraud, harassment, spam or suspicious messages. Choose Block User and confirm to stop messages in both directions across Gixbee direct chats. You can still report a blocked person while the chat is available.',
                  ),
                ],
                const _Section(
                  Icons.support_agent,
                  'Privacy complaints & grievances',
                  'Open a support ticket with the subject “Privacy or chat grievance”. Include the job position, date, what happened and the action you are requesting. Avoid including sensitive credentials. Keep the ticket for follow-up or appeal. If unresolved, you may approach the relevant grievance appellate or data protection authority where applicable.',
                ),
                if (_officer.isNotEmpty)
                  SelectableText('Grievance Officer · $_officer'),
                if (_email.isNotEmpty) SelectableText(_email),
                if (signedIn)
                  FilledButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) => const SupportTicketsScreen()),
                    ),
                    icon: const Icon(Icons.support_agent),
                    label: const Text('Contact support'),
                  )
                else
                  const Text(
                      'Sign in to open a support ticket from your profile.'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.icon, this.title, this.body);
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: context.gxSuccessInk),
          const SizedBox(width: 10),
          Expanded(
              child: Text(title,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold))),
        ]),
        const SizedBox(height: 8),
        Text(body, style: theme.textTheme.bodyMedium?.copyWith(height: 1.5)),
      ]),
    );
  }
}
