import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../repositories/events_repository.dart' show eventDate;
import '../../theme.dart';
import '../business/hiring_location_pay.dart' show workScheduleLabels;
import '../business/hiring_sector_grid.dart' show hiringSectorIcon;
import 'hiring_catalog.dart';

class JobProfileCard extends StatelessWidget {
  const JobProfileCard({
    super.key,
    required this.profile,
    required this.catalog,
    required this.ready,
    required this.deleteInDays,
    required this.onChanged,
    required this.onEdit,
    required this.onDelete,
  });

  final Map<String, dynamic> profile;
  final HiringCatalog catalog;
  final bool ready;
  final int deleteInDays;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  static final _amount = NumberFormat.decimalPattern('en_IN');

  Map get _details => profile['seekerDetails'] as Map? ?? const {};

  String get _locations {
    final places = (_details['locations'] as List? ?? [])
        .whereType<Map>()
        .map((place) => place['label'])
        .whereType<String>()
        .where((place) => place.isNotEmpty)
        .take(5);
    return places.isEmpty
        ? profile['preferredLocation']?.toString() ?? ''
        : places.join(' · ');
  }

  String get _pay {
    if (_details['internshipPay'] == 'UNPAID') return 'Unpaid internship';
    final salary = num.tryParse('${profile['expectedSalary']}');
    if (salary == null) return '';
    final period = switch (profile['expectedSalaryPeriod']) {
      'PER_JOB' => 'job',
      'HOURLY' => 'hour',
      'DAILY' => 'day',
      'WEEKLY' => 'week',
      'YEARLY' => 'year',
      _ => 'month',
    };
    return '₹${_amount.format(salary)} per $period${profile['salaryNegotiable'] == true ? ' negotiable' : ''}';
  }

  String get _joining {
    final notice = profile['noticePeriod']?.toString();
    if (notice == 'CUSTOM_DATE' && _details['availableOn'] != null) {
      return 'Joining ${_details['availableOn']}';
    }
    if (notice != null && notice.startsWith('DAYS_')) {
      return 'Within ${notice.substring(5)} days';
    }
    return notice == 'IMMEDIATE' ? 'Immediate' : '';
  }

