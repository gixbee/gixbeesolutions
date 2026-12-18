import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/application_tracker_screen.dart';
import 'package:gixbee/repositories/hiring_repository.dart';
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

JobApplication _app(String position, DateTime submitted, {int openings = 1}) =>
    JobApplication.fromJson({
      'id': position,
      'createdAt': submitted.toUtc().toIso8601String(),
      'status': 'INTERVIEW',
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
        'openings': openings,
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
  String? focus,
  void Function(String)? withdraw,
  DateTime Function() now = DateTime.now,
  double width = 390,
  double scale = 1,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 880));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      hiringRepositoryProvider.overrideWithValue(_Hiring(load, withdraw))
    ],
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
          body: ApplicationTrackerScreen(focusApplicationId: focus, now: now)),
    ),
  ));
  await tester.pump();
}

void _expectCounts(WidgetTester tester, int recent, int old) {
  for (final entry in {'Recent': recent, 'Old': old}.entries) {
    final key = ValueKey('${entry.key}-count');
    expect(tester.widget<Text>(find.byKey(key)).data, entry.value.toString());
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

void main() {
  late DateTime today;
  late DateTime yesterday;
  setUp(() {
    today = DateUtils.dateOnly(DateTime.now());
    yesterday = DateUtils.addDaysToDate(today, -1);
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
    expect(find.text('No applications today'), findsNothing);
    await _tap(tester, 'Retry');
    expect(attempts, 2);
    expect(find.text('No applications today'), findsOneWidget);
    _expectCounts(tester, 0, 0);
  });

  testWidgets('Recent uses the local day, newest first, with no status tracker',
      (tester) async {
    await _open(
        tester,
        () async => [
              _app('Electrician', today),
              _app('Painter', today.subtract(const Duration(seconds: 1))),
              _app('Plumber', today.add(const Duration(minutes: 15)),
                  openings: 10),
            ]);
    await tester.pumpAndSettle();
    _expectCounts(tester, 2, 1);
    expect(tester.getTopLeft(find.text('Plumber')).dy,
        lessThan(tester.getTopLeft(find.text('Electrician')).dy));
    expect(find.text('Painter'), findsNothing);
    expect(find.text('Hiring 10 Employees'), findsOneWidget);
    expect(find.text('Hiring 1 Employee'), findsOneWidget);
    expect(find.textContaining('Applied'), findsNWidgets(2));
    expect(find.text('Interview'), findsNothing);
    expect(find.textContaining('Withdraw'), findsNothing);
    await _tap(tester, 'Old');
    expect(find.text('Electrician'), findsNothing);
    expect(find.text('Painter'), findsOneWidget);
    expect(find.textContaining('Yesterday'), findsWidgets);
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
    await _tap(tester, 'Old');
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
    await _tap(tester, 'Old');
    expect(find.text('Still visible'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    _expectCounts(tester, 0, 0);
    expect(find.text('Still visible'), findsNothing);
  });

  testWidgets('inclusive date bounds affect both tabs until cleared',
      (tester) async {
    await _open(
        tester,
        () async => [
              _app('Electrician', today),
              _app('Painter', yesterday.add(const Duration(hours: 14))),
              _app('Plumber', DateUtils.addDaysToDate(today, -2)),
            ]);
    await tester.pumpAndSettle();
    expect(find.text('From Date'), findsNothing);
    await _tap(tester, 'Filter by Date');
    await _pickDate(tester, 'From Date', yesterday);
    _expectCounts(tester, 1, 1);
    await _pickDate(tester, 'To Date', yesterday);
    _expectCounts(tester, 0, 1);
    expect(find.text('Electrician'), findsNothing);
    await _tap(tester, 'Old');
    expect(find.text('Painter'), findsOneWidget);
    expect(find.text('Plumber'), findsNothing);
    await _tap(tester, 'Clear Filter');
    _expectCounts(tester, 1, 2);
    expect(find.text('Plumber'), findsOneWidget);
    await _tap(tester, 'Filter by Date');
    expect(find.text('To Date'), findsNothing);
  });

  testWidgets('company sheet contains only public details on a narrow device',
      (tester) async {
    await _open(tester, () async => [_app('Exterior Painter', today)],
        width: 320, scale: 1.4);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Company Details'), 240);
    expect(find.text('GreenBuild'), findsOneWidget);
    expect(find.text('Kollam, Kerala'), findsOneWidget);
    expect(find.text('Job site'), findsNothing);
    await _tap(tester, 'Company Details');
    expect(find.textContaining('Construction'), findsOneWidget);
    expect(
        find.textContaining('We build homes across Kerala.'), findsOneWidget);
    expect(find.textContaining('Kollam, Kerala'), findsWidgets);
    expect(find.textContaining('900000000'), findsNothing);
    expect(find.textContaining('Private owner'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'an existing application deep link opens the right day and company',
      (tester) async {
    final withdrawn = <String>[];
    await _open(tester, () async => [_app('Painter', yesterday)],
        focus: 'Painter', withdraw: withdrawn.add);
    await tester.pumpAndSettle();
    expect(
        find.textContaining('We build homes across Kerala.'), findsOneWidget);
    expect(find.text('Painter'), findsOneWidget);
    await _tap(tester, 'Withdraw application');
    await _tap(tester, 'Cancel');
    expect(withdrawn, isEmpty);
    expect(find.text('Painter'), findsOneWidget);
  });
}
