import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../shared/models/job_post.dart';
import '../../theme.dart';
import '../business/hiring_location_pay.dart'
    show hiringSalaryUnitLabel, workModeListLabel, workScheduleLabels;
import 'driving_preferences.dart';
import 'job_module_header.dart';
import 'qualification_marks.dart';

final _amount = NumberFormat.decimalPattern('en_IN');

/// Only employer fields belong here. The matching profile and its travel
/// preferences are separate from the published requirements.
extension PublishedJobInfo on JobPost {
  String get _employer =>
      [businessName, employerName]
          .whereType<String>()
          .map((name) => name.trim())
          .where((name) => name.isNotEmpty)
          .firstOrNull ??
      '';

  String get publishedPay {
    if (internshipPay == 'UNPAID') return 'Unpaid internship';
    String rupees(num value) => '₹${_amount.format(value)}';
    final low = salaryMin;
    final high = salaryMax;
    if (low == null && high == null) return '';
    final amount = low == null
        ? 'Up to ${rupees(high!)}'
        : high != null && high > low
            ? '${rupees(low)} – ${rupees(high)}'
            : rupees(low);
    final period =
        salaryPeriod == 'YEARLY' ? 'year' : hiringSalaryUnitLabel(salaryPeriod);
    return period.isEmpty ? amount : '$amount per $period';
  }

  String get _joining {
    if (joiningDate == 'IMMEDIATE') return 'Immediately';
    final date = DateTime.tryParse(joiningDate ?? '');
    return date == null ? '' : DateFormat('d MMM yyyy').format(date);
  }

  String get _experience {
    final years = experienceMin;
    if (years == null) return experience;
    return '${_amount.format(years)} ${years == 1 ? 'Year' : 'Years'}';
  }

  String get shareSummary => [
        title.trim(),
        _employer,
        location,
        jobType,
        publishedPay,
        requiredSkills.join(', '),
      ].where((line) => line.isNotEmpty).join('\n');
}

class JobRequirements extends StatelessWidget {
  const JobRequirements({super.key, required this.job});
  final JobPost job;

  @override
  Widget build(BuildContext context) {
    final green = context.gxSuccessInk;
    final pay = job.publishedPay;
    final joining = job._joining;
    final experience = job._experience;
    final marks = job.minimumMarksBps;
    final qualification = job.qualificationLabel?.trim() ?? '';
    final driving = drivingPreferencesLabel(job.drivingPreferences.toSet());
    final credentials = <String, String>{
      if (job.specializationLabels.isNotEmpty)
        job.typeLabel: job.specializationLabels.join(', '),
      if (qualification.isNotEmpty)
        (job.qualificationRequired
            ? 'Qualification'
            : 'Preferred Qualification'): qualification,
      if (qualificationCourseStatuses[job.qualificationCourseStatus]
          case final status?)
        'Course Status': status,
      if (marks != null) 'Minimum Marks': '${formatQualificationMarks(marks)}%',
      if (experience.isNotEmpty) 'Minimum Experience': experience,
      if (driving.isNotEmpty) 'Driving Preferences': driving,
    };
    final terms = <String, String>{
      if (pay.isNotEmpty) 'Expected Pay': pay,
      if (job.salaryNegotiable case final negotiable?
          when job.internshipPay != 'UNPAID')
        'Salary Negotiable': negotiable ? 'Yes' : 'No',
      if (joining.isNotEmpty) 'Available to Join': joining,
    };
    final location = job.location.trim();
    final modes = job.publishedWorkModes;
    final sections = [
      if (credentials.isNotEmpty || job.requiredSkills.isNotEmpty)
        _Section(Icons.school_outlined, 'Qualifications & Skills', [
          if (credentials.isNotEmpty) _Facts(credentials),
          if (job.requiredSkills.isNotEmpty) ...[
            if (credentials.isNotEmpty)
              Divider(color: context.gx.border, height: 14),
            const Text('Skills Required',
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final skill in job.requiredSkills) _Tag(skill)
            ]),
          ],
        ]),
      if (location.isNotEmpty && location.toUpperCase() != 'REMOTE')
        _Section(Icons.location_on_outlined, 'Preferred Location', [
          Align(alignment: Alignment.centerLeft, child: _Tag(location)),
        ]),
      if (job.workSchedules.isNotEmpty || modes.isNotEmpty)
        _Section(Icons.calendar_month_outlined, 'Work Schedule', [
          if (modes.isNotEmpty)
            _Facts({'Work Preferences': workModeListLabel(modes)}),
          if (modes.isNotEmpty && job.workSchedules.isNotEmpty)
            const SizedBox(height: 8),
          if (job.workSchedules.isNotEmpty)
            Wrap(spacing: 4, runSpacing: 6, children: [
              for (final code in job.workSchedules)
                _Tag(workScheduleLabels[code]!, icon: Icons.check_box_rounded),
            ]),
        ]),
      if (terms.isNotEmpty)
        _Section(Icons.payments_outlined, 'Pay & Availability', [
          _Facts(terms,
              labelFlex: 40,
              highlighted: const {'Salary Negotiable', 'Available to Join'}),
        ]),
      if (job.description.trim().isNotEmpty)
        _Section(Icons.description_outlined, 'Job Description',
            [Text(job.description.trim())]),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _summary(context, pay),
      if (sections.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(top: 16),
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
              color: context.gxSuccessSurface,
              borderRadius: BorderRadius.circular(14)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.track_changes_rounded, color: green),
            const SizedBox(width: 10),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text('Employer Requirements',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: green)),
                  const SizedBox(height: 3),
                  const Text(
                      'The employer is looking for a candidate with the following criteria.',
                      style: TextStyle(fontSize: 13)),
                ])),
          ]),
        ),
      ...sections,
    ]);
  }

  Widget _summary(BuildContext context, String pay) {
    final green = context.gxSuccessInk;
    final position = job.title.trim();
    final employer = job._employer;
    final compact = MediaQuery.sizeOf(context).width < 370 ||
        MediaQuery.textScalerOf(context).scale(14) > 17;
    final symbol = Container(
      padding: EdgeInsets.all(compact ? 8 : 12),
      decoration: BoxDecoration(
          color: context.gxSuccessSurface,
          borderRadius: BorderRadius.circular(14)),
      child: Icon(jobPositionIcon(position, sectorId: job.sectorId),
          color: green, size: compact ? 28 : 36),
    );
    final heading = Text(position,
        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900));
    Widget item(IconData icon, String label) =>
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 17),
          const SizedBox(width: 6),
          Flexible(child: Text(label)),
        ]);
    final details =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (compact)
        Row(children: [
          symbol,
          const SizedBox(width: 10),
          Expanded(child: heading)
        ])
      else if (position.isNotEmpty)
        heading,
      if (employer.isNotEmpty || job.businessVerified != null)
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (employer.isNotEmpty)
                  item(Icons.business_outlined, employer),
                if (job.businessVerified == true)
                  const _Tag('Verified', icon: Icons.check_rounded)
                else if (job.businessVerified == false)
                  Text('Unverified',
                      style:
                          TextStyle(color: context.gxMutedInk, fontSize: 13)),
              ]),
        ),
      if (job.location.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 5),
            child: item(Icons.location_on_outlined, job.location)),
      if (pay.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(pay,
                style: TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 17, color: green))),
      if (job.jobType.isNotEmpty || job.openings > 0)
        Padding(
          padding: const EdgeInsets.only(top: 7),
          child: Wrap(spacing: 18, runSpacing: 5, children: [
            if (job.jobType.isNotEmpty) item(Icons.work_outline, job.jobType),
            if (job.openings > 0)
              item(
                  Icons.people_outline,
                  job.openings == 1
                      ? '1 Vacancy'
                      : '${job.openings} Vacancies'),
          ]),
        ),
    ]);
    return compact
        ? details
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            symbol,
            const SizedBox(width: 12),
            Expanded(child: details),
          ]);
  }
}

