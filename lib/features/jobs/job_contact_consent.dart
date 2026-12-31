import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/matching_repository.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../messages/chat_policies_screen.dart';

/// Confirming here only sends a request. The candidate must still approve
/// sharing their number for this specific application.
Future<bool> confirmJobContactRequest(
  BuildContext context, {
  required String? candidateName,
  required bool Function() stillAvailable,
}) async {
  if (ModalRoute.of(context)?.isCurrent == false) return false;
  final name = candidateName?.trim() ?? '';
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      void close(bool send) {
        if (ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context, send);
        }
      }

      return AlertDialog(
        backgroundColor: context.gx.card,
        scrollable: true,
        icon: Icon(Icons.privacy_tip_outlined,
            size: 36, color: context.gxSuccessInk),
        title: const Text('Request contact number?'),
        content: Text(
          'Ask ${name.isEmpty ? 'this candidate' : name} to share their registered mobile number for this application? '
          'Their number stays private unless they approve your request.',
          style: TextStyle(color: context.gx.ink, height: 1.4),
        ),
        actions: [
          TextButton(
              onPressed: () => close(false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => close(true),
            style: FilledButton.styleFrom(
              backgroundColor: GixbeeTheme.greenAction,
              foregroundColor: Colors.white,
            ),
            child: const Text('Send Request'),
          ),
        ],
      );
    },
  );
  if (!context.mounted || confirmed != true) return false;
  if (stillAvailable()) return true;
  showGxSnack(context, 'This application changed. Please review it again.');
  return false;
}

/// Capture the exact request shown to the candidate. Refreshing a row while
/// the sheet is open must never transfer consent to a different request.
typedef JobContactRequest = ({
  String interestId,
  String employer,
  String? employerId,
  int revision,
});

JobContactRequest? pendingJobContact({
  required String? interestId,
  required String? chatId,
  required String? employer,
  String? employerId,
  required int? revision,
  required bool canChat,
  required bool requested,
  required bool shared,
}) {
  final name = employer?.trim() ?? '';
  if (!canChat ||
      !requested ||
      shared ||
      revision == null ||
      interestId == null ||
      interestId.isEmpty ||
      interestId != chatId ||
      name.isEmpty) {
    return null;
  }
  return (
    interestId: interestId,
    employer: name,
    employerId: employerId,
    revision: revision
  );
}

class ShareJobContactButton extends ConsumerStatefulWidget {
  const ShareJobContactButton({
    super.key,
    required this.request,
    required this.onRefresh,
    this.onShared,
    this.promptOnOpen = false,
  });

  final JobContactRequest request;
  final ValueChanged<Map<String, dynamic>>? onShared;
  final bool promptOnOpen;
  final Future<void> Function() onRefresh;

  @override
  ConsumerState<ShareJobContactButton> createState() =>
      _ShareJobContactButtonState();
}

class _ShareJobContactButtonState extends ConsumerState<ShareJobContactButton> {
  bool _busy = false;
  JobContactRequest? _answered;

  @override
  void initState() {
    super.initState();
    if (!widget.promptOnOpen) return;
    // A deep link to a pending request asks once. Scrolling the card off
    // screen and back must not reopen a sheet the candidate dismissed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final key = 'contact-prompt-${widget.request.interestId}';
      final storage = PageStorage.maybeOf(context);
      if (storage?.readState(context, identifier: key) == true) return;
      storage?.writeState(context, true, identifier: key);
      _confirm();
    });
  }

  Future<void> _confirm() async {
    final request = widget.request;
    if (_busy || _answered == request) return;
    dismissGxSnack();
    setState(() => _busy = true);
    try {
      final confirmed = await showModalBottomSheet<bool>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        backgroundColor: context.gx.card,
        constraints: const BoxConstraints(maxWidth: 520),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        clipBehavior: Clip.antiAlias,
        builder: (_) => _ConsentSheet(employer: request.employer),
      );
      if (!mounted || confirmed == null) return;
      if (widget.request != request) {
        showGxSnack(
            context, 'The application changed. Please review it again.');
        return;
      }
      try {
        final result =
            await ref.read(matchingRepositoryProvider).updateApplication(
          request.interestId,
          confirmed ? 'share-contact' : 'decline-contact',
          {'revision': request.revision},
        );
        if (!mounted) return;
        _answered = request;
        if (confirmed && request == widget.request) {
          widget.onShared?.call(result);
        }
        showGxSnack(
            context,
            confirmed
                ? 'Contact number shared with ${request.employer}.'
                : 'Request declined. Your number stays private.',
            type: GxSnackType.success);
      } catch (error) {
        if (!mounted) return;
        final status =
            error is DioException ? error.response?.statusCode : null;
        showGxSnack(
            context,
            const {403, 404, 409}.contains(status)
                ? 'This contact request has changed or is no longer available.'
                : 'Could not save your response. Please try again.',
            type: GxSnackType.error);
      }
      if (mounted) await widget.onRefresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_answered == widget.request) return const SizedBox.shrink();
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: GixbeeTheme.greenAction,
          foregroundColor: Colors.white,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        ),
        onPressed: _busy ? null : _confirm,
        icon: const Icon(Icons.phone_rounded, size: 18),
        label: const Text('Share My Contact Number',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}

