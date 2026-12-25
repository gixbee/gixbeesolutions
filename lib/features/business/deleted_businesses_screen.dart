import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/business_repository.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';

final deletedBusinessesProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>(
        (ref) => ref.watch(businessRepositoryProvider).deletedBusinesses());

class DeletedBusinessesScreen extends ConsumerStatefulWidget {
  const DeletedBusinessesScreen({super.key});
  @override
  ConsumerState<DeletedBusinessesScreen> createState() =>
      _DeletedBusinessesScreenState();
}

class _DeletedBusinessesScreenState
    extends ConsumerState<DeletedBusinessesScreen> {
  bool _busy = false;

  Future<void> _restore(Map<String, dynamic> row) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(businessRepositoryProvider).restoreBusiness(row['id']);
      if (!mounted) return;
      ref.invalidate(deletedBusinessesProvider);
      invalidateBusinessAccess(ref);
      showGxSnack(context, '${row["name"]} restored');
    } catch (e) {
      if (mounted) {
        showGxSnack(
            context,
            apiErrorMessage(e,
                fallback: 'Could not restore the business. Please try again.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(Map<String, dynamic> row) {
    final deleted = DateTime.tryParse(row['deletedAt'] ?? '')?.toLocal();
    final days = row['remainingDays'];
    return Card(
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(row['name'],
                      style: Theme.of(context).textTheme.titleMedium),
                  if (deleted != null)
                    Text('Deleted ${DateFormat.yMMMd().format(deleted)}'),
                  Text('$days ${days == 1 ? "day" : "days"} left to restore'),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                      onPressed: _busy ? null : () => _restore(row),
                      icon: const Icon(Icons.restore),
                      label: const Text('Restore')),
                ])));
  }

  @override
  Widget build(BuildContext context) => BusinessWorkspace(
      builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Deleted business')),
          body: SafeArea(
              child: ref.watch(deletedBusinessesProvider).when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => GxNetworkError(
                      error: e,
                      onRetry: () => ref.invalidate(deletedBusinessesProvider)),
                  data: (rows) =>
                      ListView(padding: const EdgeInsets.all(16), children: [
                        if (_busy) const LinearProgressIndicator(),
                        if (rows.isEmpty)
                          Text('No deleted businesses',
                              style: Theme.of(context).textTheme.titleLarge),
                        const Text(
                            'You can restore a deleted Makeup & Beauty listing for 30 days.'),
                        const SizedBox(height: 12),
                        for (final row in rows) _row(row),
                      ])))));
}
