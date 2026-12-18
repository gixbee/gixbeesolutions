import '../../shared/widgets/business_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/hiring_repository.dart';
import '../../services/journey_tracker.dart';
import '../../shared/models/job_post.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../theme.dart';
import '../jobs/match_explanation.dart';
import '../messages/chat_thread_screen.dart';
import 'hiring_location_pay.dart'
    show hiringSalaryUnitLabel, workScheduleLabels;

// Keep candidates and their invite target tied to the same job, even if a
// different selection fails or a previous lookup finishes late.
final _recommendations = FutureProvider.autoDispose
    .family<List<CandidateMatch>, String>((ref, jobId) async {
  final repo = ref.watch(hiringRepositoryProvider);
  final tracker = ref.read(journeyTrackerProvider);
  tracker.track('hire_service', 'search_started', selection: jobId);
  try {
    final candidates = await repo.recommendedCandidates(jobId);
    if (ref.mounted) {
      tracker.track('hire_service', 'search_completed', selection: jobId);
    }
    return candidates;
  } catch (_) {
    if (ref.mounted) {
      tracker.track('hire_service', 'search_failed',
          selection: jobId, failed: true);
    }
    rethrow;
  }
});

class RecommendedCandidatesScreen extends ConsumerStatefulWidget {
  final String? businessId;
  const RecommendedCandidatesScreen({super.key, this.businessId});

  @override
  ConsumerState<RecommendedCandidatesScreen> createState() =>
      _RecommendedCandidatesScreenState();
}

class _RecommendedCandidatesScreenState
    extends ConsumerState<RecommendedCandidatesScreen> {
  List<JobPost> _jobs = [];
  String? _jobId;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    ref.read(journeyTrackerProvider).track('hire_service', 'entered');
    _loadJobs();
  }

  Future<void> _loadJobs() async {
    try {
      final jobs = await ref
          .read(hiringRepositoryProvider)
          .getMyJobs(businessId: widget.businessId);
      if (!mounted) return;
      setState(() {
        _jobs = jobs.where((j) => j.isActive).toList();
        _jobId = _jobs.isEmpty ? null : _jobs.first.id;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      ref.read(journeyTrackerProvider).track(
            'hire_service',
            'search_failed',
            failed: true,
          );
      setState(() => _loading = false);
      showGxSnack(context, 'Could not load jobs: $e', type: GxSnackType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final jobId = _jobId;
    final candidates =
        jobId == null ? null : ref.watch(_recommendations(jobId));
    return BusinessWorkspace(
      builder: (context) => _buildWorkspace(context, jobId, candidates),
    );
  }

  Widget _buildWorkspace(
    BuildContext context,
    String? jobId,
    AsyncValue<List<CandidateMatch>>? candidates,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(title: const Text('Recommended Candidates')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                if (_jobs.isEmpty)
                  const Text('Publish a job to see recommended candidates.')
                else
                  DropdownButton<String>(
                    isExpanded: true,
                    value: jobId,
                    items: [
                      for (final job in _jobs)
                        DropdownMenuItem(
                          value: job.id,
                          child: Text(
                            [
                              job.title,
                              if (workScheduleLabels[job.workSchedule]
                                  case final String schedule)
                                schedule,
                            ].join(' · '),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (id) {
                      if (id == null) return;
                      setState(() => _jobId = id);
                    },
                  ),
                const SizedBox(height: 12),
                if (jobId != null && candidates != null)
                  ...candidates.when<List<Widget>>(
                    skipLoadingOnRefresh: false,
                    loading: () => const [LinearProgressIndicator()],
                    error: (_, __) => [
                      const Text('Could not load candidates for this job.'),
                      TextButton(
                        onPressed: () =>
                            ref.invalidate(_recommendations(jobId)),
                        child: const Text('Retry'),
                      ),
                    ],
                    data: (people) => [
                      if (people.isEmpty)
                        const Text('No matching candidates for this job yet.'),
                      for (final person in people)
                        _card(context, jobId, person),
                    ],
                  ),
              ],
            ),
    );
  }

  Widget _card(BuildContext context, String jobId, CandidateMatch person) {
    final role = person.roles.isEmpty ? 'Candidate' : person.roles.first;
    final period = hiringSalaryUnitLabel(person.expectedSalaryPeriod);
    final km = person.distanceKm == null
        ? ''
        : '${person.distanceKm!.toStringAsFixed(1)} km away';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: Theme.of(context)
                .colorScheme
                .outlineVariant
                .withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(person.name,
              style:
                  const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text(role),
          Text('${person.experienceYears.toStringAsFixed(0)} years experience'),
          if (km.isNotEmpty) Text(km),
          if (person.expectedSalary != null && person.expectedSalary! > 0)
            Text(
                'Expected ₹${person.expectedSalary!.toInt()}${period.isEmpty ? '' : '/$period'}'),
          const SizedBox(height: 8),
          MatchExplanationBlock(
            score: person.matchScore,
            reasons: person.reasons,
            warnings: person.warnings,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: GxButton(
                  label: 'View Profile',
                  filled: false,
                  accent: GixbeeTheme.accentBlue,
                  height: 42,
                  onTap: () {
                    showDialog<void>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text(person.name),
                        content: Text(
                          '${person.roles.join(', ')}\n${person.skills.join(', ')}\n${person.experienceYears} years',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Close'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: GxButton(
                  label: 'Invite to Chat',
                  accent: GixbeeTheme.accentBlue,
                  gradient: const [GixbeeTheme.accentBlue, Color(0xFF1D4ED8)],
                  height: 42,
                  onTap: () async {
                    if (_jobId != jobId) return;
                    try {
                      await ref.read(hiringRepositoryProvider).inviteCandidate(
                            jobId,
                            person.candidateId,
                          );
                      if (!context.mounted || _jobId != jobId) return;
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ChatThreadScreen(
                            otherUserId: person.candidateId,
                            otherUserName: person.name,
                          ),
                        ),
                      );
                    } catch (e) {
                      if (!context.mounted || _jobId != jobId) return;
                      showGxSnack(context, 'Could not invite: $e',
                          type: GxSnackType.error);
                    }
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
