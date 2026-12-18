import '../../shared/widgets/module_route.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/business_repository.dart' show myBusinessesProvider;
import '../../repositories/business_transfer_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';

typedef _Query = ({String? businessId, int offset});

final _pages =
    FutureProvider.autoDispose.family<TransferPage, _Query>((ref, q) {
  return ref
      .watch(businessTransferRepositoryProvider)
      .list(businessId: q.businessId, offset: q.offset);
});

/// Refresh both participants' views on delivery. A notification tap opens
/// server-authorized transfers even if the recipient owns no businesses.
Future<void> handleBusinessTransferNotification(
  BuildContext context,
  WidgetRef ref, {
  required bool fromUserGesture,
  String? businessId,
}) async {
  ref.invalidate(myBusinessesProvider);
  ref.invalidate(_pages);
  if (!fromUserGesture) return;
  await Navigator.push<void>(
    context,
    ModuleRoute.business(
      builder: (_) => BusinessTransferScreen(
        filterBusinessId: businessId?.isNotEmpty == true ? businessId : null,
      ),
    ),
  );
}

String _date(DateTime time) => DateFormat('d MMM y, h:mm a').format(time);

String _terms(BusinessTransfer item) {
  final review = item.businessType == 'HIRING'
      ? 'The new owner must reconfirm the hiring profile and submit verification details.'
      : 'The business needs review if a verification document is removed.';
  return 'Completion removes staff and hall assignments, personal contact details and the current owner’s verification documents. '
      '$review Personal funds, plans and payment history stay with their original accounts. '
      'Ongoing transactions may block completion.';
}

class BusinessTransferScreen extends ConsumerStatefulWidget {
  const BusinessTransferScreen({
    super.key,
    this.business,
    this.filterBusinessId,
    this.onChanged,
  }) : assert(business == null || filterBusinessId == null);

  /// Only an owner opening the business dashboard can initiate a transfer.
  final Business? business;

  /// A push may narrow incoming and outgoing history without granting owner actions.
  final String? filterBusinessId;
  final VoidCallback? onChanged;

  @override
  ConsumerState<BusinessTransferScreen> createState() =>
      _BusinessTransferScreenState();
}

