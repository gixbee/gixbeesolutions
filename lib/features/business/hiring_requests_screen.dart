import 'dart:async';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/matching_repository.dart';
import '../../services/socket_service.dart';
import '../../shared/widgets/business_workspace.dart';
import '../../shared/widgets/gx_empty.dart';
import '../../shared/widgets/gx_profile_avatar.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/module_route.dart';
import '../../theme.dart';
import '../jobs/application_date_filter.dart';
import '../jobs/hiring_catalog.dart';
import '../jobs/hiring_flow.dart';
import '../jobs/hiring_progress_screen.dart';
import '../jobs/job_contact_consent.dart';
import '../jobs/job_profile_info.dart';
import '../jobs/pending_payments_screen.dart';
import '../jobs/qualification_marks.dart';
import '../messages/job_chat_screen.dart';
import 'hiring_location_pay.dart';

part 'hiring_request_list.dart';
part 'hiring_collection_summary.dart';
part 'hiring_candidate_card.dart';

final hiringRequestDetailProvider = FutureProvider.autoDispose
    .family<HiringRequestSummary, String>((ref, id) async {
  final data = await ref.watch(matchingRepositoryProvider).getRequestDetail(id);
  return HiringRequestSummary(data);
}, retry: (_, __) => null);

enum _CandidateFilter {
  all('All'),
  shortlisted('Shortlisted'),
  selected('Selected'),
  rejected('Rejected');

  const _CandidateFilter(this.label);
  final String label;
}

String _candidateStatus(Map<String, dynamic> row) => switch (row['decision']) {
      'SELECTED' || 'HIRED' => 'SELECTED',
      'SHORTLISTED' => 'SHORTLISTED',
      'REJECTED' => 'REJECTED',
      _ => 'NEW',
    };

List<Map<String, dynamic>> _interested(Map<String, dynamic> data) {
  final seen = <String>{};
  return (data['candidates'] as List? ?? const [])
      .whereType<Map<String, dynamic>>()
      .where((row) =>
          row['response'] == 'INTERESTED' &&
          row['pipelineStage'] != 'WITHDRAWN' &&
          row['interestId'] != null &&
          seen.add((row['candidateId'] ?? row['interestId']).toString()))
      .toList();
}

class HiringRequestDetailScreen extends ConsumerStatefulWidget {
  final String requestId;

  final DateTime Function() now;
  const HiringRequestDetailScreen(
      {super.key, required this.requestId, this.now = DateTime.now});

  @override
  ConsumerState<HiringRequestDetailScreen> createState() =>
      _HiringRequestDetailScreenState();
}

