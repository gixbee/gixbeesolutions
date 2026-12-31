import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/application_tracker_screen.dart';
import 'package:gixbee/repositories/hiring_repository.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/shared/models/job_post.dart';
import 'package:gixbee/shared/widgets/gx_skeleton.dart';

class _Hiring extends HiringRepository {
  _Hiring(this.load, this.withdraw) : super(Dio());

  final Future<List<JobApplication>> Function() load;
  final void Function(String)? withdraw;

  @override
  Future<List<JobApplication>> getMyApplications() => load();

  @override
  Future<void> withdrawApplication(String applicationId) async {
    withdraw!(applicationId);
  }
}

JobApplication _app(
  String position,
  DateTime submitted, {
  String status = 'APPLIED',
  String? candidateStatus,
}) =>
    JobApplication.fromJson({
      'id': position,
      'createdAt': submitted.toUtc().toIso8601String(),
      'status': status,
      if (candidateStatus != null) 'candidateStatus': candidateStatus,
      'contactShared': true,
      'applicant': {'id': 'candidate', 'phoneNumber': '9000000001'},
      'jobPost': {
        'id': 'job-$position',
        'title': 'Original posting title',
        'matchedPosition': position,
        'createdAt': submitted
            .subtract(const Duration(days: 1))
            .toUtc()
            .toIso8601String(),
        'salaryMin': 100000,
        'salaryMax': 220000,
        'salaryPeriod': 'MONTHLY',
        'businessName': 'GreenBuild',
        'businessCategory': 'Construction',
        'businessDescription': 'We build homes across Kerala.',
        'businessLocation': 'Kollam, Kerala',
        'location': 'Job site',
        'employer': {'fullName': 'Private owner', 'phoneNumber': '9000000002'},
      },
    });

Future<void> _open(
  WidgetTester tester,
  Future<List<JobApplication>> Function() load, {
  MatchingRepository? matching,
  String? focus,
  void Function(String)? withdraw,
  DateTime Function()? now,
  double width = 390,
  double height = 880,
  double scale = 1,
}) async {
  await tester.binding.setSurfaceSize(Size(width, height));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      hiringRepositoryProvider.overrideWithValue(_Hiring(load, withdraw)),
      if (matching != null)
        matchingRepositoryProvider.overrideWithValue(matching),
    ],
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: ApplicationTrackerScreen(
          focusApplicationId: focus,
          now: now ?? () => DateTime(2026, 12, 28, 17),
        ),
      ),
    ),
  ));
  await tester.pump();
}

