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
                    fontWeight: FontWeight.w800)),
            if (asEmployer || chat.verifiedEmployer)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 2),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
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
                  style: TextStyle(color: context.gxMutedInk, fontSize: 13)),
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
          onTap: link == null
              ? null
              : () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) =>
                            const ChatPoliciesScreen(chatOnly: true)),
                  ),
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

class ChatSafetyCard extends StatelessWidget {
  const ChatSafetyCard({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return TextButton.icon(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => const ChatPoliciesScreen(chatOnly: true)),
        ),
        style: TextButton.styleFrom(
          foregroundColor: context.gxSuccessInk,
          backgroundColor: context.gxSuccessSurface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: const Icon(Icons.info_outline_rounded, size: 18),
        label: const Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          children: [
            Text('Stay safe on Gixbee.'),
            Text('Read Policy',
                style: TextStyle(decoration: TextDecoration.underline)),
          ],
        ),
      );
    }
    return const _Notice(
      'Stay safe on Gixbee.',
      Icons.info_outline_rounded,
      [
        TextSpan(
            text: '• Do not share OTPs, passwords or banking details.\n'
                '• Do not send money to unknown users.\n'
                '• Report any suspicious or inappropriate messages. '),
      ],
      policy: 'Read Policy',
    );
  }
}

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
          TextSpan(
              text: asEmployer
                  ? ' (when the candidate accepted your job interest request). '
                  : ' (when you accepted the job interest request). '),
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
    final cards = _ChatNotices(chat.acceptedAt, chat.deleteAt, asEmployer);
    final viewer = asEmployer ? chat.employerId : chat.candidateId;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    // Keep both notices independent of the length and position of the thread.
    // A short viewport needs space to read and type, even with a keyboard up.
    return LayoutBuilder(builder: (context, box) {
      final full = box.maxHeight / scale >= 326 && box.maxWidth / scale >= 350;
      return Column(children: [
        if (full)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * .71),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: cards,
            ),
          )
        else if (box.maxHeight / scale >= 120)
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
                onTap: () => showGxSheet<void>(context,
                    child: SingleChildScrollView(
                        child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [cards, const ChatSafetyCard()],
                    ))),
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
                    margin: const EdgeInsets.symmetric(vertical: 10),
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
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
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
