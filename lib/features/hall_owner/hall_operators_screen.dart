import '../../shared/widgets/business_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/business_repository.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import 'hall_access.dart';
import '../business/service_subscription_screen.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_text_field.dart';

class HallOperatorsScreen extends HallAccessScreen {
  const HallOperatorsScreen({
    super.key,
    required super.business,
    required this.hallId,
  });
  final String hallId;

  @override
  Widget buildVerified(Business current) =>
      _HallOperators(business: current, hallId: hallId);
}

class _HallOperators extends ConsumerStatefulWidget {
  const _HallOperators({
    required this.business,
    required this.hallId,
  });
  final Business business;
  final String hallId;

  @override
  ConsumerState<_HallOperators> createState() =>
      _HallOperatorsScreenState();
}

class _HallOperatorsScreenState extends ConsumerState<_HallOperators> {
  List<Map<String, dynamic>> _ops = [];
  final _search = TextEditingController();
  List<UserLookupResult> _hits = [];
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final ops = await ref
          .read(hallRepositoryProvider)
          .listOperators(widget.business.id, widget.hallId);
      if (!mounted) return;
      setState(() {
        _ops = ops;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
    }
  }

  Future<void> _searchUsers(String q) async {
    if (_hits.isNotEmpty) setState(() => _hits = []);
    if (q.trim().length < 3) return;
    try {
      final hits =
          await ref.read(businessRepositoryProvider).searchUsers(q, limit: 15);
      if (!mounted || _search.text != q) return;
      final assigned = {
        widget.business.ownerId,
        for (final o in _ops) o['userId']
      };
      setState(
          () => _hits = hits.where((u) => !assigned.contains(u.id)).toList());
    } catch (e) {
      if (!mounted || _search.text != q) return;
      showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
    }
  }

  Future<void> _setAccess(String userId, {required bool grant}) async {
    setState(() => _saving = true);
    try {
      if (grant && !await allowServiceFeature(context, ref, widget.business,
          ServiceFeature.operators, userId: userId)) return;
      if (!mounted) return;
      final repo = ref.read(hallRepositoryProvider);
      final update = grant ? repo.addOperator : repo.removeOperator;
      await update(widget.business.id, widget.hallId, userId);
      if (!mounted) return;
      ref.invalidate(serviceSubscriptionProvider(widget.business.id));
      ref.invalidate(businessOperatorsProvider(widget.business.id));
      _search.clear();
      setState(() => _hits = []);
      await _load();
    } catch (e) {
      if (!mounted) return;
      if (await handleServiceRestriction(context, ref, widget.business, e) || !mounted) return;
      showGxSnack(context, apiErrorMessage(e), type: GxSnackType.error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final access = ref.watch(serviceSubscriptionProvider(widget.business.id));
    final sub = access.value;
    return Scaffold(
      appBar: AppBar(title: const Text('Hall operators')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Operators can manage this hall’s calendar and view assigned requests. Only owners can approve enquiries or edit packages.',
                ),
                const SizedBox(height: 12),
                ..._ops.map((o) {
                  return ListTile(
                    title:
                        Text((o['name'] as String?) ?? o['userId'] as String),
                    subtitle: Text(sub != null && !sub.operatorIds.contains(o['userId'])
                        ? 'Paused by plan' : (o['phoneNumber'] as String?) ?? ''),
                    trailing: IconButton(
                      icon: const Icon(Icons.remove_circle_outline),
                      tooltip: 'Remove hall operator',
                      onPressed: _saving
                          ? null
                          : () =>
                              _setAccess(o['userId'] as String, grant: false),
                    ),
                  );
                }),
                const Divider(),
                if (sub == null)
                  access.hasError
                      ? TextButton(
                          onPressed: () => ref.invalidate(serviceSubscriptionProvider(widget.business.id)),
                          child: const Text('Could not load operator limits. Retry'))
                      : const LinearProgressIndicator()
                else if (sub.current.operators == 0)
                  ServicePlanNotice(business: widget.business, subscription: sub, feature: ServiceFeature.operators)
                else ...[
                Text('${sub.current.name} · ${sub.activeOperators} active · ${sub.pendingOperators} invited · ${sub.current.operators} allowed'),
                if (sub.fullOperators)
                  const Text('You can assign existing operators to another hall without using another place.'),
                const SizedBox(height: 12),
                GxTextField(
                  controller: _search,
                  label: 'Search users to add',
                  hint: 'Enter at least 3 characters',
                  onChanged: _searchUsers,
                ),
                ..._hits.map((u) {
                  return ListTile(
                    title: Text(u.name),
                    subtitle: Text(u.phoneNumber ?? u.id),
                    trailing: TextButton(
                      onPressed:
                          _saving ? null : () => _setAccess(u.id, grant: true),
                      child: const Text('Add'),
                    ),
                  );
                }),
                ],
              ],
            ),
    );
  }
}
