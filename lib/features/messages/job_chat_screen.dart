import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/auth_repository.dart';
import '../../repositories/chat_repository.dart';
import '../../services/socket_service.dart';
import '../../shared/widgets/access_guard.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'chat_policies_screen.dart';
import 'job_chat_composer.dart';
import 'job_chat_content.dart';

enum _Action {
  details(Icons.info_outline_rounded, 'Chat privacy & retention'),
  report(Icons.outlined_flag_rounded, 'Report User'),
  block(Icons.block_rounded, 'Block User'),
  privacy(Icons.privacy_tip_outlined, 'Privacy & Terms');

  const _Action(this.icon, this.label);
  final IconData icon;
  final String label;
}

/// Both sides of a hiring conversation use the same server-authorized record.
/// General inbox and booking threads stay separate, even for the same people.
class JobChatScreen extends ConsumerStatefulWidget {
  const JobChatScreen({super.key, required this.jobChatId});
  final String jobChatId;

  @override
  ConsumerState<JobChatScreen> createState() => _JobChatScreenState();
}

class _JobChatScreenState extends ConsumerState<JobChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  late final AppLifecycleListener _lifecycle;
  final _expiry = ChatExpiry();
  JobChat? _chat;
  String? _peer;
  String? _error;
  bool _unavailable = false;
  bool _confirmingNumber = false;
  bool _sending = false;
  bool _updating = false;
  int _revision = 0;
  bool _pendingRefresh = true;
  bool _visible = false;

  // Fetching the thread marks incoming messages read. Defer socket updates
  // while a different route, dialog or the lock screen covers this one.
  bool get _canRead {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return _visible &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  @override
  void initState() {
    super.initState();
    final socket = ref.read(socketServiceProvider);
    _subscriptions.addAll([
      socket.messages.listen((data) {
        if (data['jobChatId'] == widget.jobChatId) unawaited(_refresh());
      }),
      socket.jobChatReceipts.listen((chatId) {
        if (chatId == widget.jobChatId) unawaited(_refresh());
      }),
      socket.chatStatus.listen((userId) {
        if (_peer == null || userId == _peer) unawaited(_refresh());
      }),
      socket.connectionChanges.listen((connected) {
        if (connected) unawaited(_refresh());
      }),
    ]);
    _lifecycle = AppLifecycleListener(onResume: () {
      if (_expiry.hasExpired) {
        _closeChat();
      } else {
        unawaited(_refresh());
      }
    });
  }

  @override
  void dispose() {
    _expiry.cancel();
    _lifecycle.dispose();
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  void _closeChat() {
    if (!mounted || _unavailable) return;
    ++_revision;
    _expiry.cancel();
    _input.clear();
    setState(() {
      _chat = null;
      _peer = null;
      _unavailable = true;
      _error = 'This chat has expired or is no longer available.';
    });
    ref.invalidate(conversationsProvider);
  }

  Future<void> _refresh() async {
    if (!mounted || _unavailable) return;
    if (!_canRead) {
      _pendingRefresh = true;
      return;
    }
    _pendingRefresh = false;
    final revision = ++_revision;
    try {
      final me = await ref.read(currentUserProvider.future);
      if (!mounted || revision != _revision) return;
      if (!_canRead) {
        _pendingRefresh = true;
        return;
      }
      final requestedAt = DateTime.now();
      final chat =
          await ref.read(chatRepositoryProvider).getJobChat(widget.jobChatId);
      if (!mounted || revision != _revision) return;
      final peer = chat.peerOf(me?.id);
      if (chat.id != widget.jobChatId || peer == null || peer.isEmpty) {
        _closeChat();
        return;
      }
      // The deadline is absolute. Neither socket refreshes nor sends extend it.
      final deadline =
          requestedAt.add(chat.deleteAt.difference(chat.serverTime));
      _expiry.schedule(deadline, _closeChat, fixed: true);
      if (_expiry.hasExpired) {
        _closeChat();
        return;
      }
      setState(() {
        _peer = peer;
        _chat = chat;
        _error = null;
      });
      ref.invalidate(conversationsProvider);
    } catch (e) {
      if (!mounted || revision != _revision) return;
      if (e is DioException &&
          const {401, 403, 404, 410}.contains(e.response?.statusCode)) {
        _closeChat();
      } else {
        setState(() => _error = 'Could not refresh chat. Tap to retry.');
      }
    }
  }

  Future<bool> _confirm(String title, String description, String action) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(description),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: GixbeeTheme.greenAction),
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return confirmed == true && mounted && !_unavailable;
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (_sending ||
        _confirmingNumber ||
        _updating ||
        text.isEmpty ||
        _chat?.canSend != true) {
      return;
    }
    if (text.runes.length > jobMessageLimit) {
      showGxSnack(context, 'Keep your message to 4,000 characters or fewer.');
      return;
    }
    final hasNumber = RegExp(r'[0-9]').allMatches(text).length >= 10;
    if (hasNumber) {
      _confirmingNumber = true;
      try {
        if (!await _confirm(
          'Share a phone number?',
          'This message may contain a phone number. Send it only if you agree to share the number with this person.',
          'Share and send',
        )) {
          return;
        }
      } finally {
        _confirmingNumber = false;
      }
    }
    if (!mounted || _chat?.canSend != true || _expiry.hasExpired) return;
    setState(() => _sending = true);
    try {
      final revision = _revision;
      final sent = await ref.read(chatRepositoryProvider).sendMessage(
            recipientId: _peer!,
            body: text,
            jobChatId: widget.jobChatId,
            sharePhoneConfirmed: hasNumber,
          );
      if (!mounted || _unavailable) return;
      if (_input.text.trim() == text) _input.clear();
      if (_scroll.hasClients) _scroll.jumpTo(0);
      final current = _chat;
      if (revision != _revision ||
          current == null ||
          sent.jobChatId != current.id ||
          sent.recipientId != _peer ||
          current.peerOf(sent.senderId) != _peer) {
        await _refresh();
      } else if (!current.messages.any((m) => m.id == sent.id)) {
        setState(() => current.messages.add(sent));
        ref.invalidate(conversationsProvider);
      }
    } catch (_) {
      if (!mounted || _unavailable) return;
      showGxSnack(context, 'Message could not be sent.',
          type: GxSnackType.error);
      await _refresh();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  bool get _asEmployer => _peer != null && _peer == _chat?.candidateId;

  Future<void> _act(_Action action) async {
    if (action == _Action.details) {
      final chat = _chat;
      if (chat != null) showChatDetails(context, chat, asEmployer: _asEmployer);
      return;
    }
    if (action == _Action.privacy) {
      await Navigator.push(context,
          MaterialPageRoute(builder: (_) => const ChatPoliciesScreen()));
      return;
    }
    final chat = _chat;
    if (chat == null || _updating) return;
    setState(() => _updating = true);
    try {
      final repository = ref.read(chatRepositoryProvider);
      if (action == _Action.report) {
        final report = await showDialog<(String, String)>(
          context: context,
          builder: (_) => const _ReportDialog(),
        );
        if (!mounted || report == null || _unavailable) return;
        await repository.reportJobChat(chat.id, report.$1, report.$2);
        if (mounted) {
          showGxSnack(context, 'Report sent to Gixbee for review.',
              type: GxSnackType.success);
        }
      } else {
        final block = !chat.blockedByMe;
        if (!await _confirm(
          block ? 'Block this user?' : 'Unblock this user?',
          block
              ? 'Neither of you will be able to message the other on Gixbee. You can unblock them later.'
              : 'You can exchange messages again if this chat is still open and neither participant has a block in place.',
          block ? 'Block' : 'Unblock',
        )) {
          return;
        }
        await repository.setJobChatBlock(chat.id, block);
        if (!mounted || _unavailable) return;
        _input.clear();
        setState(() => _chat = null);
        await _refresh();
      }
    } catch (_) {
      if (mounted) {
        showGxSnack(context, 'Could not complete the action. Please try again.',
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  String _label(_Action action) =>
      action == _Action.block && _chat?.blockedByMe == true
          ? 'Unblock User'
          : action.label;

  Widget _actions(double width) => Row(
        children: [
          for (final action in const [
            _Action.report,
            _Action.block,
            _Action.privacy
          ]) ...[
            if (action != _Action.report)
              Container(width: 1, height: 24, color: context.gx.border),
            Expanded(
              flex: action == _Action.privacy ? 6 : 5,
              child: TextButton(
                onPressed: _updating ? null : () => _act(action),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.onSurface,
                  padding:
                      const EdgeInsets.symmetric(vertical: 4, horizontal: 3),
                ),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 3,
                  children: [
                    Icon(action.icon,
                        size: 19,
                        color: switch (action) {
                          _Action.block => Theme.of(context).colorScheme.error,
                          _Action.privacy ||
                          _Action.details =>
                            context.gxSuccessInk,
                          _Action.report => context.gx.ink,
                        }),
                    Text(_label(action),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: width < 400 ? 11 : 13,
                            height: 1.15,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
          ],
        ],
      );

  Widget _composer(JobChat chat, bool compact) {
    if (!chat.canSend) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
            chat.blockedByMe
                ? 'You blocked this user.'
                : chat.blocked
                    ? 'Messaging is blocked.'
                    : 'This conversation is read-only.',
            textAlign: TextAlign.center),
      );
    }
    return JobChatComposer(
      key: const ValueKey('job-chat-composer'),
      input: _input,
      compact: compact,
      sending: _sending,
      onSend: _sending || _updating ? null : _send,
    );
  }

  @override
  Widget build(BuildContext context) {
    _visible = ModalRoute.isCurrentOf(context) ?? true;
    if (_visible && _pendingRefresh) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_pendingRefresh) unawaited(_refresh());
      });
    }
    final chat = _chat;
    final asEmployer = _asEmployer;
    if (chat != null) {
      final scope = asEmployer ? 'hire_service' : 'find_job';
      final allowed = ref
          .watch(userAccessProvider.select((access) => access.allows(scope)));
      if (!allowed) return RestrictedAccessScreen(scope: scope);
    }
    return Scaffold(
      backgroundColor: context.gx.card,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: LayoutBuilder(builder: (context, box) {
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              final height = box.maxHeight / scale;
              final compact = height < 460;
              final width = box.maxWidth / scale;
              final compactSafety = height < 520 || width < 285;
              final showActions = height >= 350 && width >= 245;
              return Column(children: [
                if (height >= 180) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      const BackButton(),
                      Expanded(
                        child: chat != null && height >= 210
                            ? JobChatHeading(chat: chat, asEmployer: asEmployer)
                            : Text(
                                chat?.peerName(asEmployer: asEmployer) ??
                                    'Job chat',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.bold)),
                      ),
                      if (chat != null)
                        PopupMenuButton<_Action>(
                          icon: const Icon(Icons.more_vert),
                          onSelected: _act,
                          itemBuilder: (_) => [
                            for (final action in _Action.values)
                              PopupMenuItem(
                                  value: action, child: Text(_label(action))),
                          ],
                        ),
                    ]),
                  ),
                  const Divider(height: 1),
                ],
                if (_error != null && chat == null)
                  Expanded(
                      child: Center(
                    child: TextButton(
                        onPressed: _unavailable ? null : _refresh,
                        child: Text(_error!)),
                  )),
                if (_error != null && chat != null)
                  TextButton(onPressed: _refresh, child: Text(_error!)),
                if (chat == null && _error == null)
                  const Expanded(
                      child: Center(child: CircularProgressIndicator())),
                if (chat != null) ...[
                  Expanded(
                    child: JobChatHistory(
                        chat: chat, scroll: _scroll, asEmployer: asEmployer),
                  ),
                  if (height >= 320)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: JobChatSafety(compact: compactSafety),
                    ),
                  _composer(chat, compact),
                  if (showActions) ...[
                    const Divider(height: 1),
                    _actions(width),
                  ],
                ],
              ]);
            }),
          ),
        ),
      ),
    );
  }
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog();

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  String? _reason;
  String _details = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: const Text('Report User'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Choose a reason for Gixbee to review.'),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            decoration: const InputDecoration(labelText: 'Reason'),
            isExpanded: true,
            items: [
              for (final entry in const {
                'SPAM': 'Spam',
                'FRAUD': 'Fraud',
                'HARASSMENT': 'Harassment',
                'INAPPROPRIATE': 'Inappropriate behaviour',
                'SUSPICIOUS': 'Suspicious activity',
                'OTHER': 'Other',
              }.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (value) => setState(() => _reason = value),
          ),
          const SizedBox(height: 12),
          TextField(
            maxLines: 3,
            maxLength: 1000,
            decoration: const InputDecoration(labelText: 'Details (optional)'),
            onChanged: (value) => _details = value,
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: GixbeeTheme.greenAction),
            onPressed: _reason == null
                ? null
                : () => Navigator.pop(context, (_reason!, _details)),
            child: const Text('Submit report'),
          ),
        ],
      );
}
