import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../repositories/chat_repository.dart';
import '../../shared/widgets/gx_profile_avatar.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../theme.dart';
import 'chat_policies_screen.dart';

// The same labelled time zone is used on both participants' devices.
DateTime _ist(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 5, minutes: 30));

// intl bundles en_US without an asynchronous locale-data load. The explicit
// patterns keep the displayed day, month and IST time identical for both users.
final _timestamp = DateFormat('d MMM yyyy, h:mm a', 'en_US');
final _messageTime = DateFormat('h:mm a', 'en_US');
final _date = DateFormat('d MMM yyyy', 'en_US');

class JobChatHeading extends StatelessWidget {
  const JobChatHeading(
      {super.key, required this.chat, required this.asEmployer});
  final JobChat chat;
  final bool asEmployer;

  @override
  Widget build(BuildContext context) {
    final name = chat.peerName(asEmployer: asEmployer);
    final green = context.gxSuccessInk;
    final badgeColor = asEmployer ? context.gxInfoInk : green;
    final avatarSize = MediaQuery.sizeOf(context).width < 360 ? 36.0 : 48.0;
    return Row(children: [
      if (asEmployer)
        GxProfileAvatar(
          name: name,
          imageUrl: chat.candidatePhotoUrl,
          size: avatarSize,
          colors: [GixbeeTheme.greenAction, green],
        )
      else
        Container(
          decoration: BoxDecoration(
            color: context.gxSuccessSurface,
            borderRadius: BorderRadius.circular(14),
          ),
          width: avatarSize,
          height: avatarSize,
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(name.characters.first.toUpperCase(),
                style: TextStyle(
                    color: green, fontSize: 22, fontWeight: FontWeight.bold)),
          ),
        ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: context.gx.ink,
                    fontSize: 18,
                    height: 1.15,
                    fontWeight: FontWeight.w800)),
            if (asEmployer || chat.verifiedEmployer)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 1),
                padding: const EdgeInsets.symmetric(horizontal: 7),
                decoration: BoxDecoration(
                  color: asEmployer
                      ? badgeColor.withValues(alpha: .09)
                      : context.gxSuccessSurface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(
                      asEmployer
                          ? Icons.person_outline_rounded
                          : Icons.verified_rounded,
                      color: badgeColor,
                      size: 15),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(asEmployer ? 'Candidate' : 'Verified Employer',
                        style: TextStyle(
                            color: badgeColor,
                            fontSize: 12,
                            fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            if (chat.position.isNotEmpty)
              Text(
                  asEmployer
                      ? 'Applied for: ${chat.position}'
                      : 'Job: ${chat.position}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: context.gxMutedInk, fontSize: 13, height: 1.15)),
          ],
        ),
      ),
    ]);
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.title, this.icon, this.contents,
      {this.policy, this.outlined = false});

  final String title;
  final IconData icon;
  final List<InlineSpan> contents;
  final String? policy;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    final link = policy;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        color: outlined
            ? context.gxSuccessSurface.withValues(alpha: .38)
            : context.gxSuccessSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: outlined ? BorderSide(color: green) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: link == null ? null : () => _openChatPolicy(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: green, size: 24),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 3),
                      Text.rich(
                        TextSpan(children: [
                          ...contents,
                          if (link != null)
                            TextSpan(
                                text: link,
                                style: TextStyle(
                                  color: green,
                                  fontWeight: FontWeight.bold,
                                  decoration: TextDecoration.underline,
                                  decorationColor: green,
                                )),
                        ]),
                        style: const TextStyle(fontSize: 13, height: 1.28),
                      ),
                    ]),
              ),
              if (link != null)
                Icon(Icons.chevron_right_rounded, color: green, size: 20),
            ]),
          ),
        ),
      ),
    );
  }
}

const _safetyReminder = 'Don’t share OTPs, passwords or banking details.';
const _safetyGuidance = 'Do not send money to unknown users.\n'
    'Report any suspicious or inappropriate messages.';
const _safetyNotice = _Notice(
  'Stay safe on Gixbee.',
  Icons.verified_user_outlined,
  [TextSpan(text: '$_safetyReminder\n$_safetyGuidance ')],
  policy: 'Read Policy',
);

class _ChatNotices extends StatelessWidget {
  const _ChatNotices(this.acceptedAt, this.deleteAt, this.asEmployer);
  final bool asEmployer;
  final DateTime acceptedAt;
  final DateTime deleteAt;

