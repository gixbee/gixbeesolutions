import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/models/job_post.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import 'job_requirements.dart';
import 'matched_job_actions.dart';

class MatchedJobDetailScreen extends StatefulWidget {
  final JobPost job;
  final DateTime Function() now;
  final ValueChanged<String?>? onOpenApplications;
  final bool? initiallySaved;
  final ValueChanged<bool>? onSavedChanged;

  const MatchedJobDetailScreen({
    super.key,
    required this.job,
    this.now = DateTime.now,
    this.onOpenApplications,
    this.initiallySaved,
    this.onSavedChanged,
  });

  @override
  State<MatchedJobDetailScreen> createState() => _MatchedJobDetailScreenState();
}

class _MatchedJobDetailScreenState extends State<MatchedJobDetailScreen> {
  Timer? _expiry;
  late bool _saved = widget.initiallySaved ?? widget.job.isSaved;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final left = widget.job.remainingAt(widget.now());
    if (left > Duration.zero) _expiry = Timer(left, () => setState(() {}));
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  Future<void> _save() async {
    final save = !_saved;
    final onSavedChanged = widget.onSavedChanged;
    setState(() => _saving = true);
    try {
      await saveMatchedJob(context, widget.job, save);
      onSavedChanged?.call(save);
      if (mounted) setState(() => _saved = save);
    } catch (_) {
      if (mounted) {
        showGxSnack(context, 'Could not update saved jobs. Please try again.',
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _share() async {
    // An offer URL is private to the recipient. Share only the published summary.
    try {
      await Clipboard.setData(ClipboardData(text: widget.job.shareSummary));
      if (mounted) {
        showGxSnack(context, 'Job details copied. Paste them to share.',
            type: GxSnackType.success);
      }
    } on PlatformException {
      if (mounted) {
        showGxSnack(context, 'Could not copy job details. Please try again.',
            type: GxSnackType.error);
      }
    }
  }

  Future<void> _interested() async {
    final shared = await showJobResponseSheet(
      context,
      job: widget.job,
      interested: true,
      now: widget.now,
      onOpenApplications: widget.onOpenApplications,
    );
    if (mounted && shared) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final expired = job.remainingAt(widget.now()) <= Duration.zero;
    final matched = job.matchedProfileId?.isNotEmpty == true;
    const width = BoxConstraints(maxWidth: 684);
    return Scaffold(
      backgroundColor: context.gx.card,
      appBar: AppBar(
        title: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('Job Details',
                style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
        centerTitle: true,
        titleSpacing: 0,
        scrolledUnderElevation: 0,
        backgroundColor: context.gx.card,
        actions: expired
            ? null
            : [
                IconButton(
                  tooltip: _saved ? 'Remove from saved jobs' : 'Save job',
                  isSelected: _saved,
                  icon: _saving
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.bookmark_border_rounded),
                  selectedIcon:
                      _saving ? null : const Icon(Icons.bookmark_rounded),
                  color: _saved ? context.gxSuccessInk : context.gx.ink,
                  onPressed: _saving ? null : _save,
                ),
                IconButton(
                    tooltip: 'Share job',
                    onPressed: _share,
                    icon: const Icon(Icons.share_outlined)),
              ],
      ),
      body: expired
          ? const Center(child: Text('This job is no longer available.'))
          : SafeArea(
              top: false,
              bottom: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                child: Center(
                    child: ConstrainedBox(
                        constraints: width, child: JobRequirements(job: job))),
              ),
            ),
      bottomNavigationBar: expired
          ? null
          : SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: width,
                  child: SizedBox(
                    width: double.infinity,
                    child: !matched
                        ? const Text(
                            'You need an active matching profile to apply.')
                        : FilledButton(
                            style: jobButtonStyle(context),
                            onPressed: _interested,
                            child: const Text('Interested',
                                style: TextStyle(fontSize: 18)),
                          ),
                  ),
                ),
              ),
            ),
    );
  }
}
