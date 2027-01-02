import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/business_repository.dart';
import '../../repositories/hall_repository.dart';
import '../../shared/models/business.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_text_field.dart';
import '../business/service_subscription_screen.dart';
import 'hall_access.dart';
import 'hall_owner_ui.dart';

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
  ConsumerState<_HallOperators> createState() => _HallOperatorsScreenState();
}

class _HallOperatorsScreenState extends ConsumerState<_HallOperators> {
  List<Map<String, dynamic>> _ops = [];
  final _search = TextEditingController();
  List<UserLookupResult> _hits = [];
  bool _loading = true;
  bool _saving = false;
  bool _searching = false;
  Object? _error;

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
        _error = null;
        _ops = ops;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _searchUsers(String q) async {
    setState(() {
      _searching = q.trim().length >= 3;
      _hits = [];
    });
    if (!_searching) return;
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
    } finally {
      if (mounted && _search.text == q) setState(() => _searching = false);
    }
  }

  Future<void> _setAccess(String userId, {required bool grant}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      if (grant &&
          !await allowServiceFeature(
              context, ref, widget.business, ServiceFeature.operators,
              userId: userId)) return;
      if (!mounted) return;
      final repo = ref.read(hallRepositoryProvider);
      final update = grant ? repo.addOperator : repo.removeOperator;
      await update(widget.business.id, widget.hallId, userId);
      if (!mounted) return;
      ref.invalidate(serviceSubscriptionProvider(widget.business.id));
      ref.invalidate(businessOperatorsProvider(widget.business.id));
      _search.clear();
      setState(() {
        _hits = [];
        _searching = false;
      });
      await _load();
    } catch (e) {
      if (!mounted) return;
      if (await handleServiceRestriction(context, ref, widget.business, e) ||
          !mounted) return;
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
      appBar: AppBar(title: const Text('Operators')),
      body: SafeArea(
          top: false,
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? GxNetworkError(
                      title: 'Could not load operators',
                      error: _error!,
                      onRetry: _load)
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        OwnerPanel([
                          OwnerHeading('Current operators',
                              trailing: Text('${_ops.length}')),
                          const Text(
                              'Operators can manage this hall’s calendar and view assigned requests. Only owners can approve requests, change packages or manage staff access.'),
                          if (_ops.isEmpty)
                            const Text('No operators assigned to this hall.'),
                          for (final op in _ops) ...[
                            const Divider(height: 1),
                            _person(
                              op['name'] ?? op['userId'],
                              op['planAllowed'] == false ||
                                      (sub != null &&
                                          !sub.operatorIds
                                              .contains(op['userId']))
                                  ? 'Paused by plan'
                                  : op['phoneNumber'] ?? '',
                              IconButton(
                                tooltip: 'Remove hall operator',
                                icon: Icon(Icons.remove_circle_outline,
                                    color: Theme.of(context).colorScheme.error),
                                onPressed: _saving
                                    ? null
                                    : () =>
                                        _setAccess(op['userId'], grant: false),
                              ),
                            ),
                          ],
                        ]),
                        const SizedBox(height: 14),
                        OwnerPanel([
                          const OwnerHeading('Add operator'),
                          if (sub == null)
                            access.hasError
                                ? TextButton(
                                    onPressed: () => ref.invalidate(
                                        serviceSubscriptionProvider(
                                            widget.business.id)),
                                    child: const Text(
                                        'Could not load operator limits. Retry'))
                                : const LinearProgressIndicator()
                          else if (sub.current.operators == 0)
                            ServicePlanNotice(
                                business: widget.business,
                                subscription: sub,
                                feature: ServiceFeature.operators)
                          else ...[
                            Text(
                                '${sub.current.name} · ${sub.activeOperators} active · ${sub.pendingOperators} invited · ${sub.current.operators} allowed'),
                            if (sub.fullOperators)
                              const Text(
                                  'You can assign existing operators to another hall without using another place.'),
                            GxTextField(
                              controller: _search,
                              prefixIcon: Icons.search,
                              label: 'Search users to add',
                              hint: 'Enter at least 3 characters',
                              enabled: !_saving,
                              onChanged: _searchUsers,
                            ),
                            if (_searching || _saving)
                              const LinearProgressIndicator()
                            else if (_hits.isEmpty &&
                                _search.text.trim().length >= 3)
                              const Text('No matching users available to add.'),
                            for (final user in _hits)
                              _person(
                                  user.name,
                                  user.phoneNumber ?? user.id,
                                  TextButton(
                                    onPressed: _saving
                                        ? null
                                        : () =>
                                            _setAccess(user.id, grant: true),
                                    child: const Text('Add'),
                                  )),
                          ],
                        ]),
                      ],
                    )),
    );
  }

  Widget _person(String name, String detail, Widget action) => Row(
        spacing: 8,
        children: [
          const HallGlyph(Icons.person_outline),
          Expanded(
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (detail.isNotEmpty) Text(detail),
            ],
          )),
          action,
        ],
      );
}
