import '../../shared/widgets/module_route.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/hiring_repository.dart';
import '../../services/hiring_offer_refresh.dart';
import '../../shared/models/job_post.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../business/hiring_location_pay.dart' show hiringSalaryUnitLabel;
import 'find_job_module.dart';
import 'job_module_header.dart';
import 'live_offer_detail_screen.dart';
import 'matched_job_actions.dart';
import 'matched_job_detail_screen.dart';

class JobAlertsScreen extends ConsumerStatefulWidget {
  final VoidCallback? onCreateProfile;
  final VoidCallback? onEditProfile;
  final int reloadToken;
  final String? focusRequestId;
  final DateTime Function() now;

  const JobAlertsScreen({
    super.key,
    this.onCreateProfile,
    this.onEditProfile,
    this.reloadToken = 0,
    this.focusRequestId,
    this.now = DateTime.now,
  });

  @override
  ConsumerState<JobAlertsScreen> createState() => _JobAlertsScreenState();
}

class _JobAlertsScreenState extends ConsumerState<JobAlertsScreen>
    with WidgetsBindingObserver {
  MatchedJobsPage? _page;
  String? _profileId;
  final _jobs = <String, JobPost>{};
  final _responded = <String>{};
  final _saving = <String>{};
  final _savedChanges = <String, bool>{};
  bool _savedOnly = false;
  int _generation = 0;
  bool _loading = false;
  bool _loadingMore = false;
  bool _failed = false;
  Timer? _timer;
  DateTime? _nextExpiry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    final request = widget.focusRequestId;
    if (request != null && request.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openOffer(request);
      });
    }
  }

  @override
  void didUpdateWidget(JobAlertsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadToken != widget.reloadToken) {
      _profileId = null;
      _load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  bool get _hasMore =>
      _jobs.length < (_page?.total ?? 0) && (_page?.items.isNotEmpty ?? false);

  // A single job can count towards several profiles, while its card only
  // carries the chosen profile. Only the API knows the other affected counts.
  bool get _needsRecount {
    final page = _page;
    return page != null &&
        (_hasMore ||
            page.profiles.fold<int>(0, (sum, profile) => sum + profile.count) >
                page.allTotal);
  }

  Future<void> _load({bool more = false}) async {
    if (more && (_loading || _loadingMore || !_hasMore)) return;
    final generation = ++_generation;
    setState(() {
      _loading = !more;
      _loadingMore = more;
      _failed = false;
    });
    try {
      final page = await ref.read(hiringRepositoryProvider).getMatchedJobsPage(
            profileId: _profileId,
            savedOnly: _savedOnly,
            page: more ? _page!.page + 1 : 1,
          );
      if (!mounted || generation != _generation) return;
      if (_profileId != null &&
          !page.profiles.any((profile) => profile.id == _profileId)) {
        _profileId = null;
        return _load();
      }
      setState(() {
        _page = page;
        if (!more) _jobs.clear();
        for (final job in page.items) {
          _jobs[job.id] = job;
          if (_savedChanges[job.id] == job.isSaved) {
            _savedChanges.remove(job.id);
          }
        }
        _loading = _loadingMore = false;
      });
      _scheduleTick();
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _failed = !more;
        _loading = _loadingMore = false;
      });
      if (more) {
        showGxSnack(context, 'Could not load more jobs. Please try again.',
            type: GxSnackType.error);
      }
    }
  }

  // Only wake for the countdown display or the next actual deadline.
  // No background polling or timer per card.
  void _scheduleTick() {
    _timer?.cancel();
    final now = widget.now();
    Duration? delay;
    for (final job in _jobs.values) {
      final left = job.remainingAt(now);
      if (left > Duration.zero && (delay == null || left < delay)) delay = left;
    }
    const minute = Duration(minutes: 1);
    _nextExpiry = delay == null ? null : now.add(delay);
    if (delay != null) _timer = Timer(delay < minute ? delay : minute, _tick);
  }

  void _tick() {
    if (_needsRecount &&
        !_loading &&
        _nextExpiry?.isAfter(widget.now()) == false) {
      _nextExpiry = null;
      _load();
      return;
    }
    setState(() {});
    _scheduleTick();
  }

  Future<void> _respond(JobPost job, {required bool interested}) async {
    final saved = await showJobResponseSheet(context,
        job: job, interested: interested, now: widget.now);
    if (mounted && saved) _complete(job);
  }

  // A notification can refer to an invitation beyond the first page. Resolve
  // it by request ID against the signed-in candidate's current eligibility.
  Future<void> _openOffer(String requestId) async {
    await openLiveOfferDetail(context, requestId, now: widget.now);
    if (!mounted) return;
    // The detail can also change the bookmark. Trust the refreshed offer.
    _savedChanges.removeWhere((id, _) => _jobs[id]?.requestId == requestId);
    _load();
  }

  Future<void> _details(JobPost job) async {
    if (_saving.contains(job.id)) return;
    final request = job.requestId;
    if (request != null) return _openOffer(request);
    final openApplications = FindJobModule.applicationOpener(context);
    final shared = await Navigator.push<bool>(
      context,
      ModuleRoute.findJob(
          builder: (_) => MatchedJobDetailScreen(
              job: job,
              initiallySaved: _isSaved(job),
              onSavedChanged: (saved) {
                if (!mounted) return;
                setState(() => _savedChanges[job.id] = saved);
                if (_savedOnly) _load();
              },
              now: widget.now,
              onOpenApplications: openApplications)),
    );
    if (mounted && shared == true) _complete(job);
  }

  void _complete(JobPost job) {
    setState(() => _responded.add(job.id));
    if (_needsRecount) _load();
  }

  void _selectProfile(String? id) {
    if (_profileId == id) return;
    _profileId = id;
    _load();
  }

  void _toggleSavedFilter() {
    _savedOnly = !_savedOnly;
    _load();
  }

  bool _isSaved(JobPost job) => _savedChanges[job.id] ?? job.isSaved;

  Future<void> _toggleSaved(JobPost job) async {
    if (_saving.contains(job.id)) return;
    final generation = _generation;
    final save = !_isSaved(job);
    setState(() => _saving.add(job.id));
    try {
      await saveMatchedJob(context, job, save);
      if (!mounted) return;
      _savedChanges[job.id] = save;
      if (_savedOnly && (_needsRecount || _generation != generation)) _load();
    } catch (_) {
      if (mounted) {
        showGxSnack(context, 'Could not update saved jobs. Please try again.',
            type: GxSnackType.error);
      }
    } finally {
      if (mounted) setState(() => _saving.remove(job.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(hiringOfferRefreshProvider, (_, hint) {
      if (hint != null) _load();
    });
    final profiles = _page?.profiles ?? const <JobProfileFilter>[];
    final selected =
        profiles.where((profile) => profile.id == _profileId).firstOrNull;
    final activeIds = profiles
        .where((profile) => profile.active)
        .map((profile) => profile.id)
        .toSet();
    final now = widget.now();
    // The server computes totals across pages. Discount any listings that
    // expired locally or were answered before the next refresh completed.
    final visible = <JobPost>[];
    final hiddenByProfile = <String, int>{};
    for (final job in _jobs.values) {
      final id = job.matchedProfileId;
      if (id == null ||
          !activeIds.contains(id) ||
          (_profileId != null && _profileId != id)) {
        continue;
      }
      if (_responded.contains(job.id) ||
          (_savedOnly && !_isSaved(job)) ||
          job.remainingAt(now) <= Duration.zero) {
        hiddenByProfile[id] = (hiddenByProfile[id] ?? 0) + 1;
      } else {
        visible.add(job);
      }
    }
    final hidden =
        hiddenByProfile.values.fold<int>(0, (sum, count) => sum + count);
    int countFor(JobProfileFilter profile) => profile.active
        ? math.max(0, profile.count - (hiddenByProfile[profile.id] ?? 0))
        : 0;

    final allCount =
        activeIds.isEmpty ? 0 : math.max(0, (_page?.allTotal ?? 0) - hidden);
    final editProfile = widget.onEditProfile ?? widget.onCreateProfile;
    return Material(
      color: context.gx.card,
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: context.gxSuccessInk,
          onRefresh: _load,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: JobModuleHeader(
                  title: 'Jobs',
                  subtitle: 'Find jobs matching your profiles',
                  onGoToProfiles: editProfile,
                  onBell: () async {
                    final refresh = await openJobInvites(context,
                        onGoToProfiles: editProfile);
                    if (mounted && refresh) _load();
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(11, 2, 0, 2),
                        child: Row(
                          children: [
                            _profileChip('All Profiles', allCount),
                            for (final profile in profiles)
                              _profileChip(profile.name, countFor(profile),
                                  profile: profile),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Saved jobs',
                      isSelected: _savedOnly,
                      icon: const Icon(Icons.bookmark_border_rounded),
                      selectedIcon: const Icon(Icons.bookmark_rounded),
                      color: _savedOnly
                          ? context.gxSuccessInk
                          : context.gxMutedInk,
                      onPressed: _toggleSavedFilter,
                    ),
                    const SizedBox(width: 2),
                  ],
                ),
              ),
              SliverToBoxAdapter(
                child: Container(
                  margin: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.gxSuccessSurface,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.schedule_rounded,
                          color: context.gxSuccessInk, size: 26),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Jobs are available for 24 hours only',
                                style: TextStyle(
                                    fontSize: 15, fontWeight: FontWeight.w800)),
                            Text(
                                'Listings are automatically removed after 24 hours.',
                                style: TextStyle(
                                    fontSize: 12, letterSpacing: -.1)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_loading)
                SliverToBoxAdapter(
                    child: Padding(
                  padding: const EdgeInsets.all(48),
                  child: Center(
                      child: CircularProgressIndicator(
                          color: context.gxSuccessInk)),
                ))
              else if (_failed || visible.isEmpty)
                SliverToBoxAdapter(
                  child: _EmptyJobs(
                    failed: _failed,
                    profile: selected,
                    onRefresh: _load,
                    onShowAll: _savedOnly ? _toggleSavedFilter : null,
                    onEdit: profiles.isEmpty
                        ? widget.onCreateProfile ?? editProfile
                        : editProfile,
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverList.builder(
                    itemCount: visible.length,
                    itemBuilder: (context, index) {
                      final job = visible[index];
                      return _MatchedJobCard(
                        job: job,
                        remaining: job.remainingAt(now),
                        saved: _isSaved(job),
                        onSave: _saving.contains(job.id)
                            ? null
                            : () => _toggleSaved(job),
                        onOpen: () => _details(job),
                        onDismiss: () => _respond(job, interested: false),
                        onShare: () => _respond(job, interested: true),
                      );
                    },
                  ),
                ),
              if (!_failed && !_loading && _hasMore)
                SliverToBoxAdapter(
                  child: Center(
                    child: TextButton(
                      onPressed: _loadingMore ? null : () => _load(more: true),
                      child: Text(_loadingMore ? 'Loading…' : 'Load more jobs',
                          style: TextStyle(color: context.gxSuccessInk)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _profileChip(String label, int count, {JobProfileFilter? profile}) {
    final selected = _profileId == profile?.id;
    final paused = profile != null && !profile.active;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: ChoiceChip(
        selected: selected,
        onSelected: (_) => _selectProfile(profile?.id),
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
        labelPadding: const EdgeInsets.symmetric(horizontal: 2),
        avatarBoxConstraints:
            const BoxConstraints.tightFor(width: 16, height: 16),
        showCheckmark: false,
        backgroundColor: context.gx.card,
        selectedColor: GixbeeTheme.greenAction,
        shape: const StadiumBorder(),
        side: BorderSide(
            color: selected ? GixbeeTheme.greenAction : context.gx.border),
        avatar: profile == null
            ? null
            : Icon(
                paused ? Icons.pause_circle_outline : jobPositionIcon(label),
                size: 16,
                color: selected ? context.gx.onAccent : context.gxSuccessInk,
                semanticLabel: paused ? 'Paused' : null,
              ),
        label: Text('$label ($count)'),
        labelStyle: TextStyle(
            fontSize: 12,
            letterSpacing: -.25,
            fontWeight: FontWeight.w700,
            color: selected ? context.gx.onAccent : context.gx.ink),
      ),
    );
  }
}

class _MatchedJobCard extends StatelessWidget {
  final JobPost job;
  final Duration remaining;
  final bool saved;
  final VoidCallback? onSave;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;
  final VoidCallback onShare;

  const _MatchedJobCard({
    required this.job,
    required this.remaining,
    required this.saved,
    required this.onSave,
    required this.onOpen,
    required this.onDismiss,
    required this.onShare,
  });

  String get _timeLeft {
    if (remaining.inMinutes == 0) return '<1m left';
    final minutes =
        (remaining.inMilliseconds / Duration.millisecondsPerMinute).ceil();
    final hours = minutes ~/ 60;
    if (hours == 0) return '${minutes}m left';
    final rest = minutes % 60;
    return rest == 0 ? '${hours}h left' : '${hours}h ${rest}m left';
  }

  static final _date = DateFormat('d MMM yyyy, h:mm a');
  static final _amount = NumberFormat.decimalPattern('en_IN');

  Widget _summary(BuildContext context, BoxConstraints constraints) {
    final gx = context.gx;
    final green = context.gxSuccessInk;
    final pay = job.payLabel?.replaceAllMapped(
        RegExp(r'\d+'), (m) => _amount.format(int.parse(m[0]!)));
    final unit = job.salaryPeriod == 'PER_JOB'
        ? 'Project Based'
        : 'per ${hiringSalaryUnitLabel(job.salaryPeriod)}';
    final location = job.location.isNotEmpty
        ? job.location
        : (job.workMode == 'REMOTE' ? 'Remote' : 'Location not listed');
    final compact = constraints.maxWidth < 300 ||
        MediaQuery.textScalerOf(context).scale(16) > 18 ||
        (pay?.length ?? 0) > 10;
    final countdown = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: context.gxSuccessSurface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.schedule_rounded, size: 15, color: green),
          const SizedBox(width: 4),
          Flexible(
              child: Text(_timeLeft,
                  style: TextStyle(
                      color: green,
                      fontSize: 13,
                      fontWeight: FontWeight.w700))),
        ],
      ),
    );
    final salary = Wrap(
      direction: compact ? Axis.horizontal : Axis.vertical,
      spacing: compact ? 6 : 0,
      runSpacing: 2,
      crossAxisAlignment:
          compact ? WrapCrossAlignment.center : WrapCrossAlignment.end,
      children: [
        Text(pay ?? 'Pay not listed',
            style: TextStyle(
                color: green, fontSize: 19, fontWeight: FontWeight.w800)),
        if (pay != null && job.salaryPeriod.isNotEmpty)
          Text(unit, style: TextStyle(color: context.gxMutedInk, fontSize: 13)),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: context.gxSuccessSurface,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(jobPositionIcon(job.position, sectorId: job.sectorId),
                  color: green, size: 30),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(job.position,
                      style: TextStyle(
                          color: gx.ink,
                          fontSize: 19,
                          fontWeight: FontWeight.w800)),
                  if (compact) countdown,
                  _item(context, Icons.business_outlined, job.company),
                  _item(context, Icons.location_on_outlined, location),
                ],
              ),
            ),
            if (!compact) ...[
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  countdown,
                  const SizedBox(height: 10),
                  salary,
                ],
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        if (compact) salary,
        Row(
          children: [
            Expanded(
              child: Column(
                children: [
                  _item(context, Icons.access_time_rounded,
                      'Posted ${_date.format(job.createdAt!.toLocal())}'),
                  _item(context, Icons.badge_outlined,
                      'Matching profile: ${job.profileLabel}'),
                ],
              ),
            ),
            IconButton(
              tooltip: saved ? 'Remove from saved jobs' : 'Save job',
              isSelected: saved,
              icon: const Icon(Icons.bookmark_border_rounded),
              selectedIcon: const Icon(Icons.bookmark_rounded),
              color: saved ? green : context.gxMutedInk,
              onPressed: onSave,
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final gx = context.gx;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: gx.card,
        elevation: 3,
        shadowColor: gx.ink.withValues(alpha: .18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: gx.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            InkWell(
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                child: LayoutBuilder(builder: _summary),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: jobButtonStyle(context, outlined: true),
                      onPressed: onDismiss,
                      child: const Text('Not Interested',
                          textAlign: TextAlign.center),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: jobButtonStyle(context),
                      onPressed: onShare,
                      child:
                          const Text('Interested', textAlign: TextAlign.center),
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

  Widget _item(BuildContext context, IconData icon, String label) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: context.gxMutedInk, size: 16),
            const SizedBox(width: 6),
            Expanded(
                child: Text(label,
                    style: TextStyle(color: context.gx.ink, fontSize: 13))),
          ],
        ),
      );
}

class _EmptyJobs extends StatelessWidget {
  final bool failed;
  final JobProfileFilter? profile;
  final VoidCallback onRefresh;
  final VoidCallback? onShowAll;
  final VoidCallback? onEdit;

  const _EmptyJobs(
      {required this.failed,
      required this.profile,
      required this.onRefresh,
      required this.onShowAll,
      required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final name = profile == null ? '' : '${profile!.name} ';
    final savedOnly = onShowAll != null && !failed;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 26),
      child: Column(
        children: [
          if (!failed)
            CustomPaint(
              size: const Size(210, 158),
              painter: _JobSearchIllustration(context.gxSuccessInk,
                  context.gxSuccessSurface, context.gx.card),
            )
          else
            Icon(Icons.cloud_off_rounded, size: 64, color: context.gxMutedInk),
          const SizedBox(height: 14),
          Text(
            failed
                ? 'Could not load jobs'
                : savedOnly
                    ? 'No saved ${name}jobs right now'
                    : 'No ${name}jobs available right now',
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 21,
                height: 1.2,
                fontWeight: FontWeight.w800,
                color: context.gx.ink),
          ),
          const SizedBox(height: 10),
          Text(
            failed
                ? 'Please check your connection and try again.'
                : savedOnly
                    ? 'Tap the bookmark on a job to save it here. Saved jobs also expire 24 hours after posting.'
                    : 'There are no job listings matching your profiles at the moment. Please check back later. New jobs will appear here when they are posted.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: context.gxMutedInk),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: 242,
            child: FilledButton.icon(
              style: jobButtonStyle(context),
              onPressed: savedOnly ? onShowAll : onRefresh,
              icon: Icon(savedOnly
                  ? Icons.work_outline_rounded
                  : Icons.refresh_rounded),
              label: Text(savedOnly ? 'Show all jobs' : 'Refresh Jobs'),
            ),
          ),
          if (!failed) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: 242,
              child: OutlinedButton.icon(
                style: jobButtonStyle(context, outlined: true),
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit Profile'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _JobSearchIllustration extends CustomPainter {
  final Color green, mint, paper;
  _JobSearchIllustration(this.green, this.mint, this.paper);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 210, size.height / 158);
    final fill = Paint()..color = mint;
    final line = Paint()
      ..color = green
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 6;
    canvas.drawPath(
        Path()
          ..moveTo(13, 102)
          ..cubicTo(-10, 61, 36, 55, 52, 31)
          ..cubicTo(83, -9, 121, 16, 149, 35)
          ..cubicTo(198, 38, 220, 86, 180, 114)
          ..cubicTo(145, 176, 50, 167, 13, 102),
        fill);
    canvas.save();
    canvas.translate(104, 84);
    canvas.rotate(-.095);
    RRect box(double x, double y, double w, double h, double radius) =>
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h), Radius.circular(radius));
    final board = box(-51, -58, 102, 121, 11);
    canvas.drawRRect(board, fill..color = paper);
    canvas.drawRRect(board, line);
    canvas.drawCircle(const Offset(0, -64), 8, line);
    canvas.drawRRect(box(-28, -67, 56, 18, 6), fill..color = green);
    canvas.drawRRect(box(-8, -38, 16, 10, 3), line..strokeWidth = 3);
    canvas.drawRRect(box(-18, -33, 36, 22, 4), fill);
    canvas.drawLine(
        const Offset(-18, -24),
        const Offset(18, -24),
        line
          ..color = paper
          ..strokeWidth = 1.5);
    canvas.drawLine(
        const Offset(0, -24), const Offset(0, -20), line..strokeWidth = 3);
    line
      ..color = green.withValues(alpha: .25)
      ..strokeWidth = 3.5;
    canvas.drawLine(const Offset(-35, 0), const Offset(35, 0), line);
    for (final y in [11.0, 32.0]) {
      canvas.drawRRect(box(-34, y, 10, 10, 2), line);
      canvas.drawLine(Offset(-14, y), Offset(23, y), line);
      canvas.drawLine(Offset(-14, y + 8), Offset(3, y + 8), line);
    }
    canvas.restore();
    const center = Offset(145, 99);
    canvas.drawCircle(center, 26, fill..color = paper.withValues(alpha: .95));
    canvas.drawCircle(
        center,
        26,
        line
          ..color = green
          ..strokeWidth = 6);
    canvas.drawLine(
        const Offset(164, 118), const Offset(181, 135), line..strokeWidth = 10);
    line.strokeWidth = 3;
    for (final origin in [const Offset(160, 20), const Offset(31, 143)]) {
      canvas.drawLine(origin, origin + const Offset(9, -8), line);
      canvas.drawLine(
          origin + const Offset(-8, -5), origin + const Offset(-7, -12), line);
      canvas.drawLine(
          origin + const Offset(7, 7), origin + const Offset(14, 6), line);
    }
  }

  @override
  bool shouldRepaint(_JobSearchIllustration old) =>
      green != old.green || mint != old.mint || paper != old.paper;
}
