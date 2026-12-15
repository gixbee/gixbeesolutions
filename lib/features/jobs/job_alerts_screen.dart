import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../repositories/hiring_repository.dart';
import '../../repositories/talent_repository.dart';
import '../../shared/models/job_post.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_sheet.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_skeleton.dart';
import '../../shared/widgets/gx_empty.dart';
import '../../theme.dart';
import '../business/hiring_location_pay.dart';
import 'match_explanation.dart';
import 'matched_job_detail_screen.dart';
import 'seeker_profile_wizard.dart';

/// Browse classic job board postings (v147 **Board** tab).
/// Gixbee 2026 reskin: neutral header, squircle filter chips, bento job
/// cards (logo block, pay pill, location row), apply via gx_sheet.
///
/// Classic board only — Smart Hiring alerts live on the Alerts tab.
class JobAlertsScreen extends ConsumerStatefulWidget {
  /// Opens the Applications tab after a successful interest.
  final VoidCallback? onOpenApplications;
  final VoidCallback? onCreateProfile;
  final VoidCallback? onEditProfile;
  final int reloadToken;

  const JobAlertsScreen({
    super.key,
    this.onOpenApplications,
    this.onCreateProfile,
    this.onEditProfile,
    this.reloadToken = 0,
  });

  @override
  ConsumerState<JobAlertsScreen> createState() => _JobAlertsScreenState();
}

class _JobAlertsScreenState extends ConsumerState<JobAlertsScreen> {
  String _rank = 'All';
  String? _category;

  static const _ranks = ['All', 'Best Match', 'Nearby', 'New', 'Saved'];
  static const _categories = [
    'Electrician',
    'Plumbing',
    'Cleaning',
    'Painting',
    'Tech',
    'Events',
  ];

  List<JobPost> _jobs = [];
  List<JobPost> _savedJobs = [];
  int _page = 1;
  int _total = 0;
  bool _loadingMore = false;
  bool _isLoading = true;
  bool _loadFailed = false;
  bool _profileReady = true;
  bool _openToWork = true;
  int _seenReload = 0;
  final Set<String> _appliedJobIds = {};

  // v126 alert actions: "Later" bookmarks persist on the talent profile
  // (savedJobIds via POST /talent/saved-jobs/toggle); "Skip" hides for this
  // session only.
  final Set<String> _savedJobIds = {};
  final Set<String> _skippedJobIds = {};

  // Invalidate in-flight pages when a filter changes or the board refreshes.
  int _requestGeneration = 0;
  String? _workSchedule;
  RangeValues _payRange = const RangeValues(0, 2000);
  String? _selectedExp;

  bool get _filtersActive =>
      _workSchedule != null ||
      _payRange != const RangeValues(0, 2000) ||
      _selectedExp != null;

  @override
  void initState() {
    super.initState();
    _fetchJobs();
    _fetchSavedJobs();
  }