class _BusinessTransferScreenState
    extends ConsumerState<BusinessTransferScreen> {
  int _offset = 0;
  bool _busy = false;
  String? _error;
  final _scroll = ScrollController();

  _Query get _query => (
        businessId: widget.business?.id ?? widget.filterBusinessId,
        offset: _offset,
      );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _refresh() {
    if (_busy) return;
    setState(() => _error = null);
    ref.invalidate(_pages(_query));
  }

  void _go(int offset) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _offset = offset;
      _error = null;
    });
  }

  Future<void> _submit(
      Future<void> Function(BusinessTransferRepository) request) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await request(ref.read(businessTransferRepositoryProvider));
      if (!mounted) return;
      ref.invalidate(myBusinessesProvider);
      widget.onChanged?.call();
      _go(0);
    } catch (e) {
      if (!mounted) return;
      _error = apiErrorMessage(e);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        // Server time and the other participant can change the allowed actions.
        ref.invalidate(_pages);
      }
    }
  }

  Future<void> _act(BusinessTransfer item, TransferAction action,
      [String? otp]) async {
    if (_busy) return;
    final confirmation = switch (action) {
      TransferAction.accept => (
          'Accept transfer?',
          'Complete the transfer after a 24-hour hold and within 7 days of accepting. Either person can cancel before completion.\n\n${_terms(item)}',
        ),
      TransferAction.decline => (
          'Decline transfer?',
          'The current owner will keep the business.'
        ),
      TransferAction.cancel => (
          'Cancel transfer?',
          'This ends the request. Ownership will stay with the current owner.'
        ),
      TransferAction.complete => (
          'Complete transfer?',
          'You will become the owner. This action is final.\n\n${_terms(item)}'
        ),
      _ => null,
    };
    if (confirmation != null) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(confirmation.$1),
          content: Text(
              '${item.businessName}\n${item.outgoing ? 'To' : 'From'} ${item.counterparty}\n\n${confirmation.$2}'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Back')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Confirm')),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _submit((repo) => repo.act(item.id, action, otp: otp));
  }

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(_pages(_query));
    final business = widget.business;
    return BusinessWorkspace(
        builder: (context) => Scaffold(
              appBar: AppBar(
                title: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(business == null
                        ? 'Ownership transfers'
                        : 'Transfer ownership')),
                actions: [
                  IconButton(
                    tooltip: 'Refresh transfers',
                    onPressed: _busy ? null : _refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
                bottom: _busy
                    ? const PreferredSize(
                        preferredSize: Size.fromHeight(3),
                        child: LinearProgressIndicator(minHeight: 3),
                      )
                    : null,
              ),
              body: page.when(
                skipLoadingOnRefresh: false,
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => GxNetworkError(error: e, onRetry: _refresh),
                data: (data) {
                  final open = data.items.where((item) => item.active);
                  final history = data.items.where((item) => !item.active);
                  final start = data.canStart &&
                      _offset == 0 &&
                      open.isEmpty &&
                      business?.status == 'VERIFIED';
                  return Center(
                      child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: AbsorbPointer(
                      absorbing: _busy,
                      child: ListView(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                        children: [
                          if (_error != null)
                            Semantics(
                                liveRegion: true,
                                child: Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Text(_error!,
                                      style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error)),
                                )),
                          if (start && business != null)
                            _StartTransfer(
                              name: business.name,
                              submit: (phone) => _submit(
                                  (repo) => repo.start(business.id, phone)),
                            ),
                          if (data.items.isEmpty && !start)
                            BusinessSectionHeading(
                              icon: Icons.swap_horiz_rounded,
                              title: 'No transfers yet',
                              subtitle: business == null
                                  ? 'Incoming requests appear here. To send one, open More actions on a verified business and choose Transfer ownership.'
                                  : 'This business is not available for transfer.',
                            ),
                          for (final item in open) _card(context, item),
                          if (history.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                              child: Text('History',
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                            ),
                          for (final item in history) _card(context, item),
                          if (_offset > 0 || data.hasMore)
                            Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 12,
                                children: [
                                  if (_offset > 0)
                                    OutlinedButton(
                                        onPressed: () => _go(_offset -
                                            BusinessTransferRepository
                                                .pageSize),
                                        child: const Text('Previous')),
                                  if (data.hasMore)
                                    FilledButton(
                                        onPressed: () => _go(_offset +
                                            BusinessTransferRepository
                                                .pageSize),
                                        child: const Text('Next')),
                                ]),
                        ],
                      ),
                    ),
                  ));
                },
              ),
            ));
  }

  Widget _card(BuildContext context, BusinessTransfer item) {
    final ready = item.canComplete && !item.outgoing;
    final label = switch (item.status) {
      'PENDING_OTP' => 'Verify ownership',
      'PENDING_ACCEPTANCE' => 'Awaiting acceptance',
      'HOLD' => ready ? 'Ready to complete' : '24-hour hold',
      'COMPLETED' => 'Completed',
      'DECLINED' => 'Declined',
      'CANCELLED' => 'Cancelled',
      'EXPIRED' => 'Expired',
      _ => 'Unavailable',
    };
    final theme = Theme.of(context);
    return Card(
      key: ValueKey(item.id),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Row(children: [
                Icon(
                    item.outgoing
                        ? Icons.north_east_rounded
                        : Icons.south_west_rounded,
                    size: 20,
                    color: businessAccent(context)),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(label,
                        style: theme.textTheme.labelLarge?.copyWith(
                            color: businessAccent(context),
                            fontWeight: FontWeight.w800))),
              ]),
              Text(item.businessName, style: theme.textTheme.titleLarge),
              Text('${item.outgoing ? 'To' : 'From'} ${item.counterparty}'),
              if (item.status == 'PENDING_OTP' && item.outgoing)
                _VerifyTransfer(
                  item: item,
                  verify: (otp) => _act(item, TransferAction.verify, otp),
                  resend: () => _act(item, TransferAction.resend),
                ),
              if (item.status == 'PENDING_ACCEPTANCE')
                Text(item.outgoing
                    ? 'Once the recipient accepts, the 24-hour hold begins.'
                    : 'Accept to start the 24-hour hold. You must return to complete the transfer.'),
              if (item.status == 'HOLD') ...[
                if (item.holdUntil != null)
                  Text('Hold ends ${_date(item.holdUntil!)}',
                      style: theme.textTheme.titleSmall),
                Text(item.outgoing
                    ? 'The recipient must complete the transfer after the hold.'
                    : ready
                        ? 'Review the details before taking ownership.'
                        : 'Refresh after the hold ends to complete the transfer.'),
              ],
              if (item.active &&
                  item.expiresAt != null &&
                  item.status != 'PENDING_OTP')
                Text('Expires ${_date(item.expiresAt!)}',
                    style: theme.textTheme.bodySmall),
              if (!item.active && item.updatedAt != null)
                Text(_date(item.updatedAt!), style: theme.textTheme.bodySmall),
              if (item.active)
                Wrap(spacing: 8, runSpacing: 4, children: [
                  if (!item.outgoing &&
                      item.status == 'PENDING_ACCEPTANCE') ...[
                    FilledButton(
                        onPressed: () => _act(item, TransferAction.accept),
                        child: const Text('Accept')),
                    TextButton(
                        onPressed: () => _act(item, TransferAction.decline),
                        child: const Text('Decline')),
                  ],
                  if (item.status == 'HOLD' && ready)
                    FilledButton(
                        onPressed: () => _act(item, TransferAction.complete),
                        child: const Text('Complete transfer')),
                  if (item.outgoing || item.status == 'HOLD')
                    TextButton(
                        onPressed: () => _act(item, TransferAction.cancel),
                        child: const Text('Cancel transfer')),
                ]),
            ]),
      ),
    );
  }
}