  @override
  Widget build(BuildContext context) {
    final highlight = TextStyle(
      fontWeight: FontWeight.bold,
      color: context.gxSuccessInk,
      backgroundColor: context.gxSuccessSurface,
    );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      _Notice(
        'Chat on Gixbee is secure.',
        Icons.verified_user_outlined,
        [
          TextSpan(
              text: asEmployer
                  ? 'The candidate’s phone number is not shared automatically. You can request contact details with their consent. Read our '
                  : 'Your phone number is not shared automatically. Share it only with your consent. Read our ')
        ],
        policy: 'Chat & Communication Policy.',
      ),
      _Notice(
        'This chat will be cleared in 90 days.',
        Icons.calendar_month_outlined,
        [
          const TextSpan(text: 'The 90-day period starts from '),
          TextSpan(
              text: '${_timestamp.format(_ist(acceptedAt))} IST',
              style: highlight),
          const TextSpan(
              text:
                  ' (when the candidate accepted the invitation or submitted the application). '),
          const TextSpan(text: 'The chat will be automatically deleted on '),
          TextSpan(
              text: '${_timestamp.format(_ist(deleteAt))} IST',
              style: highlight),
          const TextSpan(text: '.'),
        ],
        outlined: true,
      ),
    ]);
  }
}

void showChatDetails(BuildContext context, JobChat chat,
    {required bool asEmployer}) {
  showGxSheet<void>(context,
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _ChatNotices(chat.acceptedAt, chat.deleteAt, asEmployer),
          _safetyNotice,
        ]),
      ));
}

void _openChatPolicy(BuildContext context) => Navigator.push(
    context,
    MaterialPageRoute(
        builder: (_) => const ChatPoliciesScreen(chatOnly: true)));

/// Both participants see the server's original acceptance and expiry times.
class _CompactChatNotices extends StatelessWidget {
  const _CompactChatNotices(this.chat, {required this.asEmployer});
  final JobChat chat;
  final bool asEmployer;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    const heading =
        TextStyle(fontSize: 14, height: 1.18, fontWeight: FontWeight.w800);
    const caption = TextStyle(fontSize: 12, height: 1.22);
    Widget notice({
      required IconData icon,
      required String title,
      required Widget detail,
      required Widget trailing,
      required VoidCallback onTap,
      bool outlined = false,
    }) =>
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
          child: Material(
            color: outlined ? context.gx.card2 : context.gxSuccessSurface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: outlined
                  ? BorderSide(color: context.gx.border)
                  : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  child: Row(children: [
                    Icon(icon, size: 23, color: green),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: heading),
                        const SizedBox(height: 2),
                        detail,
                      ],
                    )),
                    const SizedBox(width: 6),
                    trailing,
                  ]),
                ),
              ),
            ),
          ),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      notice(
        icon: Icons.verified_user_outlined,
        title: 'Secure Chat',
        detail: Text(
            asEmployer
                ? 'Phone number isn’t shared automatically. Request contact details with their consent.'
                : 'Your phone number isn’t shared automatically. Share it only with your consent.',
            style: caption),
        trailing: Container(
          constraints: BoxConstraints(
              maxWidth: MediaQuery.textScalerOf(context).scale(98)),
          padding: const EdgeInsets.only(left: 8, top: 8, bottom: 8),
          decoration: BoxDecoration(
              border: Border(
                  left: BorderSide(color: green.withValues(alpha: .24)))),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
                child: Text('Chat Policy',
                    textAlign: TextAlign.center,
                    style: caption.copyWith(
                        decoration: TextDecoration.underline,
                        decorationColor: green,
                        color: green,
                        fontWeight: FontWeight.w700))),
            const SizedBox(width: 3),
            Icon(Icons.open_in_new_rounded, size: 14, color: green),
          ]),
        ),
        onTap: () => _openChatPolicy(context),
      ),
      notice(
        outlined: true,
        icon: Icons.calendar_month_outlined,
        title: 'Chat will be cleared in 90 days',
        detail: Wrap(spacing: 10, children: [
          Text('From: ${_timestamp.format(_ist(chat.acceptedAt))} IST',
              style: caption),
          Text('Auto delete: ${_timestamp.format(_ist(chat.deleteAt))} IST',
              style: caption),
        ]),
        trailing: const Icon(Icons.info_outline_rounded,
            size: 19, semanticLabel: 'About the 90-day period'),
        onTap: () => showChatDetails(context, chat, asEmployer: asEmployer),
      ),
    ]);
  }
}

class JobChatSafety extends StatefulWidget {
  const JobChatSafety({super.key, required this.compact});
  final bool compact;

  @override
  State<JobChatSafety> createState() => _JobChatSafetyState();
}

