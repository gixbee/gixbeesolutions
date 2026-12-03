import '../../shared/widgets/business_workspace.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../repositories/business_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/widgets/gx_snackbar.dart';
import 'operator_schedule_screen.dart';

const _roles = {
  'OPERATOR': 'Operator',
  'MANAGER': 'Manager',
  'CASHIER': 'Cashier',
  'RECEPTIONIST': 'Receptionist',
  'TRAINER': 'Trainer',
};

final _operatorsProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String?>((ref, businessId) {
  return ref
      .watch(businessRepositoryProvider)
      .listOperators(businessId: businessId);
});

void _showError(BuildContext context, Object error, String fallback) {
  final body = error is DioException ? error.response?.data : null;
  showGxSnack(
    context,
    body is Map && body['message'] is String
        ? body['message'] as String
        : fallback,
    type: GxSnackType.error,
  );
}

class BusinessOperatorsScreen extends ConsumerStatefulWidget {
  const BusinessOperatorsScreen({super.key, required this.business});

  final Business business;

  @override
  ConsumerState<BusinessOperatorsScreen> createState() =>
      _BusinessOperatorsScreenState();
}

class _BusinessOperatorsScreenState
    extends ConsumerState<BusinessOperatorsScreen> {
  final _phone = TextEditingController();
  String _role = 'OPERATOR';
  String? _invitedNumber;
  bool _busy = false;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _invite() async {
    final digits = _phone.text.replaceAll(RegExp(r'[ +()\-]'), '');
    final national = digits.length == 12 && digits.startsWith('91')
        ? digits.substring(2)
        : digits;
    if (!RegExp(r'^\d{10}$').hasMatch(national)) {
      showGxSnack(context, 'Enter a valid 10-digit mobile number',
          type: GxSnackType.error);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(businessRepositoryProvider)
          .inviteOperator(widget.business.id, national, _role);
      if (!mounted) return;
      _phone.clear();
      ref.invalidate(_operatorsProvider(widget.business.id));
      setState(() => _invitedNumber = national);
    } catch (error) {
      if (mounted) _showError(context, error, 'Could not invite this operator');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareInvitation(String number) async {
    final uri = Uri.https('wa.me', '/91$number', {
      'text': 'I invited you to join ${widget.business.name} on Gixbee. '
          'Open List My Business, then Operator access to review the invitation.',
    });
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
          mounted) {
        showGxSnack(context, 'Could not open WhatsApp',
            type: GxSnackType.error);
      }
    } catch (_) {
      if (mounted) {
        showGxSnack(context, 'Could not open WhatsApp',
            type: GxSnackType.error);
      }
    }
  }

  Future<void> _remove(Map<String, dynamic> operator) async {
    final invited = operator['status'] == 'INVITED';
    final action = invited ? 'Cancel invitation' : 'Remove operator';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$action?'),
        content: Text(invited
            ? 'They will no longer be able to accept.'
            : 'Their access to this business will end.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Back')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action)),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(businessRepositoryProvider)
          .removeOperator(widget.business.id, operator['userId'] as String);
      if (!mounted) return;
      setState(() => _invitedNumber = null);
      ref.invalidate(_operatorsProvider(widget.business.id));
    } catch (error) {
      if (mounted) _showError(context, error, 'Could not update access');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final provider = _operatorsProvider(widget.business.id);
    final operators = ref.watch(provider);
    final number = _invitedNumber;
    return Scaffold(
      appBar: AppBar(title: const Text('Operators')),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(provider.future),
        child: ListView(
          padding: const EdgeInsets.all(16),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            BusinessSectionHeading(
              icon: Icons.group_outlined,
              title: widget.business.name,
              subtitle: 'Invite staff and manage their access.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration:
                  const InputDecoration(labelText: 'Registered mobile number'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _role,
              decoration: const InputDecoration(labelText: 'Staff role'),
              items: [
                for (final role in _roles.entries)
                  DropdownMenuItem(value: role.key, child: Text(role.value)),
              ],
              onChanged: _busy
                  ? null
                  : (role) => setState(() => _role = role ?? 'OPERATOR'),
            ),
            if (widget.business.type == 'SHOP' &&
                (_role == 'CASHIER' || _role == 'MANAGER'))
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                    'This role can redeem coupons for this shop after accepting.'),
              ),
            if (widget.business.type == 'SERVICE' &&
                const {'OPERATOR', 'MANAGER', 'RECEPTIONIST'}.contains(_role))
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                    'After accepting, this role can manage the verified business calendar and see confirmed bookings.'),
              ),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: _busy ? null : _invite,
                child: const Text('Send in-app invitation')),
            if (number != null)
              ListTile(
                title: const Text('Invitation pending'),
                subtitle: const Text('They can respond under Operator access.'),
                trailing: TextButton(
                    onPressed: () => _shareInvitation(number),
                    child: const Text('WhatsApp')),
              ),
            const Divider(),
            operators.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, __) => const ListTile(
                  title:
                      Text('Could not load operators. Pull down to refresh.')),
              data: (rows) => rows.isEmpty
                  ? const ListTile(title: Text('No operators yet'))
                  : Column(children: [
                      for (final row in rows)
                        ListTile(
                          title: Text(
                              (row['name'] as String?)?.trim().isNotEmpty ==
                                      true
                                  ? row['name'] as String
                                  : 'Gixbee user'),
                          subtitle: Text(
                              '${_roles[row['role']]} · ${row['status'] == 'INVITED' ? 'Invited' : 'Active'}'),
                          trailing: TextButton(
                            onPressed: _busy ? null : () => _remove(row),
                            child: Text(row['status'] == 'INVITED'
                                ? 'Cancel'
                                : 'Remove'),
                          ),
                        ),
                    ]),
            ),
          ],
        ),
      ),
    );
  }
}

