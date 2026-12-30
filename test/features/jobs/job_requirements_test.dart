import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/job_requirements.dart';
import 'package:gixbee/features/jobs/matched_job_detail_screen.dart';
import 'package:gixbee/shared/models/job_post.dart';

final _posted = DateTime.utc(2026, 12, 27);
JobPost _post(Map<String, Object?> fields) => JobPost.fromJson({
      'id': 'offer',
      'createdAt': _posted.toIso8601String(),
      'matchedProfileId': 'candidate-id',
      'matchedPosition': 'Candidate position',
      'matchedProfileName': 'Private candidate information',
      'businessLocation': 'Head office',
      'distanceExact': true,
      'distanceKm': 25,
      'reasons': ['Travel distance is within matching area'],
      'title': 'Car Driver',
      ...fields,
    });

Future<void> _show(WidgetTester tester, JobPost job, {double scale = 1}) async {
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => MediaQuery(
      data:
          MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: ProviderScope(child: MatchedJobDetailScreen(job: job, now: () => _posted)),
  ));
}

void main() {
  testWidgets('Job Details uses the published criteria and hides match data',
      (tester) async {
    final job = _post({
      'businessName': 'Example Transport',
      'businessVerified': true,
      'location': 'Tiruvalla, Kerala',
      'jobType': 'Full Time',
      'openings': 2,
      'salaryMin': '15000.00',
      'salaryMax': 25000,
      'salaryPeriod': 'MONTHLY',
      'qualificationLabel': '12th',
      'qualificationRequired': true,
      'minimumMarksBps': 7250,
      'experienceMin': 0,
      'specializationLabels': ['Family', 'Company'],
      'requiredSkills': ['Navigation', 'Vehicle care', 'Navigation', '', null],
      'workSchedules': ['DAY', 'NIGHT'],
      'drivingPreferences': ['local'],
      'salaryNegotiable': false,
      'joiningDate': 'IMMEDIATE',
    });
    await _show(tester, job);
    for (final label in [
      'Job Details',
      'Car Driver',
      'Example Transport',
      'Verified',
      'Full Time',
      '2 Vacancies',
      'Employer Requirements',
      'Qualifications & Skills',
      'Qualification',
      '12th',
      'Minimum Marks',
      '72.5%',
      'Minimum Experience',
      '0 Years',
      'Family, Company',
      'Skills Required',
      'Navigation',
      'Vehicle care',
      'Preferred Location',
      'Local',
      'Work Schedule',
      'Day Time Job',
      'Night Time Job',
      'Pay & Availability',
      'Expected Pay',
      'Salary Negotiable',
      'No',
      'Available to Join',
      'Immediately',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Tiruvalla, Kerala'), findsNWidgets(2));
    expect(find.text('₹15,000 – ₹25,000 per month'), findsNWidgets(2));
    for (final label in [
      'Shift-Based Job',
      'Travel distance',
      '25.0 km',
      'Head office',
      'Candidate position',
      'Private candidate information',
      'null'
    ]) {
      expect(find.textContaining(label), findsNothing);
      expect(job.shareSummary, isNot(contains(label)));
    }
    expect(job.shareSummary, contains('Example Transport'));
    expect(find.text('Interested').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'missing optional fields do not create sections or inferred requirements',
      (tester) async {
    await _show(
        tester,
        _post({
          'employer': {'name': 'Individual employer'},
          'description': '   ',
          'requiredSkills': [],
          'noticePeriod': 'IMMEDIATE',
          'availableOn': '2027-01-03',
          'preferredLocations': ['Candidate location'],
        }));
    expect(find.text('Individual employer'), findsOneWidget);
    for (final label in [
      'Verified',
      'Unverified',
      '1 Vacancy',
      'Full Time',
      'Fresher',
      'Onsite',
      'Employer Requirements',
      'Qualifications & Skills',
      'Skills Required',
      'Preferred Location',
      'Candidate location',
      'Work Schedule',
      'Job Description',
      'Pay & Availability',
      'Immediately',
      'Pay not listed'
    ]) {
      expect(find.text(label), findsNothing, reason: label);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'a remote unpaid internship shows the selected course status and joining date',
      (tester) async {
    await _show(
        tester,
        _post({
          'location': 'Remote',
          'workModes': ['REMOTE'],
          'qualificationCourseStatus': 'FINAL_YEAR',
          'minimumMarksBps': 0,
          'salaryNegotiable': false,
          'internshipPay': 'UNPAID',
          'joiningDate': '2027-02-15',
          'workSchedule': 'SHIFT',
        }));
    expect(find.text('Unpaid internship'), findsNWidgets(2));
    expect(find.text('Preferred Location'), findsNothing);
    expect(find.text('Salary Negotiable'), findsNothing);
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('Final Year / Awaiting Results'), findsOneWidget);
    expect(find.text('15 Feb 2027'), findsOneWidget);
    expect(find.text('Shift-Based Job'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [
    const Size(320, 480),
    const Size(768, 1024),
    const Size(1440, 900)
  ]) {
    testWidgets(
        'long employer requirements wrap and Interested stays visible at $size',
        (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final job = _post({
        'title': 'Electrical Installation and Maintenance Technician',
        'location': 'A very long locality name, Thiruvananthapuram, Kerala',
        'businessName': 'Central District Electrical Service and Repair',
        'businessVerified': true,
        'openings': 1,
        'jobType': 'Part Time',
        'requiredSkills': [
          'Installation, maintenance and repair of power systems'
        ],
        'experienceMin': 1,
        'workSchedules': ['DAY', 'SHIFT', 'NIGHT'],
        'salaryMax': 125000,
        'salaryPeriod': 'YEARLY',
        'salaryNegotiable': true,
        'joiningDate': '2027-05-20',
      });
      await _show(tester, job, scale: 1.4);
      expect(tester.takeException(), isNull);
      expect(find.text('Up to ₹1,25,000 per year'), findsNWidgets(2));
      expect(find.text('1 Year'), findsOneWidget);
      expect(find.text('Interested').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('20 May 2027'));
      await tester.pumpAndSettle();
      expect(find.text('20 May 2027').hitTestable(), findsOneWidget);
      expect(find.text('Interested').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