void _expectCounts(WidgetTester tester, int recent, int old) {
  for (final entry
      in {'All': recent + old, 'Recent': recent, 'Old': old}.entries) {
    final key = ValueKey('${entry.key}-count');
    expect(tester.widget<Text>(find.byKey(key)).data,
        '${entry.key} (${entry.value})');
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  final action = find.text(text).first;
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

Future<void> _pickDate(WidgetTester tester, String label, DateTime day) async {
  await _tap(tester, label);
  final dialog = find.byType(DatePickerDialog);
  expect(dialog, findsOneWidget);
  Navigator.of(tester.element(dialog)).pop(day);
  await tester.pumpAndSettle();
}

Future<void> _filter(WidgetTester tester, String label) async {
  await _tap(tester, 'Filter by Date');
  await _tap(tester, label);
  await _tap(tester, 'Apply Filter');
}

void main() {
  final today = DateTime(2026, 12, 28);
  final yesterday = DateUtils.addDaysToDate(today, -1);
  final sharedAt = DateTime(2026, 12, 28, 16, 39).toUtc().toIso8601String();
  const banner = 'Contact Number Shared';

  JobApplication contactCard(String id,
          {bool pending = false,
          bool shared = false,
          bool board = false,
          String? timestamp}) =>
      JobApplication.fromJson({
        'id': id,
        'createdAt': today.toUtc().toIso8601String(),
        'status': 'APPLIED',
        'canChat': true,
        'jobChatId': id,
        'contactRequested': pending,
        'contactShared': shared,
        'contactSharedAt': timestamp,
        'revision': shared ? 4 : 3,
        'jobPost': {
          'id': 'job-$id',
          'title': 'Car Driver',
          'businessName': 'GreenBuild',
          'employerId': 'owner',
          'location': 'Kollam, Kerala',
          'salaryMin': 15000,
          'salaryMax': 25000,
          'salaryPeriod': 'MONTHLY',
          if (!board) 'requestId': 'request-$id',
        },
      });

  final receipt = {
    'interestId': 'app1',
    'employerId': 'owner',
    'revision': 4,
    'contactShared': true,
    'contactRequested': false,
    'contactSharedAt': sharedAt,
  };

  test('confirmation requires the matching employer, application and grant',
      () {
    final pending = contactCard('app1', pending: true);
    for (final invalid in [
      {'employerId': 'someone-else'},
      {'interestId': 'app2'},
      {'revision': 3},
      {'contactShared': false},
      {'contactRequested': true},
      {'contactDeclined': true},
      {'contactSharedAt': 'not a date'},
      {'contactSharedAt': null},
    ]) {
      expect(pending.confirmContactShare({...receipt, ...invalid}), isNull);
    }
    final shared = pending.confirmContactShare(receipt)!;
    expect(shared.contactSharedAt, DateTime.parse(sharedAt));
    expect(shared.contactRequested, isFalse);
    expect(shared.confirmContactShare(receipt), isNull);
  });

  testWidgets('only a successful grant updates the exact card before reload',
      (tester) async {
    final dio = Dio();
    addTearDown(dio.close);
    final post = Completer<void>();
    final reload = Completer<List<JobApplication>>();
    final calls = <RequestOptions>[];
    dio.interceptors
        .add(InterceptorsWrapper(onRequest: (options, handler) async {
      calls.add(options);
      await post.future;
      handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: receipt));
    }));
    var reads = 0;
    final pending = contactCard('app1', pending: true);
    final other = contactCard('app2');
    final saved = [
      contactCard('app1', shared: true, timestamp: sharedAt),
      other
    ];
    await _open(tester, () async {
      if (++reads == 1) return [pending, other];
      return reload.future;
    }, matching: MatchingRepository(dio), height: 1150);
    await tester.pumpAndSettle();
    expect(find.text(banner), findsNothing);
    await _tap(tester, 'Share My Contact Number');
    final confirm = find.widgetWithText(FilledButton, 'Confirm & Share');
    final repeat = tester.widget<FilledButton>(confirm).onPressed!;
    await tester.tap(confirm);
    // Simulate a second activation queued before the closing animation.
    repeat();
    await tester.pumpAndSettle();
    expect(calls.single.path,
        '/hiring/match/interests/app1/progress/share-contact');
    expect(calls.single.data, {'revision': 3});
    expect(find.text(banner), findsNothing);
    post.complete();
    await tester.pumpAndSettle();
    expect(reads, 2);
    final first = find.byKey(const ValueKey('app1'));
    final label = find.descendant(of: first, matching: find.text(banner));
    expect(label, findsOneWidget);
    expect(find.text(banner), findsOneWidget);
    expect(find.text('Dec 28, 4:39 PM'), findsOneWidget);
    expect(find.text('Share My Contact Number'), findsNothing);
    expect(find.text('Under Review'), findsNWidgets(2));
    expect(
        tester.getTopLeft(label).dy,
        greaterThan(
            tester.getBottomLeft(find.text('Kollam, Kerala').first).dy));
    expect(tester.getBottomLeft(label).dy,
        lessThan(tester.getTopLeft(find.text('Open Chat').first).dy));
    reload.complete(saved);
    await tester.pumpAndSettle();
    _expectCounts(tester, 2, 0);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, () async => saved);
    await tester.pumpAndSettle();
    await _tap(tester, 'Recent (2)');
    expect(find.text(banner), findsOneWidget);
    expect(find.text('Dec 28, 4:39 PM'), findsOneWidget);
    expect(calls, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  },
      variant:
          TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets('a failed share keeps the request pending with no banner',
      (tester) async {
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) =>
            handler.reject(DioException(requestOptions: options))));
    await _open(tester, () async => [contactCard('app1', pending: true)],
        matching: MatchingRepository(dio));
    await tester.pumpAndSettle();
    await _tap(tester, 'Share My Contact Number');
    await _tap(tester, 'Confirm & Share');
    expect(find.text(banner), findsNothing);
    expect(find.text('Share My Contact Number'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('board shares wrap on narrow cards and private rows stay hidden',
      (tester) async {
    await _open(
        tester,
        () async => [
              contactCard('board',
                  shared: true, timestamp: sharedAt, board: true),
              contactCard('declined', timestamp: sharedAt),
              contactCard('legacy', shared: true),
            ],
        width: 320,
        height: 1900,
        scale: 1.4);
    await tester.pumpAndSettle();
    expect(find.text('Open Chat'), findsNWidgets(3));
    expect(find.text(banner), findsOneWidget);
    expect(find.text('Dec 28, 4:39 PM'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('legacy invitation stages resolve without changing employer statuses',
      () {
    const stages = {
      'CHATTING': 'Under Review',
      'INTERVIEW_PROPOSED': 'Shortlisted',
      'HIRED': 'Shortlisted',
      'NOT_SELECTED': 'Rejected',
    };
    for (final entry in stages.entries) {
      final app = JobApplication.fromJson({
        'id': 'interest',
        'status': 'APPLIED',
        'pipelineStage': entry.key,
      });
      expect(app.candidateStatus.label, entry.value);
      expect(app.status, ApplicationStatus.applied);
    }
  });

  testWidgets('loading, failure, retry and empty state remain distinct',
      (tester) async {
    final pending = Completer<List<JobApplication>>();
    var attempts = 0;
    await _open(
        tester, () => attempts++ == 0 ? pending.future : Future.value([]));
    expect(find.byType(GxSkeleton), findsWidgets);
    pending.completeError(StateError('Offline'));
    await tester.pumpAndSettle();
    expect(find.text('No applications yet'), findsNothing);
    await _tap(tester, 'Retry');
    expect(attempts, 2);
    expect(find.text('No applications yet'), findsOneWidget);
    _expectCounts(tester, 0, 0);
    await _tap(tester, 'Recent (0)');
    expect(find.text('No applications today'), findsOneWidget);
    await _tap(tester, 'Old (0)');
    expect(find.text('No older applications'), findsOneWidget);
  });

  testWidgets(
      'All is the default, Recent starts at midnight and Old ends there',
      (tester) async {
    await _open(
        tester,
        () async => [
              _app('Electrician', today),
              _app('Painter', today.subtract(const Duration(seconds: 1))),
              _app('Plumber', DateTime(2026, 12, 28, 15, 21)),
            ]);
    await tester.pumpAndSettle();
    _expectCounts(tester, 2, 1);
    expect(find.text('Your job applications'), findsOneWidget);
    expect(find.text('Painter'), findsOneWidget);
    await _tap(tester, 'Recent (2)');
    expect(tester.getTopLeft(find.text('Plumber')).dy,
        lessThan(tester.getTopLeft(find.text('Electrician')).dy));
    expect(find.text('Painter'), findsNothing);
    expect(find.text('Dec 28, 3:21 PM'), findsOneWidget);
    expect(find.text('Under Review'), findsNWidgets(2));
    expect(find.text('₹1,00,000 – ₹2,20,000 per month'), findsNWidgets(2));
    expect(find.textContaining('Withdraw'), findsNothing);
    await _tap(tester, 'Old (1)');
    expect(find.text('Electrician'), findsNothing);
    expect(find.text('Painter'), findsOneWidget);
    expect(find.text('Dec 27, 11:59 PM'), findsOneWidget);
    await _tap(tester, 'All (3)');
    expect(find.text('Electrician'), findsOneWidget);
    expect(find.text('Painter'), findsOneWidget);
  });

  testWidgets('Old excludes expired submissions and orders the rest by date',
      (tester) async {
    await _open(
        tester,
        () async => [
              _app('Expired', DateUtils.addDaysToDate(today, -95)),
              _app('Older', DateUtils.addDaysToDate(today, -87)),
              _app('Newest', yesterday),
            ]);
    await tester.pumpAndSettle();
    _expectCounts(tester, 0, 2);
    await _tap(tester, 'Old (2)');
    expect(find.text('Expired'), findsNothing);
    expect(tester.getTopLeft(find.text('Newest')).dy,
        lessThan(tester.getTopLeft(find.text('Older')).dy));
  });

  testWidgets('three calendar months clamp to February and expire in place',
      (tester) async {
    var now = DateTime.utc(2027, 2, 28, 10);
    await _open(
        tester,
        () async => [
              _app('Expired', DateTime.utc(2026, 11, 30, 9, 59)),
              _app('At cutoff', DateTime.utc(2026, 11, 30, 10)),
              _app('Still visible', DateTime.utc(2026, 11, 30, 10, 1)),
            ],
        now: () => now);
    await tester.pumpAndSettle();
    _expectCounts(tester, 0, 1);
    await _tap(tester, 'Old (1)');
    expect(find.text('Still visible'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    _expectCounts(tester, 0, 0);
    expect(find.text('Still visible'), findsNothing);
  });

  testWidgets('date presets count local calendar days including today',
      (tester) async {
    await _open(
        tester,
        () async => [
              for (final days in [0, 6, 7, 29, 30])
                _app('Job $days', DateUtils.addDaysToDate(today, -days),
                    candidateStatus: switch (days) {
                      0 => 'UNDER_REVIEW',
                      6 => 'SHORTLISTED',
                      _ => 'REJECTED',
                    }),
            ]);
    await tester.pumpAndSettle();
    _expectCounts(tester, 1, 4);
    await _tap(tester, 'Old (4)');
    expect(find.text('Job 0'), findsNothing);
    await _filter(tester, 'Today');
    _expectCounts(tester, 1, 0);
    expect(find.text('Under Review'), findsOneWidget);
    expect(find.text('Job 6'), findsNothing);
    await _filter(tester, 'Last 7 Days');
    _expectCounts(tester, 1, 1);
    expect(find.text('Job 6'), findsOneWidget);
    expect(find.text('Shortlisted'), findsOneWidget);
    expect(find.textContaining('You have been shortlisted!'), findsOneWidget);
    expect(find.text('Job 7'), findsNothing);
    await _filter(tester, 'Last 30 Days');
    _expectCounts(tester, 1, 3);
    expect(find.text('Job 7'), findsOneWidget);
    expect(find.text('Rejected'), findsWidgets);
    expect(
        find.textContaining('Your application was not selected for this job.'),
        findsWidgets);
    await _filter(tester, 'All Applications');
    _expectCounts(tester, 1, 4);
  });

  testWidgets('custom range is inclusive, applied explicitly and resettable',
      (tester) async {
    await _open(
        tester,
        () async => [
              _app('Electrician', today),
              _app('Painter', today.subtract(const Duration(seconds: 1))),
              _app('Builder', yesterday),
              _app('Plumber', DateUtils.addDaysToDate(today, -2)),
            ]);
    await tester.pumpAndSettle();
    expect(find.text('From Date'), findsNothing);
    await _tap(tester, 'Recent (1)');
    await _tap(tester, 'Filter by Date');
    await _tap(tester, 'Custom Date Range');
    await _pickDate(tester, 'From Date', yesterday);
    final apply = find.widgetWithText(FilledButton, 'Apply Filter');
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await _pickDate(tester, 'To Date', yesterday);
    expect(tester.widget<FilledButton>(apply).onPressed, isNotNull);
    _expectCounts(tester, 1, 3);
    await _tap(tester, 'Apply Filter');
    _expectCounts(tester, 0, 2);
    expect(find.text('Electrician'), findsNothing);
    expect(find.text('Painter'), findsOneWidget);
    await _tap(tester, 'Old (2)');
    expect(find.text('Builder'), findsOneWidget);
    expect(find.text('Painter'), findsOneWidget);
    expect(find.text('Plumber'), findsNothing);
    await _tap(tester, 'Filter by Date');
    await _tap(tester, 'Today');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    _expectCounts(tester, 0, 2);
    await _tap(tester, 'Filter by Date');
    await _tap(tester, 'Reset');
    _expectCounts(tester, 1, 3);
    expect(find.text('Plumber'), findsOneWidget);
    expect(find.text('To Date'), findsNothing);
  });

  testWidgets('Today and tab counts follow local midnight while open',
      (tester) async {
    var now = DateTime(2026, 12, 28, 23, 59);
    await _open(tester, () async => [_app('Painter', today)], now: () => now);
    await tester.pumpAndSettle();
    await _filter(tester, 'Today');
    _expectCounts(tester, 1, 0);
    now = DateUtils.addDaysToDate(today, 1);
    await tester.pump(const Duration(minutes: 1));
    _expectCounts(tester, 0, 0);
    expect(find.text('No applications match these dates'), findsOneWidget);
    await _filter(tester, 'All Applications');
    _expectCounts(tester, 0, 1);
    expect(find.text('Painter'), findsOneWidget);
  });

  testWidgets('legacy status values never add a fourth candidate status',
      (tester) async {
    await _open(
        tester,
        () async => [
              _app('Carpenter', today, status: 'SELECTED'),
              _app('Driver', yesterday, status: 'NO_SHOW'),
            ]);
    await tester.pumpAndSettle();
    _expectCounts(tester, 1, 1);
    expect(find.text('Shortlisted'), findsOneWidget);
    expect(find.text('Rejected'), findsOneWidget);
    expect(find.text('Selected'), findsNothing);
    expect(find.text('Hired'), findsNothing);
    expect(find.text('Closed'), findsNothing);
  });

  testWidgets('company sheet contains only public details on a narrow device',
      (tester) async {
    const title = 'Control & Automation Engineer';
    await _open(tester, () async => [_app(title, today, status: 'INTERVIEW')],
        width: 320, height: 480, scale: 1.4);
    await tester.pumpAndSettle();
    await _filter(tester, 'Last 7 Days');
    await tester.ensureVisible(find.text(title));
    await tester.pumpAndSettle();
    expect(find.text('GreenBuild'), findsOneWidget);
    expect(find.text('Job site'), findsOneWidget);
    expect(find.text('Shortlisted'), findsOneWidget);
    await _tap(tester, title);
    expect(find.textContaining('Construction'), findsOneWidget);
    expect(
        find.textContaining('We build homes across Kerala.'), findsOneWidget);
    expect(find.textContaining('Kollam, Kerala'), findsWidgets);
    expect(find.textContaining('900000000'), findsNothing);
    expect(find.textContaining('Private owner'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an application link focuses the card and details require a tap',
      (tester) async {
    final withdrawn = <String>[];
    await _open(tester, () async => [_app('Painter', yesterday)],
        focus: 'Painter', withdraw: withdrawn.add);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('application-Painter')), findsOneWidget);
    expect(find.text('All (1)'), findsOneWidget);
    expect(find.text('Withdraw application'), findsNothing);
    await _tap(tester, 'Painter');
    expect(
        find.textContaining('We build homes across Kerala.'), findsOneWidget);
    expect(find.text('Painter'), findsOneWidget);
    await _tap(tester, 'Withdraw application');
    await _tap(tester, 'Cancel');
    expect(withdrawn, isEmpty);
    expect(find.text('Painter'), findsOneWidget);
  });

  testWidgets('a missing target never selects another application',
      (tester) async {
    await _open(tester, () async => [_app('Painter', yesterday)],
        focus: 'missing');
    await tester.pumpAndSettle();
    expect(
        find.text('This application is no longer available.'), findsOneWidget);
    expect(find.byKey(const ValueKey('application-Painter')), findsNothing);
    expect(find.text('Painter'), findsOneWidget);
  });
}
