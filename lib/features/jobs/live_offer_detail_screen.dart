import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/hiring_repository.dart';
import '../../repositories/matching_repository.dart';
import '../../services/hiring_offer_refresh.dart';
import '../../shared/models/job_post.dart';
import '../../shared/widgets/module_route.dart';
import 'find_job_module.dart';
import 'matched_job_actions.dart';
import 'matched_job_detail_screen.dart';

Future<bool?> openLiveOfferDetail(
  BuildContext context,
  String requestId, {
  DateTime Function() now = DateTime.now,
  ValueChanged<String?>? onOpenApplications,
}) {
  final open = onOpenApplications ?? FindJobModule.applicationOpener(context);
  return Navigator.push<bool>(
    context,
    ModuleRoute.findJob(
      builder: (_) => LiveOfferDetailScreen(
        requestId: requestId,
        now: now,
        onOpenApplications: open,
      ),
    ),
  );
}

/// A push supplies a request ID, whereas the feed can open a board post
/// immediately. Both must recheck eligibility after an application event
/// because an action on another position can restrict the whole company.
class LiveOfferDetailScreen extends ConsumerStatefulWidget {
  const LiveOfferDetailScreen({
    super.key,
    required String this.requestId,
    required this.now,
    this.onOpenApplications,
  })  : boardJob = null,
        initiallySaved = null,
        onSavedChanged = null;

  const LiveOfferDetailScreen.board({
    super.key,
    required JobPost this.boardJob,
    this.now = DateTime.now,
    this.onOpenApplications,
    this.initiallySaved,
    this.onSavedChanged,
  }) : requestId = null;

  final String? requestId;
  final JobPost? boardJob;
  final ValueChanged<String?>? onOpenApplications;
  final bool? initiallySaved;
  final ValueChanged<bool>? onSavedChanged;
  final DateTime Function() now;

  @override
  ConsumerState<LiveOfferDetailScreen> createState() =>
      _LiveOfferDetailScreenState();
}

class _LiveOfferDetailScreenState extends ConsumerState<LiveOfferDetailScreen>
    with WidgetsBindingObserver {
  late Future<AsyncValue<JobPost>> _offer;
  bool _closed = false;
  late bool? _saved = widget.initiallySaved;
  bool _visible = false;
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final board = widget.boardJob;
    _offer = board == null ? _fetch() : Future.value(AsyncData(board));
  }

  Future<AsyncValue<JobPost>> _fetch() {
    final request = widget.requestId;
    // A denial may arrive before the next frame attaches the builder.
    return AsyncValue.guard(() => request == null
        ? ref.read(hiringRepositoryProvider).getJob(widget.boardJob!.id)
        : ref.read(matchingRepositoryProvider).getLiveOffer(request));
  }

  void _reload() {
    // A socket event can arrive before the response sheet has handled the
    // same successful POST. Keep its owner mounted until the sheet returns.
    if (!_visible) {
      _pending = true;
      return;
    }
    _pending = false;
    final updated = _fetch();
    setState(() {
      _offer = updated;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_closed) _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _visible = ModalRoute.isCurrentOf(context) ?? true;
    if (_visible && _pending && !_closed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pending && !_closed) _reload();
      });
    }
    ref.listen(hiringOfferRefreshProvider, (_, hint) {
      if (_closed ||
          hint == null ||
          (hint.requestId != null && hint.requestId != widget.requestId)) {
        return;
      }
      if (hint.closed) {
        setState(() => _closed = true);
      } else {
        _reload();
      }
    });
    return FutureBuilder<AsyncValue<JobPost>>(
      future: _offer,
      builder: (context, snapshot) {
        final error = snapshot.data?.error;
        final job = snapshot.data?.value;
        final Widget body;
        if (_closed) {
          body = const Text('This job is no longer available.');
        } else if (snapshot.connectionState != ConnectionState.done) {
          body = const CircularProgressIndicator();
        } else if (error != null && !isUnavailableOffer(error)) {
          body = TextButton(
              onPressed: _reload,
              child: const Text('Could not load job. Retry'));
        } else if (error != null ||
            job == null ||
            (widget.boardJob != null && job.id != widget.boardJob!.id) ||
            job.requestId != widget.requestId ||
            (widget.requestId != null && job.matchedProfileId == null) ||
            job.remainingAt(widget.now()) <= Duration.zero) {
          body = const Text('This job is no longer available.');
        } else {
          return MatchedJobDetailScreen(
            job: job,
            initiallySaved: _saved,
            onSavedChanged: (saved) {
              _saved = saved;
              widget.onSavedChanged?.call(saved);
            },
            now: widget.now,
            onOpenApplications: widget.onOpenApplications,
          );
        }
        return Scaffold(
            appBar: AppBar(title: const Text('Job Details'), centerTitle: true),
            body: Center(child: body));
      },
    );
  }
}