  @override
  Widget build(BuildContext context) {
    final gx = context.gx;
    final green = context.gxSuccessInk;
    final details = _details;
    final role = profile['jobType']?.toString() ?? '';
    final name = details['profileName']?.toString().trim() ?? '';
    final locations = _locations;
    final pay = _pay;
    final employment =
        catalog.labelForCode(profile['employmentType']?.toString());
    final skills = (profile['skills'] as List? ?? [])
        .whereType<String>()
        .where((skill) => skill.trim().isNotEmpty)
        .toList();
    final summary = [
      if (name.isNotEmpty && name != role) role,
      employment,
      pay,
      workScheduleLabels[details['workSchedule']] ?? '',
      _joining,
    ].where((text) => text.isNotEmpty).join(' · ');
    // Measure the visible profile rather than another role's talent details.
    final fields = [
      ready,
      role.isNotEmpty,
      employment.isNotEmpty,
      locations.isNotEmpty,
      skills.isNotEmpty,
      pay.isNotEmpty,
      profile['experienceYears'] != null,
      profile['noticePeriod'] != null,
    ];
    final strength = fields.where((filled) => filled).length / fields.length;

    final paused = profile['matchingPaused'] == true;
    final isPro = profile['requiresCareerPlan'] == true;
    final isPaid = profile['isPaid'] == true;
    final expiry = isPro ? profile['careerPlanUntil'] : profile['paidUntil'];
    final expired = (isPro || (isPaid && expiry != null)) &&
        DateTime.tryParse('$expiry')?.isAfter(DateTime.now()) != true;
    final active = ready && !expired && !paused;

    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      color: gx.card,
      surfaceTintColor: Colors.transparent,
      elevation: 2,
      shadowColor: gx.ink.withValues(alpha: .15),
      shape: RoundedRectangleBorder(
          side: BorderSide(color: gx.border),
          borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            onTap: onEdit,
            borderRadius: BorderRadius.circular(12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                    color: context.gxSuccessSurface,
                    borderRadius: BorderRadius.circular(12)),
                child: Icon(hiringSectorIcon({'id': profile['sectorId']}),
                    color: green, size: 28),
              ),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                              child: Text(name.isEmpty ? role : name,
                                  style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      color: gx.ink))),
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color:
                                  active ? context.gxSuccessSurface : gx.card2,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Text(
                                active
                                    ? 'Active'
                                    : expired
                                        ? 'Expired'
                                        : 'Paused',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color:
                                        active ? green : context.gxMutedInk)),
                          ),
                        ]),
                    if (locations.isNotEmpty)
                      _summaryLine(
                          context, Icons.location_on_outlined, locations),
                    if (summary.isNotEmpty)
                      _summaryLine(context, Icons.work_outline, summary),
                  ])),
            ]),
          ),
          if (isPaid || isPro)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                  expired
                      ? 'Matching paused. Renew your ${isPro ? 'Pro plan' : 'paid profile'} to resume.'
                      : expiry == null
                          ? 'Paid profile'
                          : '${isPro ? 'Pro access' : 'Paid profile'} until ${eventDate(expiry)}',
                  style: TextStyle(
                      fontSize: 12,
                      color:
                          expired ? context.gxWarningInk : context.gxMutedInk)),
            ),
          const SizedBox(height: 10),
          Material(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            color: active ? context.gxSuccessSurface : gx.card2,
            clipBehavior: Clip.antiAlias,
            child: SwitchListTile(
              key: ValueKey('job-profile-switch-${profile['id']}'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
              secondary: Icon(
                  active
                      ? Icons.notifications_outlined
                      : Icons.notifications_off_outlined,
                  color: active ? green : context.gxMutedInk),
              title: Text('Available for Work',
                  semanticsLabel:
                      'Available for Work, ${name.isEmpty ? role : name}',
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: active ? green : gx.ink)),
              subtitle: Text(
                  !ready
                      ? 'Finish matching details'
                      : expired
                          ? 'Renew to receive matching jobs'
                          : 'Receive matching job notifications for this profile',
                  style: TextStyle(
                      fontSize: 12, height: 1.25, color: context.gxMutedInk)),
              value: active,
              activeThumbColor: gx.onAccent,
              activeTrackColor: GixbeeTheme.accentGreenDark,
              onChanged: expired ? null : onChanged,
            ),
          ),
          const SizedBox(height: 10),
          Row(children: [
            Icon(Icons.verified_user_outlined, size: 18, color: green),
            const SizedBox(width: 6),
            Expanded(
                child: Text('Profile Strength',
                    style: TextStyle(
                        fontSize: 13,
                        color: green,
                        fontWeight: FontWeight.w800))),
            Text('${(strength * 100).round()}%',
                style: TextStyle(
                    fontSize: 13, color: green, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 5),
          LinearProgressIndicator(
              value: strength,
              color: GixbeeTheme.accentGreenDark,
              backgroundColor: gx.border,
              borderRadius: BorderRadius.circular(8),
              minHeight: 5),
          if (skills.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final skill in skills.take(6))
                Container(
                  decoration: BoxDecoration(
                      color: context.gxSuccessSurface,
                      borderRadius: BorderRadius.circular(12)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: Text(skill,
                      style: TextStyle(color: gx.ink, fontSize: 12)),
                ),
            ]),
          ],
          const SizedBox(height: 8),
          Divider(height: 1, color: gx.border),
          Row(children: [
            Expanded(
                child: TextButton.icon(
                    onPressed: onEdit,
                    style: TextButton.styleFrom(foregroundColor: green),
                    icon: const Icon(Icons.edit_outlined, size: 19),
                    label: const Text('Edit'))),
            Container(height: 20, width: 1, color: gx.border),
            Expanded(
                child: TextButton.icon(
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline, size: 19),
                    style: TextButton.styleFrom(
                        foregroundColor: deleteInDays > 0
                            ? context.gxMutedInk
                            : Theme.of(context).colorScheme.error),
                    label: Text(deleteInDays > 0
                        ? 'Delete ($deleteInDays d)'
                        : 'Delete'))),
          ]),
        ]),
      ),
    );
  }

  Widget _summaryLine(BuildContext context, IconData icon, String text) =>
      Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 15, color: context.gxMutedInk),
          const SizedBox(width: 5),
          Expanded(
              child: Text(text,
                  style: TextStyle(fontSize: 12, color: context.gxMutedInk))),
        ]),
      );
}