class _HiringRequestDetailScreenState
    extends ConsumerState<HiringRequestDetailScreen> {
  Future<void> _saveResume(String id, String filename) async {
    try {
      final bytes =
          await ref.read(matchingRepositoryProvider).downloadResume(id);
      if (!mounted) return;
      await FilePicker.platform.saveFile(
        fileName: filename.split(RegExp(r'[/\\]')).last,
        bytes: bytes,
      );
    } catch (_) {
      if (mounted) showGxSnack(context, 'The résumé could not be downloaded.');
    }
  }

  final _busy = <String>{};
  _CandidateFilter _filter = _CandidateFilter.all;
  final _search = TextEditingController();
  bool _searching = false;
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<Map<String, dynamic>> _messages;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _reload);
    _messages = ref.read(socketServiceProvider).messages.listen((message) {
      final chatId = message['jobChatId'];
      if (!mounted || chatId == null) return;
      final details =
          ref.read(hiringRequestDetailProvider(widget.requestId)).value;
      if (details != null &&
          _interested(details.data).any(
              (c) => c['jobChatId'] == chatId && c['chatStarted'] != true)) {
        _reload();
      }
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _lifecycle.dispose();
    _messages.cancel();
    _search.dispose();
    super.dispose();
  }

  void _reload() {
    if (mounted) ref.invalidate(hiringRequestDetailProvider(widget.requestId));
  }

  Future<void> _refresh() async {
    final provider = hiringRequestDetailProvider(widget.requestId);
    try {
      ref.invalidate(provider);
      await ref.read(provider.future);
    } catch (_) {
      // The provider renders the error with a retry action for the read only.
    }
  }

  // The minute ticks update only the countdown. The server settles the
  // reservation and supplies the receipt when the actual deadline passes.
  void _schedule(HiringRequestSummary? request, DateTime now) {
    _tick?.cancel();
    final left = request?.deadline?.difference(now);
    if (request?.collecting != true || left == null || left <= Duration.zero) {
      return;
    }
    final delay = Duration(
        microseconds:
            (left.inMicroseconds - 1) % Duration.microsecondsPerMinute + 1);
    _tick = Timer(delay, () {
      if (left <= delay) _reload();
      setState(() {});
    });
  }

  Future<void> _act(Map<String, dynamic> row, {String? decision}) async {
    final id = row['interestId'] as String;
    if (decision == null) {
      if (_busy.contains(id)) return;
      final confirmed = await confirmJobContactRequest(
        context,
        candidateName: row['name']?.toString(),
        stillAvailable: () {
          final request = ref
              .read(hiringRequestDetailProvider(widget.requestId))
              .asData
              ?.value;
          if (request == null) return false;
          final now = widget.now().toLocal().add(request.clockOffset);
          if (_candidateStatus(row) == 'SELECTED' &&
              (!request.collecting ||
                  request.deadline?.isAfter(now) == false)) {
            return false;
          }
          return _interested(request.data).any((current) =>
              current['interestId'] == id &&
              current['revision'] == row['revision'] &&
              current['contactRequested'] != true &&
              current['contactShared'] != true &&
              (current['canRequestContact'] ?? current['canChat']) == true);
        },
      );
      if (!mounted || !confirmed) return;
    }
    if (!_busy.add(id)) return;
    setState(() {});
    final repo = ref.read(matchingRepositoryProvider);
    try {
      if (decision != null) {
        await repo.setDecision(id, decision: decision);
      } else {
        await repo.updateApplication(id, 'request-contact', {
          if (row['revision'] != null) 'revision': row['revision'],
        });
        if (mounted) {
          showGxSnack(context, 'Contact request sent.',
              type: GxSnackType.success);
        }
      }
      if (mounted) await _refresh();
    } catch (e) {
      if (!mounted) return;
      final body = e is DioException ? e.response?.data : null;
      showGxSnack(
          context,
          (body is Map ? body['message']?.toString() : null) ??
              'Could not update this candidate. Please try again.',
          type: GxSnackType.error);
      _reload();
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(
        context, ModuleRoute.hireService(builder: (_) => screen));
    _reload();
  }

  Future<void> _chooseFilter(BuildContext context) async {
    final chosen = await showModalBottomSheet<_CandidateFilter>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
          child: SingleChildScrollView(
              child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Filter by status',
              style: Theme.of(context).textTheme.titleMedium),
          for (final option in _CandidateFilter.values)
            ListTile(
                title: Text(option.label),
                selected: option == _filter,
                trailing:
                    option == _filter ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.pop(context, option)),
        ],
      ))),
    );
    if (mounted && chosen != null) setState(() => _filter = chosen);
  }

  Widget _controls(
      BuildContext context, List<Map<String, dynamic>> rows, int count) {
    final green = businessAccent(context);
    int total(_CandidateFilter option) => option == _CandidateFilter.all
        ? rows.length
        : rows
            .where((row) => _candidateStatus(row) == option.name.toUpperCase())
            .length;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 5, runSpacing: 6, children: [
        for (final option in _CandidateFilter.values)
          ChoiceChip(
            label: Text('${option.label} (${total(option)})'),
            showCheckmark: false,
            selected: option == _filter,
            selectedColor: green,
            backgroundColor: context.gx.card,
            side: BorderSide(
                color: option == _filter ? green : context.gx.border),
            labelPadding: const EdgeInsets.symmetric(horizontal: 2),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            shape: const StadiumBorder(),
            labelStyle: TextStyle(
                color: option == _filter ? Colors.white : context.gx.ink,
                fontSize: 12,
                fontWeight: FontWeight.w700),
            onSelected: (_) => setState(() => _filter = option),
          )
      ]),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(
            child: Text('Candidates ($count)',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: context.gx.ink))),
        IconButton.outlined(
          color: green,
          tooltip: _searching ? 'Close search' : 'Search candidates',
          onPressed: () => setState(() {
            _searching = !_searching;
            _search.clear();
          }),
          icon: Icon(_searching ? Icons.close : Icons.search),
        ),
        IconButton.outlined(
            color: green,
            tooltip: 'Filter candidates',
            onPressed: () => _chooseFilter(context),
            icon: const Icon(Icons.filter_alt_outlined)),
      ]),
      if (_searching)
        TextField(
          controller: _search,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
              hintText: 'Search by candidate name',
              prefixIcon: Icon(Icons.search)),
        ),
      const SizedBox(height: 10),
    ]);
  }

  @override
  Widget build(BuildContext context) =>
      BusinessWorkspace(builder: _buildWorkspace);

  Widget _buildWorkspace(BuildContext context) {
    final provider = hiringRequestDetailProvider(widget.requestId);
    final state = ref.watch(provider);
    final request = state.hasError ? null : state.value;
    final now =
        widget.now().toLocal().add(request?.clockOffset ?? Duration.zero);
    _schedule(request, now);
    return Scaffold(
      backgroundColor: context.gx.card,
      appBar: AppBar(
        leading: const BackButton(),
        centerTitle: true,
        title: Text('${request?.data['jobType'] ?? 'Hiring Request'}',
            maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
              tooltip: 'Refresh request',
              onPressed: state.isLoading ? null : _reload,
              icon: const Icon(Icons.refresh_rounded)),
        ],
      ),
      body: SafeArea(
          child: Center(
              child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: request != null
            ? RefreshIndicator(
                onRefresh: _refresh,
                child: _content(context, request, now),
              )
            : state.hasError
                ? Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('Could not load this hiring request.'),
                    TextButton(
                        onPressed: _reload, child: const Text('Try again')),
                  ])
                : const CircularProgressIndicator(),
      ))),
    );
  }

  Widget _content(
      BuildContext context, HiringRequestSummary request, DateTime now) {
    final rows = _interested(request.data);
    final query = _search.text.trim().toLowerCase();
    final visible = rows
        .where((row) =>
            (_filter == _CandidateFilter.all ||
                _candidateStatus(row) == _filter.name.toUpperCase()) &&
            (row['name'] ?? '').toString().toLowerCase().contains(query))
        .toList();
    final empty = rows.isEmpty && request.collecting;
    final completed =
        !request.collecting || request.deadline?.isAfter(now) == false;

    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 28),
      itemCount: visible.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _HiringCollectionSummary(request: request, now: now),
                const SizedBox(height: 14),
                if (empty)
                  const _NoResponses()
                else ...[
                  _controls(context, rows, visible.length),
                  if (visible.isEmpty)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                            rows.isEmpty
                                ? 'No candidates responded to this request.'
                                : 'No candidates match your filters.',
                            textAlign: TextAlign.center)),
                ],
              ]);
        }
        final row = visible[index - 1];
        final id = row['interestId'] as String;
        return Padding(
          key: ValueKey('candidate-$id'),
          padding: const EdgeInsets.only(bottom: 12),
          child: _HiringCandidateCard(
            candidate: row,
            status: _candidateStatus(row),
            completed: completed,
            busy: _busy.contains(id),
            onDecision: (decision) => _act(row, decision: decision),
            onRequestContact: () => _act(row),
            onChat: () =>
                _open(JobChatScreen(jobChatId: row['jobChatId'] as String)),
            onViewProfile: () => _showHiringCandidateProfile(context, row,
                onSaveResume: _saveResume,
                onProgress: () => _open(HiringProgressScreen(interestId: id))),
          ),
        );
      },
    );
  }
}
