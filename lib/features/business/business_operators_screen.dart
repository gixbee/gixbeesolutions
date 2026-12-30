import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../repositories/business_repository.dart';
import '../../shared/widgets/access_guard.dart';
import '../../shared/models/business.dart';
import '../../shared/models/business_subscription.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../hall_owner/hall_operator_workspace.dart';
import 'operator_hiring_screen.dart';
import 'operator_rental_screen.dart';
import 'operator_schedule_screen.dart';
import 'shop_subscription_screen.dart';
import 'shop_owner_dashboard.dart';
import 'service_subscription_screen.dart';

const _roles = {
  'OPERATOR': 'Operator',
  'MANAGER': 'Manager',
  'CASHIER': 'Cashier',
  'RECEPTIONIST': 'Receptionist',
  'TRAINER': 'Trainer',
  'HALL_OPERATOR': 'Hall operator',
};

const _businessRoles = {
  'SERVICE': ['OPERATOR', 'MANAGER', 'RECEPTIONIST', 'TRAINER'],
  'SHOP': ['CASHIER', 'MANAGER'],
  'HIRING': ['OPERATOR', 'MANAGER'],
  'RENTAL': ['OPERATOR', 'MANAGER'],
};

String _permissions(String type, String role) => switch (type) {
      'SERVICE' when role == 'TRAINER' =>
        'View the calendar and bookings without changing availability.',
      'SERVICE' => 'View bookings and manage calendar availability.',
      'SHOP' => 'Redeem customer coupons for this shop.',
      'HIRING' => 'View job openings, review applicants and update shortlists.',
      'RENTAL' =>
        'View items and rental requests and update item availability.',
      _ => 'Ask the owner to check your role.',
    };

String _operatorName(Map<String, dynamic> row) {
  final name = (row['name'] as String?)?.trim();
  return name == null || name.isEmpty ? 'Gixbee user' : name;
}

String? _nationalMobile(String number) {
  final digits = number.replaceAll(RegExp(r'[ +()\-]'), '');
  final national = digits.length == 12 && digits.startsWith('91')
      ? digits.substring(2)
      : digits;
  return RegExp(r'^\d{10}$').hasMatch(national) ? national : null;
}

String _operatorMobile(String? phone) {
  final registered = phone?.trim() ?? '';
  if (registered.isEmpty) return 'Mobile number unavailable';
  final national = _nationalMobile(registered);
  return national == null
      ? registered
      : '+91 ${national.substring(0, 5)} ${national.substring(5)}';
}

class _RolePicker extends StatelessWidget {
  const _RolePicker({
    required this.type,
    required this.role,
    required this.onChanged,
  });

  final String type;
  final String? role;
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: role,
            isExpanded: true,
            itemHeight: null,
            decoration: const InputDecoration(labelText: 'Staff role'),
            items: [
              for (final code in _businessRoles[type]!)
                DropdownMenuItem(value: code, child: Text(_roles[code]!)),
            ],
            onChanged: onChanged,
          ),
          const SizedBox(height: 8),
          Text(
            role == null
                ? 'Choose a replacement for the previous role.'
                : _permissions(type, role!),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
}

String operatorRoleLabel(String? role) => _roles[role] ?? 'Previous role';

bool supportsOperatorInvitation(Map<String, dynamic> row) {
  final type = row['businessType'];
  return type == null || _businessRoles[type]?.contains(row['role']) == true;
}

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

