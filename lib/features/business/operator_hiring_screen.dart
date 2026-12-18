import '../../shared/widgets/module_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/operator_hiring_repository.dart';
import '../../shared/utils/api_error_message.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/gx_snackbar.dart';

typedef _Query = ({String businessId, HiringOpening? opening, int offset});

final _pages = FutureProvider.autoDispose.family<OperatorHiringPage, _Query>(
    (ref, q) => ref
        .watch(operatorHiringRepositoryProvider)
        .page(q.businessId, q.opening, q.offset));

class OperatorHiringScreen extends StatelessWidget {
  const OperatorHiringScreen({
    super.key,
    required this.businessId,
    required this.businessName,
  });

  final String businessId;
  final String businessName;

  @override
  Widget build(BuildContext context) =>
      _HiringList(businessId: businessId, title: businessName);
}

class _HiringList extends ConsumerStatefulWidget {
  const _HiringList(
      {required this.businessId, required this.title, this.opening});

  final String businessId;
  final String title;
  final HiringOpening? opening;

  @override
  ConsumerState<_HiringList> createState() => _HiringListState();
}

class _HiringListState extends ConsumerState<_HiringList> {
  int _offset = 0;
  bool _busy = false;

  _Query get _query => (
        businessId: widget.businessId,
        opening: widget.opening,
        offset: _offset,
      );

  void _refresh() => ref.invalidate(_pages(_query));

  Future<void> _shortlist(Map<String, dynamic> candidate, bool add) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(operatorHiringRepositoryProvider).setShortlisted(
            widget.businessId,
            candidate['id'] as String,
            shortlisted: add,
            revision: candidate['revision'] as int,
          );
    } catch (error) {
      if (mounted) {
        showGxSnack(
            context,
            apiErrorMessage(error,
                fallback: 'Could not update the shortlist. Please try again.'),
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final openings = widget.opening == null;
    final page = ref.watch(_pages(_query));
    return BusinessWorkspace(
        builder: (context) => Scaffold(
              appBar: AppBar(
                title: Text(openings ? 'Hiring' : 'Applicants'),
                actions: [
                  IconButton(
                      tooltip: 'Refresh',
                      onPressed: _busy ? null : _refresh,
                      icon: const Icon(Icons.refresh)),
                ],
              ),
              body: page.when(
                skipLoadingOnRefresh: false,
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (error, _) =>
                    GxNetworkError(error: error, onRetry: _refresh),
                data: (data) => ListView(
                  key: ValueKey(_offset),
                  padding: const EdgeInsets.all(16),
                  children: [
                    BusinessSectionHeading(
                      icon:
                          openings ? Icons.work_outline : Icons.people_outline,
                      title: widget.title,
                      subtitle: openings
                          ? 'Review Smart Hiring requests and job board posts.'
                          : widget.opening!.kind == 'board'
                              ? 'Only the owner can update job board applications.'
                              : 'Shortlist interested candidates for the owner to review.',
                    ),
                    const SizedBox(height: 12),
                    if (data.items.isEmpty)
                      ListTile(
                          title: Text(openings
                              ? 'No openings yet'
                              : 'No applicants to show')),
                    for (final row in data.items)
                      if (openings) _opening(row) else _candidate(row),
                    if (_offset > 0 || data.hasMore)
                      Wrap(
                          spacing: 12,
                          alignment: WrapAlignment.center,
                          children: [
                            if (_offset > 0)
                              OutlinedButton(
                                onPressed: _busy
                                    ? null
                                    : () => setState(() => _offset -= 25),
                                child: const Text('Previous'),
                              ),
                            if (data.hasMore)
                              FilledButton(
                                onPressed: _busy
                                    ? null
                                    : () => setState(
                                        () => _offset += data.items.length),
                                child: const Text('Next'),
                              ),
                          ]),
                  ],
                ),
              ),
            ));
  }

  String _date(Object? raw) {
    final date = DateTime.tryParse('$raw');
    return date == null
        ? ''
        : MaterialLocalizations.of(context).formatMediumDate(date.toLocal());
  }

  String _label(Object? raw) {
    final text = (raw ?? '').toString().toLowerCase().replaceAll('_', ' ');
    return text.isEmpty ? '' : text[0].toUpperCase() + text.substring(1);
  }

  Widget _opening(Map<String, dynamic> row) {
    final board = row['kind'] == 'board';
    final count = row['count'];
    return Card(
      child: ListTile(
        title: Text(row['title'] as String),
        subtitle: Text([
          board ? 'Job board' : 'Smart Hiring',
          _label(row['status']),
          _date(row['createdAt']),
          if (row['location'] != null) row['location'] as String,
          '$count ${count == 1 ? "applicant" : "applicants"}',
        ].where((s) => s.isNotEmpty).join(' · ')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.push<void>(
              context,
              ModuleRoute.hireService(
                builder: (_) => _HiringList(
                  businessId: widget.businessId,
                  title: row['title'] as String,
                  opening: (
                    kind: row['kind'] as String,
                    id: row['id'] as String
                  ),
                ),
              ));
          if (mounted) _refresh();
        },
      ),
    );
  }

  Widget _candidate(Map<String, dynamic> row) {
    final reference = (row['id'] as String).split('-').first.toUpperCase();
    final skills = row['matchedSkills'] as List?;
    final years = row['experienceYears'];
    final add = row['shortlistAction'] as bool?;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Applicant #$reference',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text([
            _label(row['status']),
            if (years != null)
              '$years ${years == 1 ? "year" : "years"} of experience',
            if (row['appliedAt'] != null) _date(row['appliedAt']),
          ].join(' · ')),
          if (skills != null && skills.isNotEmpty)
            Text('Matching skills: ${skills.join(", ")}'),
          if (add != null && widget.opening?.kind == 'request') ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _busy ? null : () => _shortlist(row, add),
              child: Text(add ? 'Shortlist' : 'Undo shortlist'),
            ),
          ],
        ]),
      ),
    );
  }
}
