import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/recommended_candidates_screen.dart';
import 'package:gixbee/features/jobs/hiring_catalog.dart';
import 'package:gixbee/repositories/hiring_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/shared/models/job_post.dart';

import '../../recording_journey_tracker.dart';

class _FakeHiringRepository extends HiringRepository {
  _FakeHiringRepository() : super(Dio());
  final lookups = <String>[];
  final invites = <(String, String)>[];

  @override
  Future<List<JobPost>> getMyJobs({String? businessId}) async => [
        JobPost.fromJson({'id': 'A', 'title': 'Driver', 'isActive': true}),
        JobPost.fromJson({'id': 'B', 'title': 'Accountant', 'isActive': true}),
      ];

  @override
  Future<List<CandidateMatch>> recommendedCandidates(String jobId) async {
    lookups.add(jobId);
    if (jobId == 'B' && lookups.where((job) => job == 'B').length == 1) {
      throw StateError('Failed to load');
    }
    return [
      CandidateMatch.fromJson({
        'candidateId': jobId == 'A' ? 'driver-A' : 'accountant-B',
        'name': jobId == 'A' ? 'First candidate' : 'Second candidate',
        'expectedSalary': jobId == 'A' ? 1000 : 100,
        'expectedSalaryPeriod': jobId == 'A' ? 'daily' : 'HOURLY',
      }),
    ];
  }

  @override
  Future<void> inviteCandidate(String jobId, String candidateId) async {
    invites.add((jobId, candidateId));
    throw StateError('Simulated invite failure');
  }
}

void main() {
  test('Offers show minimum-only pay and keep the negotiated period', () {
    final offer = <String, dynamic>{
      'salaryMin': 700,
      'salaryPeriod': 'DAILY',
      'salaryNegotiable': true,
    };
    expect(formatOfferSalary(offer), '₹700/day · negotiable');
    offer['salaryMax'] = 0;
    expect(formatOfferSalary(offer), '₹700/day · negotiable');
    offer['salaryMax'] = 1200;
    expect(formatOfferSalary(offer), '₹700–₹1200/day · negotiable');
    expect(formatOfferSalary({'salaryOffered': 25000}), '₹25000/month');
  });

  testWidgets(
      'A failed switch to job B must never allow inviting candidates from job A',
      (tester) async {
    final repo = _FakeHiringRepository();
    final log = RecordingJourneyTracker();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        hiringRepositoryProvider.overrideWithValue(repo),
        journeyTrackerProvider.overrideWithValue(log),
      ],
      child: const MaterialApp(
          home: RecommendedCandidatesScreen(businessId: 'sample')),
    ));
    await tester.pumpAndSettle();
    expect(find.text('First candidate'), findsNothing);
    expect(find.text('Expected ₹1000/day'), findsNothing);
    expect(find.text('Matching candidate'), findsOneWidget);
    expect(find.text('View Profile'), findsNothing);
    final dropdown = find.byType(DropdownButton<String>);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accountant').last);
    await tester.pumpAndSettle();
    expect(repo.lookups, ['A', 'B']);
    expect(tester.widget<DropdownButton<String>>(dropdown).value, 'B');
    expect(find.text('First candidate'), findsNothing);
    expect(find.text('Invite to Apply'), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(repo.lookups, ['A', 'B', 'B']);
    expect(log.calls.every((e) => e.module == 'hire_service'), isTrue);
    expect(log.calls.map((e) => (e.event, e.selection, e.failed)), [
      ('entered', null, false),
      ('search_started', 'A', false),
      ('search_completed', 'A', false),
      ('search_started', 'B', false),
      ('search_failed', 'B', true),
      ('search_started', 'B', false),
      ('search_completed', 'B', false),
    ]);
    expect(find.text('Second candidate'), findsNothing);
    expect(find.text('Expected ₹100/hour'), findsNothing);
    await tester.tap(find.text('Invite to Apply'));
    await tester.pumpAndSettle();
    expect(repo.invites, [('B', 'accountant-B')]);
  });

  test('Legacy matches with missing pay period do not default to monthly', () {
    expect(
        CandidateMatch.fromJson({'expectedSalary': 500}).expectedSalaryPeriod,
        isEmpty);
  });

  test('Job amounts tolerate missing bounds and older zero placeholders', () {
    String? pay(int? min, int? max) => JobPost.fromJson({
          'salaryMin': min,
          'salaryMax': max,
        }).payLabel;

    expect(pay(25000, null), '₹25000');
    expect(pay(25000, 0), '₹25000');
    expect(pay(25000, 25000), '₹25000');
    expect(pay(25000, 30000), '₹25000–₹30000');
    expect(pay(null, 30000), 'Up to ₹30000');
    expect(pay(null, null), isNull);
    expect(pay(0, 0), isNull);
  });
}
