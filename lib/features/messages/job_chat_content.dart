import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../repositories/chat_repository.dart';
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
  const JobChatHeading({super.key, required this.chat});
  final JobChat chat;

  @override
  Widget build(BuildContext context) {
    final name = chat.employerName.trim();
    final green = context.gxSuccessInk;
    final avatarSize = MediaQuery.sizeOf(context).width < 360 ? 32.0 : 46.0;
    return Row(children: [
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
          child: Text(name.isEmpty ? 'E' : name.characters.first.toUpperCase(),
              style: TextStyle(
                  color: green, fontSize: 22, fontWeight: FontWeight.bold)),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name.isEmpty ? 'Employer' : name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            if (chat.verifiedEmployer)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 2),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: context.gxSuccessSurface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.verified_rounded, color: green, size: 15),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text('Verified Employer',
                        style: TextStyle(
                            color: green,
                            fontSize: 12,
                            fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            Text('Job: ${chat.position}',
                maxLines: 1,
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
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: outlined ? Colors.transparent : context.gxSuccessSurface,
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
            padding: const EdgeInsets.all(12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: green, size: 24),
              const SizedBox(width: 10),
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
                        style: const TextStyle(fontSize: 13, height: 1.35),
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
  const _ChatNotices(this.acceptedAt, this.deleteAt);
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
      const _Notice(
        'Chat on Gixbee is secure.',
        Icons.verified_user_outlined,
        [
          TextSpan(
              text:
                  'Your phone number is not shared automatically. Share it only with your consent. Read our ')
        ],
        policy: 'Chat & Communication Policy.',
      ),
      _Notice(
        'This chat will be cleared in 90 days.',
        Icons.calendar_month_outlined,
        [
          const TextSpan(
              text:
                  'The 90-day period starts when the candidate accepts the job interest request.\nAccepted '),
          TextSpan(
              text: '${_timestamp.format(_ist(acceptedAt))} IST',
              style: highlight),
          const TextSpan(text: '\nChat automatically deleted on '),
          TextSpan(
              text: '${_timestamp.format(_ist(deleteAt))} IST',
              style: highlight),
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
  });
  final JobChat chat;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final messages = chat.messages;
    final latest = messages.isEmpty ? chat.serverTime : messages.last.createdAt;
    final today =
        _ist(latest.isAfter(chat.serverTime) ? latest : chat.serverTime);
    final yesterday = DateTime.utc(today.year, today.month, today.day - 1);
    final cards = _ChatNotices(chat.acceptedAt, chat.deleteAt);
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    // Keep both notices independent of the length and position of the thread.
    // A short viewport needs space to read and type, even with a keyboard up.
    return LayoutBuilder(builder: (context, box) {
      final full = box.maxHeight / scale >= 390 && box.maxWidth / scale >= 350;
      return Column(children: [
        if (full)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * .68),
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
              final candidate = message.senderId == chat.candidateId;
              final foreground = candidate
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
                      candidate ? Alignment.centerRight : Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: .84,
                    child: Align(
                      alignment: candidate
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: candidate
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
                            Text(_messageTime.format(sentAt),
                                style: TextStyle(
                                    color: foreground.withValues(alpha: .8),
                                    fontSize: 11)),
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
