import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/hiring_offers_screen.dart';
import 'package:gixbee/features/jobs/hiring_progress_screen.dart';
import 'package:gixbee/features/jobs/matched_job_detail_screen.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/shared/models/job_post.dart';

class _Offers extends MatchingRepository {
  _Offers() : super(Dio());

  final actions = <String>[];
  bool isEmployer = false;
  final offer = <String, dynamic>{
    'id': 'interest',
    'requestId': 'request',
    'businessName': 'Example Co',
    'jobType': 'Electrician',
    'location': 'Kollam',
    'response': 'PENDING',
    'decision': 'PENDING',
    'open': true,
  };

  @override
  Future<Map<String, dynamic>> catalog() async => {};

  @override
  Future<List<Map<String, dynamic>>> listOffers() async => [offer];

  @override
  Future<JobPost> getLiveOffer(String requestId) async {
    expect(requestId, offer['requestId']);
    return JobPost.fromJson({
      ...offer,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'title': offer['jobType'],
      'matchedProfileId': 'profile',
      'matchedProfileName': 'Electrician',
    });
  }

  @override
  Future<List<Map<String, dynamic>>> listPreferences() async => [];

  @override
  Future<Map<String, dynamic>> respondToOffer(String requestId,
      {required bool interested}) async {
    actions.add('$requestId-$interested');
    offer.addAll({
      'response': 'INTERESTED',
      'open': false,
      'jobChatId': 'interest',
      'canChat': true,
      'revision': 5,
      'contactRequested': true,
    });
    return {};
  }

  @override
  Future<Map<String, dynamic>> applicationProgress(String interestId) async => {
        'interestId': interestId,
        'jobChatId': interestId,
        'jobType': 'Electrician',
        'businessName': 'Example Co',
        'candidateName': 'Applicant',
        'isEmployer': isEmployer,
        'canChat': true,
        'revision': 5,
        'response': 'INTERESTED',
        'decision': 'PENDING',
        'progress': {'stage': 'CHATTING'},
        'contactRequested': true,
        'contactShared': false,
        // A stale response must not be sufficient to reveal either number.
        'businessPhone': '9999999999',
        'candidatePhone': '8888888888',
      };

  @override
  Future<void> updateApplication(
      String interestId, String action, Map<String, dynamic> body) async {
    if (action == 'share-contact') expect(body, {'revision': 5});
    actions.add('$interestId-$action');
  }
}

void main() {
  Future<void> open(WidgetTester tester, _Offers repo) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [matchingRepositoryProvider.overrideWithValue(repo)],
      child: const MaterialApp(home: Scaffold(body: HiringOffersScreen())),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('a Smart Hiring alert opens the exact job before sharing',
      (tester) async {
    final repo = _Offers();
    await open(tester, repo);
    await press(tester, 'View job');
    expect(find.text('Job Details'), findsOneWidget);
    expect(find.text('Electrician'), findsWidgets);
    expect(find.text('Example Co'), findsOneWidget);
    expect(repo.actions, isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text("I'm Interested"), findsOneWidget);
  });

  testWidgets('Smart Hiring confirms profile and contact separately',
      (tester) async {
    final repo = _Offers();
    await open(tester, repo);
    await press(tester, "I'm Interested");
    expect(find.textContaining('profile with Example Co'), findsOneWidget);
    await press(tester, 'Cancel');
    expect(repo.actions, isEmpty);
    await press(tester, "I'm Interested");
    await press(tester, 'Share profile');
    expect(repo.actions, ['request-true']);
    await press(tester, 'Share My Contact Number');
    expect(find.textContaining('The employer, Example Co', findRichText: true),
        findsOneWidget);
    await press(tester, 'Cancel');
    expect(repo.actions, ['request-true']);
    await press(tester, 'Share My Contact Number');
    await press(tester, 'Confirm & Share');
    expect(repo.actions, ['request-true', 'interest-share-contact']);
  });

  for (final employer in [false, true]) {
    testWidgets('progress protects both numbers with isEmployer=$employer',
        (tester) async {
      final repo = _Offers()..isEmployer = employer;
      await tester.pumpWidget(ProviderScope(
        overrides: [matchingRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(
            home: HiringProgressScreen(interestId: 'interest')),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('9999999999'), findsNothing);
      expect(find.textContaining('8888888888'), findsNothing);
      if (employer) {
        expect(find.text('Share My Contact Number'), findsNothing);
        expect(find.text('Contact requested'), findsOneWidget);
        expect(repo.actions, isEmpty);
      } else {
        await press(tester, 'Share My Contact Number');
        await press(tester, 'Confirm & Share');
        expect(repo.actions, ['interest-share-contact']);
        await tester.pump(const Duration(seconds: 5));
      }
    });
  }

  testWidgets('A board invitation cannot start a chat before applying',
      (tester) async {
    final repo = _Offers();
    repo.offer.addAll({
      'boardInvite': true,
      'jobId': 'job',
      'requestId': null,
      'response': null,
      'invited': true,
    });
    await open(tester, repo);
    expect(find.text('View job'), findsOneWidget);
    expect(find.text('Open chat'), findsNothing);
    expect(find.text("I'm Interested"), findsNothing);
    expect(repo.actions, isEmpty);
  });

  testWidgets(
      'an applied board invite uses board status and cannot be submitted again',
      (tester) async {
    final repo = _Offers();
    repo.offer.addAll({
      'boardInvite': true,
      'jobId': 'job',
      'requestId': null,
      'response': 'INTERESTED',
      'decision': 'SHORTLISTED',
      'applicationStatus': 'INTERVIEW',
      'applicationId': 'board-application',
      'open': false,
    });
    await open(tester, repo);
    await press(tester, 'Interested');
    expect(find.text('Shortlisted'), findsOneWidget);
    expect(find.text('View job'), findsNothing);
    expect(find.text('Open chat'), findsNothing);
    expect(find.text('Application progress'), findsNothing);
    expect(find.text("I'm Interested"), findsNothing);
    expect(repo.actions, isEmpty);
  });

  testWidgets('A seeker sees the employer and the published requirements',
      (tester) async {
    final now = DateTime.utc(2026, 12, 19);
    final job = JobPost.fromJson({
      'id': 'job',
      'createdAt': now.toIso8601String(),
      'title': 'Electrician',
      'businessName': 'Example Co',
      'businessVerified': true,
      'location': 'Kollam',
      'salaryMin': 25000,
      'qualificationLabel': 'Diploma',
      'qualificationRequired': true,
      'openings': 4,
      'experience': '1 year',
      'matchedProfileId': 'one',
    });
    await tester.pumpWidget(MaterialApp(
      home: ProviderScope(child: MatchedJobDetailScreen(job: job, now: () => now)),
    ));
    for (final label in [
      'Example Co',
      'Electrician',
      'Kollam',
      '4 Vacancies',
      'Qualifications & Skills',
      'Qualification',
      'Diploma',
      'Minimum Experience',
      '1 year',
      'Interested'
    ]) {
      expect(find.text(label), findsWidgets);
    }
    expect(find.text('₹25,000'), findsNWidgets(2));
    expect(find.text('Salary Negotiable'), findsNothing);
    expect(find.text('Available to Join'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