/// Reconcile with the server after a response, including a stale invitation
/// that the owner may have just cancelled on another device.
Future<void> respondToInvitation(
    BuildContext context, WidgetRef ref, String businessId, bool accept) async {
  try {
    await ref
        .read(businessRepositoryProvider)
        .respondToOperatorInvite(businessId, accept: accept);
    if (context.mounted) {
      // The scaffold positions feedback above the fixed Add Business button.
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(gxSnackBar(
            accept ? 'Invitation accepted.' : 'Invitation declined.',
            type: GxSnackType.success));
    }
  } catch (error) {
    if (context.mounted) {
      _showError(context, error, 'Could not update this invitation');
    }
  } finally {
    if (context.mounted) {
      // Keep the response buttons disabled until the updated list arrives.
      try {
        final refreshed = ref.refresh(myOperatorAccessProvider.future);
        await refreshed;
      } catch (_) {
        // The list provides its own retry state.
      }
    }
  }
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
  late String? _role = _businessRoles[widget.business.type]?.first;
  String? _invitedNumber;
  bool _busy = false;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  void _refreshPlan() {
    final business = widget.business;
    if (business.type == 'SHOP') {
      ref.invalidate(shopSubscriptionProvider(business.id));
    } else if (business.type == 'SERVICE') {
      ref.invalidate(serviceSubscriptionProvider(business.id));
    }
  }

  Future<void> _invite() async {
    final role = _role;
    if (role == null || _busy) return;
    final national = _nationalMobile(_phone.text);
    if (national == null) {
      showGxSnack(context, 'Enter a valid 10-digit mobile number',
          type: GxSnackType.error);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(businessRepositoryProvider)
          .inviteOperator(widget.business.id, national, role);
      if (!mounted) return;
      _phone.clear();
      ref.invalidate(businessOperatorsProvider(widget.business.id));
      _refreshPlan();
      setState(() => _invitedNumber = national);
    } catch (error) {
      if (mounted && await handleServiceRestriction(context, ref, widget.business, error)) return;
      if (mounted) _showError(context, error, 'Could not invite this operator');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareInvitation(String number) async {
    final uri = Uri.https('wa.me', '/91$number', {
      'text': 'I invited you to join ${widget.business.name} on Gixbee. '
          'Open List My Business to review the invitation.',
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

  Future<void> _editRole(Map<String, dynamic> row) async {
    final type = widget.business.type;
    final current = row['role'] as String?;
    String? selected = _businessRoles[type]!.contains(current) ? current : null;
    final role = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text('Edit role for ${_operatorName(row)}'),
          scrollable: true,
          content: _RolePicker(
            type: type,
            role: selected,
            onChanged: (value) => update(() => selected = value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: selected == null || selected == current
                  ? null
                  : () => Navigator.pop(context, selected),
              child: const Text('Save changes'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || role == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(businessRepositoryProvider).updateOperatorRole(
          widget.business.id, row['userId'] as String, role);
      if (mounted) {
        ref.invalidate(businessOperatorsProvider(widget.business.id));
      }
    } catch (error) {
      if (mounted) _showError(context, error, 'Could not update the role');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setEnabled(Map<String, dynamic> row, bool enabled) async {
    setState(() => _busy = true);
    final id = widget.business.id;
    try {
      await ref.read(businessRepositoryProvider).setShopOperatorEnabled(id, row['userId'] as String, enabled);
      if (!mounted) return;
      ref.invalidate(businessOperatorsProvider(id));
      _refreshPlan();
      showGxSnack(context, enabled ? 'Operator enabled' : 'Operator disabled');
    } catch (error) {
      if (mounted) _showError(context, error, 'Could not change operator access');
    } finally {
      if (mounted) setState(() => _busy = false);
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
      ref.invalidate(businessOperatorsProvider(widget.business.id));
      _refreshPlan();
    } catch (error) {
      if (mounted) _showError(context, error, 'Could not update access');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    void refreshOnPlanChange(AsyncValue<BusinessSubscription<BusinessPlan>>? previous,
        AsyncValue<BusinessSubscription<BusinessPlan>> next) {
      if (previous?.value != null && next.value != null &&
          previous?.value?.current.code != next.value?.current.code) {
        ref.invalidate(businessOperatorsProvider(widget.business.id));
      }
    }
    if (widget.business.type == 'SHOP') {
      ref.listen(shopSubscriptionProvider(widget.business.id), refreshOnPlanChange);
    } else if (widget.business.type == 'SERVICE') {
      ref.listen(serviceSubscriptionProvider(widget.business.id), refreshOnPlanChange);
    }
    return BusinessWorkspace(builder: _buildWorkspace);
  }

  Widget _operatorCard(
      BuildContext context, Map<String, dynamic> row, List<String>? roles) {
    final invited = row['status'] == 'INVITED';
    final role = _roles[row['role']] ?? 'Previous role';
    final text = Theme.of(context).textTheme;
    return Card(
      key: ValueKey(row['userId'] as String),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: context.gx.card2,
                  foregroundColor: context.gxAccentInk,
                  child: const Icon(Icons.person_outline_rounded, size: 26),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Container(
                    padding: const EdgeInsetsDirectional.only(start: 12),
                    decoration: BoxDecoration(
                      border: BorderDirectional(
                        start: BorderSide(color: context.gx.border),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_operatorName(row),
                            style: text.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800)),
                        Text('$role · ${row['shopDisabled'] == true ? 'Disabled' : row['planAllowed'] == false ? 'Paused by plan' : invited ? 'Invited' : 'Active'}',
                            style: text.bodyMedium
                                ?.copyWith(color: context.gxMutedInk)),
                        const SizedBox(height: 4),
                        Text(_operatorMobile(row['phoneNumber'] as String?),
                            textDirection: TextDirection.ltr,
                            style: text.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if ((widget.business.type == 'SHOP' || widget.business.type == 'RENTAL') && !invited)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Operator access'),
                value: row['shopDisabled'] != true,
                onChanged: _busy ? null : (on) => _setEnabled(row, on),
              ),
            if (roles != null && !roles.contains(row['role']))
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Edit this role to restore staff access.'),
              ),
            const SizedBox(height: 12),
            const Divider(height: 1),
            Row(
              children: [
                if (roles != null) ...[
                  Expanded(
                    child: TextButton.icon(
                      onPressed: _busy || row['planAllowed'] == false ? null : () => _editRole(row),
                      icon: const Icon(Icons.edit_outlined, size: 19),
                      label: const Text('Edit role'),
                    ),
                  ),
                  SizedBox(
                      height: 16,
                      child:
                          VerticalDivider(width: 1, color: context.gx.border)),
                ],
                Expanded(
                  child: TextButton.icon(
                    onPressed: _busy ? null : () => _remove(row),
                    style: TextButton.styleFrom(
                        foregroundColor: context.gxMutedInk),
                    icon: const Icon(Icons.delete_outline_rounded, size: 20),
                    label: Text(invited ? 'Cancel' : 'Remove'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWorkspace(BuildContext context) {
    final provider = businessOperatorsProvider(widget.business.id);
    final operators = ref.watch(provider);
    final number = _invitedNumber;
    final type = widget.business.type;
    final AsyncValue<BusinessSubscription<BusinessPlan>>? access = switch (type) {
      'SHOP' => ref.watch(shopSubscriptionProvider(widget.business.id)),
      'SERVICE' => ref.watch(serviceSubscriptionProvider(widget.business.id)),
      _ => null,
    };
    final sub = access?.value;
    final roles = _businessRoles[type];
    return Scaffold(
      appBar: AppBar(title: const Text('Operators')),
      body: RefreshIndicator(
        onRefresh: () {
          _refreshPlan();
          return ref.refresh(provider.future);
        },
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
            if (type == 'SHOP')
              const Padding(padding: EdgeInsets.only(bottom: 12), child: Text(
                'Cashiers can find, redeem and cancel coupons. Managers can also publish offers and manage daily batches. Only the owner can change billing, staff or the business profile.')),
            if (sub != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text('${sub.current.name} · ${sub.activeOperators} active · ${sub.pendingOperators} invited\n'
                    'Additional operator limit: ${sub.current.operators}. Invitations reserve a place.'),
              ),
            if (roles == null)
              const Text('Staff roles are unavailable for this business type.')
            else if (access != null && sub == null)
              access.hasError
                  ? TextButton(onPressed: _refreshPlan,
                      child: const Text('Could not load operator limits. Retry'))
                  : const LinearProgressIndicator()
            else if (sub is ServiceSubscription && sub.fullOperators)
              ServicePlanNotice(business: widget.business, subscription: sub,
                  feature: ServiceFeature.operators)
            else if (sub != null && sub.fullOperators)
              ShopPlanNotice(
                business: widget.business,
                message: sub.current.operators == 0
                    ? 'Only the owner can manage this shop on Free.'
                    : 'Operator limit reached. Remove an operator or cancel an invitation to free up a place.',
                suggestedPlan: sub.nextPlan,
              )
            else ...[
              TextField(
                controller: _phone,
                enabled: !_busy,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                    labelText: 'Registered mobile number'),
              ),
              const SizedBox(height: 12),
              _RolePicker(
                type: type,
                role: _role,
                onChanged:
                    _busy ? null : (role) => setState(() => _role = role),
              ),
              if (widget.business.status != 'VERIFIED')
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                      'Staff can start working once the business is verified.'),
                ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy || _role == null ? null : _invite,
                child: const Text('Send in-app invitation'),
              ),
            ],
            if (number != null)
              ListTile(
                title: const Text('Invitation pending'),
                subtitle: const Text('They can respond in List My Business.'),
                trailing: TextButton(
                    onPressed: () => _shareInvitation(number),
                    child: const Text('WhatsApp')),
              ),
            operators.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, __) => const ListTile(
                  title:
                      Text('Could not load operators. Pull down to refresh.')),
              data: (rows) => rows.isEmpty
                  ? const ListTile(title: Text('No operators yet'))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final row in rows)
                          _operatorCard(context, row, roles),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class OperatorAssignmentActions extends ConsumerStatefulWidget {
  const OperatorAssignmentActions({super.key, required this.assignment});

  final Map<String, dynamic> assignment;

  @override
  ConsumerState<OperatorAssignmentActions> createState() =>
      _OperatorAssignmentActionsState();
}

class _OperatorAssignmentActionsState
    extends ConsumerState<OperatorAssignmentActions> {
  bool _busy = false;

  Future<void> _respond(String id, bool accept) async {
    if (_busy) return;
    setState(() => _busy = true);
    await respondToInvitation(context, ref, id, accept);
    if (mounted) setState(() => _busy = false);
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

  Future<void> _open(Widget workspace) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => AccessGuard(
          scope:
              workspace is OperatorHiringScreen ? 'hire_service' : 'business',
          child: workspace,
        ),
      ),
    );
    if (mounted) ref.invalidate(myOperatorAccessProvider);
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.assignment;
    final id = row['businessId'] as String;
    final name = row['businessName'] as String;
    final role = row['role'] as String;
    final type = row['businessType'] as String?;
    final hallId = row['hallId'] as String?;
    final verified = row['verified'] == true;
    const pending = Text('Staff access starts once the business is verified.');
    const unsupported = Text('Ask the owner to update your staff role.');
    if (row['status'] == 'INVITED') {
      final supported = supportsOperatorInvitation(row);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!supported)
            unsupported
          else if (type != null)
            Text(_permissions(type, role)),
          if (!verified) pending,
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            if (supported)
              FilledButton(
                onPressed: _busy ? null : () => _respond(id, true),
                child: const Text('Accept'),
              ),
            TextButton(
              onPressed: _busy ? null : () => _respond(id, false),
              child: const Text('Decline'),
            ),
          ]),
        ],
      );
    }
    if (row['status'] != 'ACTIVE') return const SizedBox.shrink();
    if (!verified) return pending;

    Widget action(String label, VoidCallback onPressed) => FilledButton(
          onPressed: _busy ? null : onPressed,
          child: Text(label, textAlign: TextAlign.center),
        );

    if (role == 'HALL_OPERATOR' && hallId != null) {
      return action(
          'Hall calendar and enquiries',
          () => _open(
                HallOperatorWorkspace(
                  businessId: id,
                  businessName: name,
                  hallId: hallId,
                  hallName: row['hallName'] as String,
                ),
              ));
    }
    if (row['canRedeem'] == true) {
      return Wrap(spacing: 8, runSpacing: 8, children: [
        action('Shop dashboard', () => _open(ShopOwnerDashboard(
          business: Business(id: id, name: name, type: 'SHOP', ownerId: '', status: 'VERIFIED',
              address: row['location'] as String?, coverImageUrl: row['coverImageUrl'] as String?),
          operatorRole: role,
        ))),
        action('Redeem coupon', () => _redeem(id, name)),
      ]);
    }
    if (row['canManageHiring'] == true) {
      return action(
          'Hiring requests',
          () => _open(
                OperatorHiringScreen(businessId: id, businessName: name),
              ));
    }
    if (row['canManageRentals'] == true) {
      return action(
          'Rental items and requests',
          () => _open(
                OperatorRentalScreen(businessId: id, businessName: name),
              ));
    }
    final canManage = row['canManageSchedule'] == true;
    if (canManage || row['canViewSchedule'] == true) {
      return action(
          'Calendar and bookings',
          () => _open(
                OperatorScheduleScreen(
                  businessId: id,
                  businessName: name,
                  canManage: canManage,
                ),
              ));
    }
    return unsupported;
  }
}

class OperatorAccessScreen extends ConsumerWidget {
  const OperatorAccessScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      BusinessWorkspace(builder: (context) => _buildWorkspace(context, ref));

  Widget _buildWorkspace(BuildContext context, WidgetRef ref) {
    final provider = myOperatorAccessProvider;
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
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final row in rows)
                              Card(
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(row['businessName'] as String,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium),
                                      if (row['hallName']
                                          case final String hallName)
                                        Text(hallName),
                                      Text(
                                        '${_roles[row['role']] ?? 'Previous role'} · ${row['status'] == 'INVITED' ? 'Invitation pending' : 'Active'}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall,
                                      ),
                                      const SizedBox(height: 12),
                                      OperatorAssignmentActions(
                                          assignment: row),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
          ],
        ),
      ),
    );
  }
}