class _Section extends StatelessWidget {
  const _Section(this.icon, this.title, this.children);
  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.gx.card,
          border: Border.all(color: context.gx.border),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
                color: context.gx.ink.withValues(alpha: .04),
                blurRadius: 4,
                offset: const Offset(0, 2))
          ],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: context.gxSuccessInk, size: 23),
            const SizedBox(width: 10),
            Expanded(
                child: Semantics(
                    header: true,
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800)))),
          ]),
          const SizedBox(height: 10),
          ...children,
        ]),
      );
}

class _Facts extends StatelessWidget {
  const _Facts(this.values, {this.highlighted = const {}, this.labelFlex = 45});
  final Map<String, String> values;
  final Set<String> highlighted;
  final int labelFlex;

  @override
  Widget build(BuildContext context) {
    final stack = MediaQuery.sizeOf(context).width < 350 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    final rows = <Widget>[];
    for (final entry in values.entries) {
      final label =
          Text(entry.key, style: const TextStyle(fontWeight: FontWeight.w600));
      final value = highlighted.contains(entry.key)
          ? _Tag(entry.value)
          : Text(entry.value);
      if (rows.isNotEmpty) {
        rows.add(Divider(color: context.gx.border, height: 14));
      }
      rows.add(stack
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [label, const SizedBox(height: 3), value])
          : Row(children: [
              Expanded(flex: labelFlex, child: label),
              const SizedBox(width: 8),
              Expanded(
                  flex: 100 - labelFlex,
                  child: Align(alignment: Alignment.centerLeft, child: value)),
            ]));
    }
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.label, {this.icon});
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
            color: context.gxSuccessSurface,
            borderRadius: BorderRadius.circular(14)),
        padding:
            EdgeInsets.symmetric(horizontal: icon == null ? 9 : 3, vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[
            Icon(icon, color: context.gxSuccessInk, size: 13),
            const SizedBox(width: 2)
          ],
          Flexible(
              child: Text(label,
                  style: TextStyle(
                      color: context.gxSuccessInk,
                      fontWeight: FontWeight.w700,
                      fontSize: icon == null ? 13 : 12))),
        ]),
      );
}