class _ConsentSheet extends StatelessWidget {
  const _ConsentSheet({required this.employer});
  final String employer;

  @override
  Widget build(BuildContext context) {
    // A second tap during the sheet's exit animation must not pop the page.
    void respond(bool? answer) {
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, answer);
      }
    }

    final ink = context.gx.ink;
    final green = context.gxSuccessInk;
    final style = TextStyle(color: ink, fontSize: 15, height: 1.4);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Stack(alignment: Alignment.topCenter, children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Icon(Icons.verified_user_rounded,
                            color: GixbeeTheme.greenAction, size: 60),
                      ),
                      Align(
                        alignment: Alignment.topRight,
                        child: IconButton(
                          tooltip: 'Close',
                          onPressed: () => respond(null),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    Semantics(
                      header: true,
                      child: Text('Share your contact number?',
                          style: TextStyle(
                              color: ink,
                              fontSize: 22,
                              height: 1.2,
                              fontWeight: FontWeight.w800)),
                    ),
                    const SizedBox(height: 10),
                    Text.rich(
                        TextSpan(children: [
                          const TextSpan(text: 'The employer, '),
                          TextSpan(
                              text: employer,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w800)),
                          const TextSpan(
                              text:
                                  ', has requested your contact number for this job application.'),
                        ]),
                        style: style),
                    const SizedBox(height: 16),
                    Container(
                      decoration: BoxDecoration(
                        color: context.gxSuccessSurface,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      padding: const EdgeInsets.all(14),
                      child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.info_outline_rounded,
                                size: 23, color: green),
                            const SizedBox(width: 10),
                            Expanded(
                                child: Text(
                              'Your registered mobile number will be shared with this employer only after you confirm.',
                              style: style.copyWith(
                                  fontSize: 14, fontWeight: FontWeight.w600),
                            )),
                          ]),
                    ),
                    const SizedBox(height: 16),
                    Text(
                        'By sharing, you consent to Gixbee processing and sharing your number for recruitment communication, as per our',
                        style: style),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => const ChatPoliciesScreen()),
                        ),
                        style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            foregroundColor: green,
                            alignment: Alignment.centerLeft),
                        child: Text('Privacy Policy',
                            style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                                decoration: TextDecoration.underline,
                                decorationColor: green)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            LayoutBuilder(builder: (context, constraints) {
              final stacked = constraints.maxWidth < 304 ||
                  MediaQuery.textScalerOf(context).scale(14) > 17;
              final cancel = OutlinedButton(
                onPressed: () => respond(null),
                style: OutlinedButton.styleFrom(
                    foregroundColor: green,
                    side: BorderSide(color: green),
                    minimumSize: const Size(0, 48)),
                child: const Text('Cancel'),
              );
              final confirm = FilledButton(
                onPressed: () => respond(true),
                style: FilledButton.styleFrom(
                  backgroundColor: GixbeeTheme.greenAction,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  minimumSize: const Size(0, 48),
                ),
                child: const Text('Confirm & Share',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontWeight: FontWeight.bold)),
              );
              return stacked
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                          cancel,
                          const SizedBox(height: 8),
                          confirm,
                        ])
                  : Row(children: [
                      Expanded(flex: 4, child: cancel),
                      const SizedBox(width: 10),
                      Expanded(flex: 5, child: confirm),
                    ]);
            }),
            TextButton(
              onPressed: () => respond(false),
              child: const Text('Decline request'),
            ),
          ],
        ),
      ),
    );
  }
}