class _StartTransfer extends StatefulWidget {
  const _StartTransfer({required this.name, required this.submit});
  final String name;
  final ValueChanged<String> submit;

  @override
  State<_StartTransfer> createState() => _StartTransferState();
}

class _StartTransferState extends State<_StartTransfer> {
  final _phone = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  void _send() {
    var phone = _phone.text.trim().replaceAll(RegExp(r'[()\s-]'), '');
    phone = phone.replaceFirst(RegExp(r'^\+?91(?=\d{10}$)'), '');
    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(phone)) {
      setState(() => _error = 'Enter a valid 10-digit Indian mobile number.');
      return;
    }
    widget.submit(phone);
  }

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Text(widget.name, style: Theme.of(context).textTheme.titleLarge),
              const Text(
                  'Enter the mobile number the new owner uses for Gixbee. We’ll send a verification code to your own registered mobile.'),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                decoration: InputDecoration(
                  labelText: 'New owner’s mobile number',
                  hintText: '10 digits or +91',
                  errorText: _error,
                  errorMaxLines: 2,
                  prefixIcon: const Icon(Icons.phone_outlined),
                ),
              ),
              FilledButton.icon(
                onPressed: _send,
                icon: const Icon(Icons.sms_outlined),
                label: const Text('Send OTP'),
              ),
              const Text(
                  'The recipient has 24 hours to accept. After a 24-hour hold, they must complete the transfer within 7 days of acceptance. You can cancel before completion.'),
            ],
          ),
        ),
      );
}

class _VerifyTransfer extends StatefulWidget {
  const _VerifyTransfer(
      {required this.item, required this.verify, required this.resend});
  final BusinessTransfer item;
  final ValueChanged<String> verify;
  final VoidCallback resend;

  @override
  State<_VerifyTransfer> createState() => _VerifyTransferState();
}

class _VerifyTransferState extends State<_VerifyTransfer> {
  final _otp = TextEditingController();
  bool _acknowledged = false;
  String? _error;
  Timer? _cooldown;

  @override
  void initState() {
    super.initState();
    _scheduleResend();
  }

  @override
  void didUpdateWidget(_VerifyTransfer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.resendAvailableAt != widget.item.resendAvailableAt) {
      _scheduleResend();
    }
  }

  void _scheduleResend() {
    _cooldown?.cancel();
    final wait = widget.item.resendAvailableAt?.difference(DateTime.now());
    if (wait != null && wait > Duration.zero) {
      _cooldown = Timer(wait, () => setState(() => _cooldown = null));
    }
  }

  @override
  void dispose() {
    _cooldown?.cancel();
    _otp.dispose();
    super.dispose();
  }

  void _verify() {
    if (_otp.text.length != 6) {
      setState(() => _error = 'Enter the 6-digit OTP.');
    } else if (!_acknowledged) {
      setState(() => _error = 'Confirm that you understand what will change.');
    } else {
      widget.verify(_otp.text);
      _otp.clear();
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          const Text(
              'Check the recipient above before sending this invitation. Enter the code sent to your own mobile. Never share it.'),
          TextField(
            controller: _otp,
            keyboardType: TextInputType.number,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            decoration: const InputDecoration(
              labelText: '6-digit OTP',
              prefixIcon: Icon(Icons.lock_outline),
            ),
          ),
          if (widget.item.otpExpiresAt != null)
            Text('OTP expires ${_date(widget.item.otpExpiresAt!)}',
                style: Theme.of(context).textTheme.bodySmall),
          Text(_terms(widget.item)),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _acknowledged,
            title: const Text('I understand what will change'),
            onChanged: (checked) => setState(() {
              _acknowledged = checked == true;
              _error = null;
            }),
          ),
          if (_error != null)
            Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          Wrap(spacing: 8, children: [
            FilledButton(onPressed: _verify, child: const Text('Verify OTP')),
            OutlinedButton(
              onPressed: widget.item.resendAvailableAt == null ||
                      _cooldown?.isActive == true
                  ? null
                  : widget.resend,
              child: const Text('Resend OTP'),
            ),
          ]),
          if (widget.item.resendAvailableAt == null)
            const Text(
                'All three codes have been sent. Use your latest code or cancel and start again.')
          else if (_cooldown?.isActive == true)
            Text(
                'Resend available at ${DateFormat('h:mm:ss a').format(widget.item.resendAvailableAt!)}',
                style: Theme.of(context).textTheme.bodySmall),
        ],
      );
}