class OperatorAccessScreen extends ConsumerStatefulWidget {
  const OperatorAccessScreen({super.key});

  @override
  ConsumerState<OperatorAccessScreen> createState() =>
      _OperatorAccessScreenState();
}

class _OperatorAccessScreenState extends ConsumerState<OperatorAccessScreen> {
  bool _busy = false;

  Future<void> _respond(String id, bool accept) async {
    setState(() => _busy = true);
    try {
      await ref
          .read(businessRepositoryProvider)
          .respondToOperatorInvite(id, accept: accept);
      if (mounted) ref.invalidate(_operatorsProvider(null));
    } catch (error) {
      if (mounted) {
        _showError(context, error, 'Could not update this invitation');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _redeem(String id, String businessName) async {
    var code = '';
    final submitted = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Redeem coupon at $businessName'),
        content: TextField(
          decoration: const InputDecoration(labelText: 'Customer coupon code'),
          textCapitalization: TextCapitalization.characters,
          onChanged: (value) => code = value,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, code.trim()),
              child: const Text('Redeem')),
        ],
      ),
    );
    if (submitted == null || !mounted) return;
    if (submitted.isEmpty) {
      showGxSnack(context, 'Enter the customer’s coupon code',
          type: GxSnackType.error);
      return;
    }
    setState(() => _busy = true);
    try {
      final title = await ref
          .read(businessRepositoryProvider)
          .redeemAsOperator(id, submitted);
      if (mounted) {
        showGxSnack(context, 'Redeemed $title', type: GxSnackType.success);
      }
    } catch (error) {
      if (mounted) _showError(context, error, 'Could not redeem this coupon');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final provider = _operatorsProvider(null);
    return Scaffold(
      appBar: AppBar(title: const Text('Operator access')),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(provider.future),
        child: ListView(
          padding: const EdgeInsets.all(16),
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            ref.watch(provider).when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (_, __) => const ListTile(
                      title: Text(
                          'Could not load operator access. Pull down to refresh.')),
                  data: (rows) => rows.isEmpty
                      ? const ListTile(
                          title:
                              Text('No operator invitations or active access'))
                      : Column(children: [
                          for (final row in rows) ...[
                            ListTile(
                              title: Text(row['businessName'] as String),
                              subtitle: Text(
                                  '${_roles[row['role']]} · ${row['status'] == 'INVITED' ? 'Invitation pending' : 'Active'}'),
                            ),
                            if (row['status'] == 'INVITED')
                              Wrap(spacing: 8, children: [
                                FilledButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _respond(
                                          row['businessId'] as String, true),
                                  child: const Text('Accept'),
                                ),
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _respond(
                                          row['businessId'] as String, false),
                                  child: const Text('Decline'),
                                ),
                              ]),
                            if (row['canRedeem'] == true)
                              FilledButton(
                                onPressed: _busy
                                    ? null
                                    : () => _redeem(row['businessId'] as String,
                                        row['businessName'] as String),
                                child: const Text('Redeem coupon'),
                              ),
                            if (row['canManageSchedule'] == true)
                              FilledButton(
                                onPressed: () => Navigator.push<void>(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => OperatorScheduleScreen(
                                            businessId:
                                                row['businessId'] as String,
                                            businessName:
                                                row['businessName'] as String,
                                          )),
                                ),
                                child: const Text('Calendar and bookings'),
                              ),
                            const Divider(),
                          ],
                        ]),
                ),
          ],
        ),
      ),
    );
  }
}
