import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

/// The push supplies only a request ID. Display the same authorized job card
/// as the feed and recheck it after a disconnect or a change by the employer.
class LiveOfferDetailScreen extends ConsumerStatefulWidget {
  const LiveOfferDetailScreen(
      {super.key,
      required this.requestId,
      required this.now,
      this.onOpenApplications});

  final ValueChanged<String?>? onOpenApplications;

  final String requestId;
  final DateTime Function() now;

  @override
  ConsumerState<LiveOfferDetailScreen> createState() =>
      _LiveOfferDetailScreenState();
}

class _LiveOfferDetailScreenState extends ConsumerState<LiveOfferDetailScreen>
    with WidgetsBindingObserver {
  late Future<JobPost> _offer;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _offer = _fetch();
  }

  Future<JobPost> _fetch() =>
      ref.read(matchingRepositoryProvider).getLiveOffer(widget.requestId);

  void _reload() => setState(() => _offer = _fetch());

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
    return FutureBuilder<JobPost>(
      future: _offer,
      builder: (context, snapshot) {
        final error = snapshot.error;
        final job = snapshot.data;
        final Widget body;
        if (_closed) {
          body = const Text('This job is no longer available.');
        } else if (snapshot.connectionState != ConnectionState.done) {
          body = const CircularProgressIndicator();
        } else if (error != null &&
            !(error is DioException && error.response?.statusCode == 404)) {
          body = TextButton(
              onPressed: _reload,
              child: const Text('Could not load job. Retry'));
        } else if (job == null ||
            job.requestId != widget.requestId ||
            job.matchedProfileId == null ||
            job.remainingAt(widget.now()) <= Duration.zero) {
          body = const Text('This job is no longer available.');
        } else {
          return MatchedJobDetailScreen(
            job: job,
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