  @override
  void didUpdateWidget(JobAlertsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadToken != widget.reloadToken) {
      _fetchJobs();
    }
  }

  Future<void> _fetchSavedJobs() async {
    try {
      final profile = await ref.read(talentRepositoryProvider).getProfile();
      final saved = (profile['savedJobIds'] as List? ?? [])
          .map((e) => e.toString())
          .toSet();
      if (mounted) setState(() => _savedJobIds.addAll(saved));
      await _loadSavedJobs();
    } catch (e) {
      debugPrint('Fetching saved jobs failed: $e');
    }
  }

  static const _experienceCodes = {
    'Fresher': 'fresher',
    '1-3 Years': 'one_to_three',
    '3-5 Years': 'three_to_five',
    '5+ Years': 'five_plus',
  };

  Future<MatchedJobsPage> _requestPage(int page) =>
      ref.read(hiringRepositoryProvider).getMatchedJobsPage(
            page: page,
            workSchedule: _workSchedule,
            category: _category,
            sort: switch (_rank) {
              'Nearby' => 'nearby',
              'New' => 'new',
              _ => 'best',
            },
            payMin: _payRange.start > 0 ? _payRange.start.toInt() : null,
            payMax: _payRange.end < 2000 ? _payRange.end.toInt() : null,
            experience: _experienceCodes[_selectedExp],
          );

  Future<void> _loadMore() async {
    if (_isLoading || _loadingMore || _jobs.length >= _total) return;
    final generation = _requestGeneration;
    setState(() => _loadingMore = true);
    try {
      final page = await _requestPage(_page + 1);
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _jobs = [..._jobs, ...page.items];
        _page = page.page;
        _total = page.total;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted && generation == _requestGeneration) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _loadSavedJobs() async {
    final ids = _savedJobIds.toList();
    final loaded = <JobPost>[];
    for (final id in ids) {
      try {
        loaded.add(await ref.read(hiringRepositoryProvider).getJob(id));
      } catch (_) {}
    }
    if (mounted) setState(() => _savedJobs = loaded);
  }

  Future<void> _toggleSaved(JobPost job) async {
    // Optimistic toggle; revert on failure.
    final wasSaved = _savedJobIds.contains(job.id);
    setState(() {
      if (wasSaved) {
        _savedJobIds.remove(job.id);
        _savedJobs.removeWhere((item) => item.id == job.id);
      } else {
        _savedJobIds.add(job.id);
        _savedJobs = [..._savedJobs.where((item) => item.id != job.id), job];
      }
    });
    try {
      await ref.read(talentRepositoryProvider).toggleSavedJob(job.id);
      if (mounted && !wasSaved) {
        showGxSnack(context, 'Saved for later', type: GxSnackType.success);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          if (wasSaved) {
            _savedJobIds.add(job.id);
            _savedJobs = [
              ..._savedJobs.where((item) => item.id != job.id),
              job
            ];
          } else {
            _savedJobIds.remove(job.id);
            _savedJobs.removeWhere((item) => item.id == job.id);
          }
        });
        showGxSnack(context, 'Could not update: $e', type: GxSnackType.error);
      }
    }
  }

  Future<void> _notInterested(JobPost job) async {
    const reasons = {
      'SALARY_TOO_LOW': 'Salary too low',
      'TOO_FAR': 'Too far',
      'WRONG_ROLE': 'Wrong role',
      'WRONG_SCHEDULE': 'Wrong schedule',
      'COMPANY': 'Company',
      'ALREADY_FOUND_WORK': 'Already found work',
      'OTHER': 'Other',
    };
    final picked = await showGxSheet<String>(
      context,
      title: 'Not interested',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in reasons.entries)
            ListTile(
              title: Text(entry.value),
              onTap: () => Navigator.pop(context, entry.key),
            ),
        ],
      ),
    );
    if (picked == null) return;
    setState(() => _skippedJobIds.add(job.id));
    try {
      await ref.read(hiringRepositoryProvider).notInterested(job.id, picked);
    } catch (e) {
      if (!mounted) return;
      setState(() => _skippedJobIds.remove(job.id));
      showGxSnack(context, 'Could not save feedback: $e',
          type: GxSnackType.error);
    }
  }

  Future<void> _fetchJobs() async {
    final generation = ++_requestGeneration;
    setState(() {
      _isLoading = true;
      _loadingMore = false;
      _loadFailed = false;
    });
    var ready = _profileReady;
    try {
      final page = await _requestPage(1);
      if (!mounted || generation != _requestGeneration) return;
      setState(() {
        _jobs = page.items;
        _page = 1;
        _total = page.total;
        _isLoading = false;
      });
      if (widget.reloadToken > 0 && widget.reloadToken != _seenReload) {
        _seenReload = widget.reloadToken;
        showGxSnack(
          context,
          '${page.total} jobs match your profile',
          type: GxSnackType.success,
        );
      }
    } catch (_) {
      if (mounted && generation == _requestGeneration) {
        setState(() {
          _isLoading = false;
          _loadFailed = true;
        });
      }
      return;
    }
    try {
      final profile = await ref.read(talentRepositoryProvider).getProfile();
      ready = !jobProfileNeedsWizard(profile);
      final open = profile['profileStatus']?.toString() != 'PAUSED';
      if (mounted && generation == _requestGeneration) {
        setState(() {
          _profileReady = ready;
          _openToWork = open;
        });
      }
    } catch (_) {}
  }

  // Matched results are already globally ranked and filtered on the server.
  // Saved jobs are fetched by ID, so apply their filters locally.
  List<JobPost> _visibleJobs() {
    final saved = _rank == 'Saved';
    final category = _category?.toLowerCase();
    return (saved ? _savedJobs : _jobs).where((job) {
      if (_workSchedule != null && job.workSchedule != _workSchedule) {
        return false;
      }
      if (!saved) return !_skippedJobIds.contains(job.id);
      if (category != null &&
          !job.title.toLowerCase().contains(category) &&
          !job.jobType.toLowerCase().contains(category)) {
        return false;
      }
      final high = job.salaryMax ?? job.salaryMin;
      final low = job.salaryMin ?? job.salaryMax;
      if ((_payRange.start > 0 && (high == null || high < _payRange.start)) ||
          (_payRange.end < 2000 && (low == null || low > _payRange.end))) {
        return false;
      }
      if (_selectedExp == null) return true;
      final years = job.experienceMin ??
          double.tryParse(
              RegExp(r'\d+(?:\.\d+)?').firstMatch(job.experience)?.group(0) ??
                  '') ??
          0;
      return switch (_experienceCodes[_selectedExp]) {
        'fresher' => years < 1,
        'one_to_three' => years >= 1 && years < 3,
        'three_to_five' => years >= 3 && years < 5,
        'five_plus' => years >= 5,
        _ => true,
      };
    }).toList(growable: false);
  }

  void _showFilterSheet() {
    var range = _payRange;
    var exp = _selectedExp;
    var schedule = _workSchedule ?? '';

    void apply(BuildContext ctx, {bool reset = false}) {
      final next = reset || schedule.isEmpty ? null : schedule;
      final nextRange = reset ? const RangeValues(0, 2000) : range;
      final nextExp = reset ? null : exp;
      final reload = next != _workSchedule ||
          nextRange != _payRange ||
          nextExp != _selectedExp;
      Navigator.pop(ctx);
      if (!mounted) return;
      setState(() {
        _payRange = nextRange;
        _selectedExp = nextExp;
        _workSchedule = next;
      });
      if (reload && _rank != 'Saved') _fetchJobs();
    }

    final labelStyle = Theme.of(context).textTheme.titleSmall;
    showGxSheet<void>(
      context,
      title: 'Filters',
      child: StatefulBuilder(
        builder: (ctx, setSheet) => ListView(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: [
            Text('Work schedule', style: labelStyle),
            const SizedBox(height: 10),
            WorkScheduleChoices(
              selected: schedule,
              includeAny: true,
              onSelect: (code) => setSheet(() => schedule = code),
            ),
            const SizedBox(height: 12),
            Text('Pay range (as listed)', style: labelStyle),
            Text(
              '₹${range.start.toInt()} – ₹${range.end.toInt()}${range.end == 2000 ? '+' : ''}',
              style: TextStyle(
                  color: context.gxSuccessInk, fontWeight: FontWeight.w700),
            ),
            RangeSlider(
              values: range,
              min: 0,
              max: 2000,
              divisions: 20,
              labels: RangeLabels(
                '₹${range.start.toInt()}',
                range.end == 2000 ? '₹2000+' : '₹${range.end.toInt()}',
              ),
              activeColor: GixbeeTheme.accentGreen,
              onChanged: (val) => setSheet(() => range = val),
            ),
            const SizedBox(height: 12),
            Text('Experience level', style: labelStyle),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: _experienceCodes.keys.map((e) {
                final selected = exp == e;
                return ChoiceChip(
                  label: Text(e),
                  selected: selected,
                  selectedColor:
                      GixbeeTheme.accentGreen.withValues(alpha: 0.18),
                  onSelected: (_) => setSheet(() => exp = selected ? null : e),
                );
              }).toList(),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: GxButton(
                    label: 'Reset',
                    onTap: () => apply(ctx, reset: true),
                    filled: false,
                    accent: context.gxSuccessInk,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GxButton(
                    label: 'Apply',
                    onTap: () => apply(ctx),
                    gradient: GixbeeTheme.greenActionGradient,
                    accent: context.gxSuccessInk,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _boardStatus(String? schedule) {
    if (_loadFailed && _rank != 'Saved') {
      return GxEmptyState(
        icon: Icons.cloud_off_outlined,
        title: 'Unable to load matches',
        actionLabel: 'Refresh Matches',
        onAction: _fetchJobs,
      );
    }
    if (!_profileReady) {
      return GxEmptyState(
        icon: Icons.badge_outlined,
        title: 'Create your job profile',
        message:
            'Tell us what work you’re looking for so Gixbee can find matching jobs near you.',
        actionLabel: 'Create Profile',
        onAction: widget.onCreateProfile,
      );
    }
    final filtered = _filtersActive || _category != null;
    final saved = _rank == 'Saved';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GxEmptyState(
          icon: saved ? Icons.bookmark_border : Icons.search_off,
          title: saved ? 'No saved jobs' : 'No jobs match yet',
          message: !saved && !_openToWork
              ? 'Open to work is off, so your profile is not being matched.'
              : schedule != null
                  ? 'Try another work schedule or choose Any schedule.'
                  : filtered
                      ? 'Try a different category or adjust your filters.'
                      : saved
                          ? 'Tap the bookmark on a job to save it here.'
                          : 'We’ll show jobs here when they match your profile, skills and preferred location.',
          actionLabel: _filtersActive ? 'Change filters' : 'Refresh Matches',
          onAction: _filtersActive
              ? _showFilterSheet
              : saved
                  ? null
                  : _fetchJobs,
        ),
        if (!saved) ...[
          TextButton(
            onPressed: widget.onEditProfile,
            child: const Text('Edit Profile'),
          ),
          if (_jobs.length < _total)
            TextButton(
              onPressed: _loadingMore ? null : _loadMore,
              child: Text(_loadingMore ? 'Loading…' : 'Load more'),
            ),
        ],
      ],
    );
  }

  Widget _filterRow(
    List<String> labels,
    String? selected,
    ValueChanged<String> onSelect, {
    bool category = false,
  }) =>
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            for (final label in labels) ...[
              if (label != labels.first) const SizedBox(width: 8),
              ChoiceChip(
                label: Text(label),
                showCheckmark: category,
                checkmarkColor: context.gxSuccessInk,
                selected: label == selected,
                selectedColor: category
                    ? context.gxSuccessSurface
                    : GixbeeTheme.greenAction,
                side: BorderSide(
                    color: label == selected
                        ? context.gxSuccessInk
                        : context.gx.border),
                labelStyle: TextStyle(
                  color: label == selected
                      ? (category ? context.gxSuccessInk : Colors.white)
                      : context.gx.ink,
                  fontSize: 13,
                  fontWeight:
                      label == selected ? FontWeight.w700 : FontWeight.w500,
                ),
                onSelected: (_) => onSelect(label),
              ),
            ],
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final schedule = workScheduleLabels[_workSchedule];
    final visibleJobs = _visibleJobs();

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── NEUTRAL HEADER ──
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Row(
              children: [
                GxPressable(
                  onTap: () => Navigator.pop(context),
                  child: const _RoundIconButton(
                      icon: Icons.arrow_back, semanticLabel: 'Go back'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Jobs',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 19,
                          color: context.gx.ink,
                        ),
                      ),
                      Text(
                        schedule != null
                            ? 'Work schedule: $schedule'
                            : _rank == 'Saved'
                                ? 'Your saved jobs'
                                : _jobs.isEmpty
                                    ? 'Recommended jobs for you'
                                    : 'Jobs matched to your profile',
                        style: TextStyle(
                          color: context.gx.ink.withValues(alpha: 0.55),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                GxPressable(
                  onTap: _showFilterSheet,
                  child: Stack(
                    children: [
                      const _RoundIconButton(
                          icon: Icons.tune_rounded, semanticLabel: 'Filters'),
                      if (_filtersActive)
                        Positioned(
                          right: 2,
                          top: 2,
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: GixbeeTheme.accentGreen,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          _filterRow(_ranks, _rank, (rank) {
            if (_rank == rank) return;
            setState(() => _rank = rank);
            if (rank != 'Saved') _fetchJobs();
          }),
          _filterRow(_categories, _category, (category) {
            setState(() => _category = _category == category ? null : category);
            if (_rank != 'Saved') _fetchJobs();
          }, category: true),
          const SizedBox(height: 12),

          // ── JOB LIST ──
          Expanded(
            child: _isLoading && _rank != 'Saved'
                ? ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: 6,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (_, __) => const GxSkeleton(
                        width: double.infinity, height: 150, radius: 16),
                  )
                : ((_loadFailed && _rank != 'Saved') ||
                        !_profileReady ||
                        visibleJobs.isEmpty)
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: _boardStatus(schedule),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _fetchJobs,
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          itemCount: visibleJobs.length +
                              (_rank != 'Saved' && _jobs.length < _total
                                  ? 1
                                  : 0),
                          itemBuilder: (context, i) {
                            if (i >= visibleJobs.length) {
                              return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                child: TextButton(
                                  onPressed: _loadingMore ? null : _loadMore,
                                  child: Text(
                                      _loadingMore ? 'Loading…' : 'Load more'),
                                ),
                              );
                            }
                            return _JobBentoCard(
                              job: visibleJobs[i],
                              applied:
                                  _appliedJobIds.contains(visibleJobs[i].id),
                              saved: _savedJobIds.contains(visibleJobs[i].id),
                              onApply: () async {
                                final applied = await Navigator.push<bool>(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => MatchedJobDetailScreen(
                                        job: visibleJobs[i]),
                                  ),
                                );
                                if (applied == true) _fetchJobs();
                              },
                              onSave: () => _toggleSaved(visibleJobs[i]),
                              onSkip: () => _notInterested(visibleJobs[i]),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────
// ROUND ICON BUTTON (header)
// ─────────────────────────────────────
class _RoundIconButton extends StatelessWidget {
  final IconData icon;
  final String? semanticLabel;
  const _RoundIconButton({required this.icon, this.semanticLabel});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final container = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cs.surface,
        shape: BoxShape.circle,
        border: Border.all(color: context.gx.border),
      ),
      child: Icon(icon, size: 19, color: context.gx.ink),
    );
    if (semanticLabel == null) return container;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: container,
    );
  }
}

// ─────────────────────────────────────
// BENTO JOB CARD — logo block · pay pill · location row
// ─────────────────────────────────────
class _JobBentoCard extends StatelessWidget {
  final JobPost job;
  final bool applied;
  final bool saved;
  final VoidCallback onApply;
  final VoidCallback onSave;
  final VoidCallback onSkip;
  const _JobBentoCard(
      {required this.job,
      required this.applied,
      required this.saved,
      required this.onApply,
      required this.onSave,
      required this.onSkip});

  IconData get _typeIcon => switch (job.jobType) {
        'Electrician' => Icons.electrical_services,
        'Plumbing' => Icons.plumbing,
        'Cleaning' => Icons.cleaning_services,
        'Painting' => Icons.format_paint,
        'Tech' => Icons.computer,
        'Events' => Icons.celebration,
        _ => Icons.work_outline,
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return GxPressable(
      onTap: applied ? null : onApply,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: cs.surfaceContainerHighest.withValues(alpha: 0.3),
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: 0.2),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: context.gxSuccessSurface,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(_typeIcon, color: context.gxSuccessInk, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        job.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        job.businessName ?? job.employerName ?? 'Business',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                      if (job.businessVerified)
                        Text('Verified',
                            style: TextStyle(
                                color: context.gxSuccessInk,
                                fontSize: 12,
                                fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (job.jobType.isNotEmpty)
                  _badge(context, job.jobType.toUpperCase()),
                if (workScheduleLabels[job.workSchedule]
                    case final String schedule)
                  Text(schedule,
                      style: Theme.of(context).textTheme.labelMedium),
              ],
            ),
            if (job.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                job.description,
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 13,
                  height: 1.4,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            if (job.distanceExact && job.distanceKm != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${job.distanceKm!.toStringAsFixed(1)} km away',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
            if (job.matchScore != null) ...[
              const SizedBox(height: 8),
              MatchExplanationBlock(
                score: job.matchScore,
                reasons: job.matchReasons,
                warnings: job.matchWarnings,
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _detail(context, Icons.location_on_outlined,
                    job.location.isEmpty ? 'Location not set' : job.location),
                if (job.createdAt != null)
                  _detail(context, Icons.schedule,
                      DateFormat.yMMMd().format(job.createdAt!)),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _badge(context, job.payLabel ?? 'Pay not listed', fontSize: 14),
                if (job.experience.isNotEmpty)
                  _detail(context, Icons.work_outline, job.experience),
              ],
            ),
            Divider(height: 22, color: cs.outlineVariant),
            Row(
              children: [
                IconButton(
                  tooltip: saved ? 'Remove from saved' : 'Save for later',
                  onPressed: onSave,
                  icon: Icon(
                    saved
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_outline_rounded,
                    color: saved ? context.gxSuccessInk : cs.onSurfaceVariant,
                  ),
                ),
                if (!applied)
                  IconButton(
                    tooltip: 'Skip this job',
                    onPressed: onSkip,
                    icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: applied
                      ? Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: _badge(context, 'Applied', fontSize: 14),
                        )
                      : FilledButton(
                          style: FilledButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: GixbeeTheme.greenAction,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 10),
                            minimumSize: const Size(0, 48),
                          ),
                          onPressed: onApply,
                          child: const Text('View Job',
                              textAlign: TextAlign.center),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _detail(BuildContext context, IconData icon, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: context.gxMutedInk),
          const SizedBox(width: 4),
          Flexible(
            child: Text(text,
                style: TextStyle(color: context.gxMutedInk, fontSize: 12)),
          ),
        ],
      );

  Widget _badge(BuildContext context, String label, {double fontSize = 11}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: context.gxSuccessSurface,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: fontSize,
              color: context.gxSuccessInk),
        ),
      );
}
