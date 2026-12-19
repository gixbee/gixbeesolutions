import 'dart:async';

import 'package:flutter/material.dart';

import '../../shared/models/job_post.dart';
import '../../theme.dart';
import '../business/hiring_location_pay.dart'
    show hiringSalaryUnitLabel, workScheduleLabels;
import 'match_explanation.dart';
import 'matched_job_actions.dart';

class MatchedJobDetailScreen extends StatefulWidget {
  final JobPost job;
  final DateTime Function() now;
  final VoidCallback? onOpenApplications;
  const MatchedJobDetailScreen(
      {super.key,
      required this.job,
      this.now = DateTime.now,
      this.onOpenApplications});

  @override
  State<MatchedJobDetailScreen> createState() => _MatchedJobDetailScreenState();
}

class _MatchedJobDetailScreenState extends State<MatchedJobDetailScreen> {
  Timer? _expiry;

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

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final expired = job.remainingAt(widget.now()) <= Duration.zero;
    final matched = job.matchedProfileId?.isNotEmpty == true;
    return Scaffold(
      backgroundColor: context.gx.card,
      appBar:
          AppBar(title: const Text('Job'), backgroundColor: context.gx.card),
      body: expired
          ? const Center(child: Text('This job is no longer available.'))
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                Text(job.position,
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w900)),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                        child: Text(job.company,
                            style: TextStyle(color: context.gxMutedInk))),
                    if (job.businessVerified)
                      Text('Verified',
                          style: TextStyle(
                              color: context.gxSuccessInk,
                              fontWeight: FontWeight.w800,
                              fontSize: 12)),
                  ],
                ),
                if (job.location.isNotEmpty) Text(job.location),
                const SizedBox(height: 14),
                Text(_pay(job),
                    style: TextStyle(
                        color: context.gxSuccessInk,
                        fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Text('${_mode(job.workMode)} · ${job.jobType}'),
                Text(job.openings == 1
                    ? '1 vacancy'
                    : '${job.openings} vacancies'),
                if (job.experience.trim().isNotEmpty)
                  Text('Experience: ${job.experience}'),
                if (job.qualificationLabel?.isNotEmpty == true)
                  Text(
                      '${job.qualificationRequired ? 'Minimum qualification' : 'Preferred qualification'}: ${job.qualificationLabel}'),
                if (workScheduleLabels[job.workSchedule]
                    case final String schedule)
                  Text(schedule),
                if (job.distanceExact && job.distanceKm != null)
                  Text('${job.distanceKm!.toStringAsFixed(1)} km away'),
                const SizedBox(height: 16),
                Text(job.description),
                const SizedBox(height: 16),
                if (job.requiredSkills.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final skill in job.requiredSkills)
                        Chip(label: Text(skill)),
                    ],
                  ),
                if (matched) ...[
                  const SizedBox(height: 18),
                  Text('Matching profile: ${job.profileLabel}',
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 8),
                  MatchExplanationBlock(
                    score: job.matchScore,
                    reasons: job.matchReasons,
                    warnings: job.matchWarnings,
                    verified: job.businessVerified,
                  ),
                ],
              ],
            ),
      bottomNavigationBar: expired
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: !matched
                    ? const Text(
                        'You need an active matching profile to apply.')
                    : FilledButton(
                        style: jobButtonStyle(context),
                        onPressed: () async {
                          final shared = await showJobResponseSheet(
                            context,
                            job: job,
                            interested: true,
                            now: widget.now,
                            onOpenApplications: widget.onOpenApplications,
                          );
                          if (context.mounted && shared) {
                            Navigator.pop(context, true);
                          }
                        },
                        child: const Text('Interested'),
                      ),
              ),
            ),
    );
  }

  String _pay(JobPost job) {
    final label = job.payLabel;
    if (label == null) return 'Pay not listed';
    final unit = hiringSalaryUnitLabel(job.salaryPeriod);
    return unit.isEmpty ? label : '$label / $unit';
  }

  String _mode(String mode) => switch (mode) {
        'REMOTE' => 'Remote',
        'HYBRID' => 'Hybrid',
        _ => 'On-site',
      };
}