class _JobChatSafetyState extends State<JobChatSafety> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final expanded = _expanded && !widget.compact;
    final green = context.gxSuccessInk;
    return Material(
      color: context.gxSuccessSurface,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Semantics(
          expanded: expanded,
          child: InkWell(
            onTap: () {
              if (widget.compact) {
                showGxSheet<void>(context,
                    child: const SingleChildScrollView(child: _safetyNotice));
              } else {
                setState(() => _expanded = !expanded);
              }
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                child: Row(children: [
                  Icon(Icons.verified_user_outlined, color: green, size: 20),
                  const SizedBox(width: 7),
                  Expanded(
                      child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 10,
                          children: [
                        const Text('Stay safe on Gixbee',
                            style: TextStyle(
                                fontSize: 13,
                                height: 1.2,
                                fontWeight: FontWeight.w800)),
                        const Text(_safetyReminder,
                            style: TextStyle(fontSize: 12, height: 1.2)),
                      ])),
                  Icon(
                      expanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: green),
                ]),
              ),
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.only(left: 35, right: 14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text(_safetyGuidance,
                  style: TextStyle(fontSize: 12, height: 1.35)),
              TextButton(
                onPressed: () => _openChatPolicy(context),
                style: TextButton.styleFrom(
                    foregroundColor: green, padding: EdgeInsets.zero),
                child: const Text('Read Policy',
                    style: TextStyle(decoration: TextDecoration.underline)),
              ),
            ]),
          ),
      ]),
    );
  }
}

class JobChatHistory extends StatelessWidget {
  const JobChatHistory({
    super.key,
    required this.chat,
    required this.scroll,
    required this.asEmployer,
  });
  final JobChat chat;
  final ScrollController scroll;
  final bool asEmployer;

  @override
  Widget build(BuildContext context) {
    final messages = chat.messages;
    final latest = messages.isEmpty ? chat.serverTime : messages.last.createdAt;
    final today =
        _ist(latest.isAfter(chat.serverTime) ? latest : chat.serverTime);
    final yesterday = DateTime.utc(today.year, today.month, today.day - 1);
    final viewer = asEmployer ? chat.employerId : chat.candidateId;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    // Keep both notices independent of the length and position of the thread.
    // A short viewport needs space to read and type, even with a keyboard up.
    return LayoutBuilder(builder: (context, box) {
      final room = box.maxHeight / scale;
      final width = box.maxWidth / scale;
      return Column(children: [
        if (room >= 350 && width >= 320)
          _CompactChatNotices(chat, asEmployer: asEmployer)
        else if (room >= 165)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Material(
              color: context.gxSuccessSurface,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                dense: true,
                minLeadingWidth: 20,
                horizontalTitleGap: 8,
                leading: Icon(Icons.verified_user_outlined,
                    color: context.gxSuccessInk),
                title: const Text('Chat privacy & retention',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(
                    'Clears ${_timestamp.format(_ist(chat.deleteAt))} IST',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.expand_more_rounded),
                onTap: () =>
                    showChatDetails(context, chat, asEmployer: asEmployer),
              ),
            ),
          ),
        Expanded(
          child: ListView.builder(
            controller: scroll,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            reverse: true,
            itemCount: messages.length,
            itemBuilder: (_, index) {
              final i = messages.length - 1 - index;
              final message = messages[i];
              final sentAt = _ist(message.createdAt);
              final firstOfDay = i == 0 ||
                  !DateUtils.isSameDay(sentAt, _ist(messages[i - 1].createdAt));
              final outgoing = message.senderId == viewer;
              final foreground = outgoing
                  ? Colors.white
                  : Theme.of(context).colorScheme.onSurface;
              return Column(children: [
                if (firstOfDay)
                  Container(
                    margin: const EdgeInsets.symmetric(vertical: 6),
                    padding:
                        const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                        DateUtils.isSameDay(today, sentAt)
                            ? 'Today'
                            : DateUtils.isSameDay(yesterday, sentAt)
                                ? 'Yesterday'
                                : _date.format(sentAt),
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                Align(
                  alignment:
                      outgoing ? Alignment.centerRight : Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: .84,
                    child: Align(
                      alignment: outgoing
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 3),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: outgoing
                              ? GixbeeTheme.greenAction
                              : Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.end,
                          children: [
                            Text(message.body,
                                style:
                                    TextStyle(color: foreground, fontSize: 15)),
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              Flexible(
                                  child: Text(_messageTime.format(sentAt),
                                      style: TextStyle(
                                          color:
                                              foreground.withValues(alpha: .9),
                                          fontSize: 11))),
                              if (outgoing) ...[
                                const SizedBox(width: 4),
                                _MessageReceipt(message),
                              ],
                            ]),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ]);
            },
          ),
        ),
      ]);
    });
  }
}

class _MessageReceipt extends StatelessWidget {
  const _MessageReceipt(this.message);

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final status = message.isRead
        ? 'Read'
        : message.isDelivered
            ? 'Delivered'
            : 'Sent';
    return Tooltip(
      message: status,
      child: Icon(
        message.isRead || message.isDelivered
            ? Icons.done_all_rounded
            : Icons.done_rounded,
        size: 17,
        color: message.isRead ? const Color(0xFF8CE8FF) : Colors.white,
      ),
    );
  }
}
