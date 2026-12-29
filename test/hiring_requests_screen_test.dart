import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/hiring_requests_screen.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/theme.dart';

typedef _Rows = List<Map<String, dynamic>>;

class _Hiring extends MatchingRepository {
  _Hiring(this.load) : super(Dio());
  final _Rows Function() load;
  final ids = <String?>[];

  @override
  Future<_Rows> listRequests({String? businessId}) async {
    ids.add(businessId);
    return load();
  }
}

final _now = DateTime(2026, 12, 29, 16, 9);

Map<String, dynamic> _row(String id, DateTime date,
    {bool active = false, String title = 'Electrical Engineer'}) {
  final deadline =
      date.add(const Duration(hours: 24)).toUtc().toIso8601String();
  return {
    'id': id,
    'jobType': title,
    'createdAt': date.toUtc().toIso8601String(),
    'deadlineAt': deadline,
    'status': active ? 'COLLECTING' : 'DELIVERED',
    'collectionStatus': active ? 'COLLECTING' : 'COINS_RETURNED',
    'interestedCount': 3,
    'targetInterested': 5,
    'hiringCoinsReserved': 40,
    'workModes': ['ONSITE'],
    'hiringTerms': {
      'workSchedules': active ? ['DAY'] : ['DAY', 'SHIFT', 'NIGHT']
    },
    if (!active) ...{
      'completedAt': deadline,
      'hiringCoinsUsed': 24,
      'hiringCoinsReturned': 16,
    }
  };
}

Future<void> _open(WidgetTester tester, _Hiring api,
    {DateTime Function()? now,
    Size size = const Size(390, 890),
    double scale = 1}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [matchingRepositoryProvider.overrideWithValue(api)],
    child: MaterialApp(
      theme: GixbeeTheme.lightTheme(null),
      home: MediaQuery(
        data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
        child:
            HiringRequestsScreen(businessId: 'shop-1', now: now ?? () => _now),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  final button = find.text(text).first;
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('same position requests remain separate across counted tabs',
      (tester) async {
    final api = _Hiring(() => [
          _row('active', _now.subtract(const Duration(hours: 15, minutes: 48)),
              active: true),
          _row('done', _now.subtract(const Duration(days: 1, minutes: 48))),
        ]);
    await _open(tester, api);
    expect(api.ids, ['shop-1']);
    expect(find.text('Electrical Engineer'), findsNWidgets(2));
    expect(find.text('All (2)'), findsOneWidget);
    expect(find.text('COLLECTING'), findsOneWidget);
    expect(find.text('Collection ends in: 8 hours 12 minutes'), findsOneWidget);
    expect(find.text('(by 30 Dec, 12:21 AM)'), findsOneWidget);
    expect(find.text('Coins Reserved'), findsOneWidget);
    expect(find.text('40'), findsOneWidget);
    expect(find.text('COINS RETURNED'), findsOneWidget);
    expect(
        find.text('Collection completed on: 29 Dec, 3:21 PM'), findsOneWidget);
    for (final label in [
      '24',
      '16',
      'Coins Used',
      'Coins Returned',
      'Shift-Based Job',
      'Night Time Job'
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    await _tap(tester, 'Recent (1)');
    expect(find.byKey(const ValueKey('active')), findsOneWidget);
    expect(find.byKey(const ValueKey('done')), findsNothing);
    await _tap(tester, 'Old (1)');
    expect(find.byKey(const ValueKey('done')), findsOneWidget);
    expect(find.byKey(const ValueKey('active')), findsNothing);
    expect(api.ids, hasLength(1));
  });

  testWidgets('calendar and inline date filters include endpoints and reset',
      (tester) async {
    final api = _Hiring(() => [
          for (final age in [0, 6, 7, 29, 30, 130])
            _row('id-$age', _now.subtract(Duration(days: age)),
                active: age == 0),
        ]);
    await _open(tester, api);
    for (final (name, count) in [
      ('Today', 1),
      ('Last 7 Days', 2),
      ('Last 30 Days', 4),
      ('All Applications', 6)
    ]) {
      await tester.tap(find.byTooltip('Filter by Date'));
      await tester.pumpAndSettle();
      await _tap(tester, name);
      await _tap(tester, 'Apply Filter');
      expect(find.text('All ($count)'), findsOneWidget);
    }
    await _tap(tester, 'Filter by Date');
    await _tap(tester, 'Custom Date Range');
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Apply Filter'))
            .onPressed,
        isNull);
    for (final (field, age) in [('From Date', 130), ('To Date', 30)]) {
      await _tap(tester, field);
      final date = DateUtils.dateOnly(_now.subtract(Duration(days: age)));
      final picker = find.byType(DatePickerDialog);
      expect(tester.widget<DatePickerDialog>(picker).firstDate.isAfter(date),
          isFalse);
      Navigator.of(tester.element(picker)).pop(date);
      await tester.pumpAndSettle();
    }
    await _tap(tester, 'Apply Filter');
    expect(find.text('All (2)'), findsOneWidget);
    expect(find.text('Recent (0)'), findsOneWidget);
    expect(find.text('Old (2)'), findsOneWidget);
    await tester.tap(find.byTooltip('Filter by Date'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Reset');
    expect(find.text('All (6)'), findsOneWidget);
    expect(find.text('Filter by Date'), findsOneWidget);
  });

  testWidgets(
      'midnight reclassifies and exact deadline fetches final server totals',
      (tester) async {
    var time = DateTime(2026, 12, 29, 23, 59);
    final cutoff = time.add(const Duration(minutes: 2));
    final start = cutoff.subtract(const Duration(hours: 24));
    final api =
        _Hiring(() => [_row('job', start, active: time.isBefore(cutoff))]);
    await _open(tester, api, now: () => time);
    expect(find.text('Recent (1)'), findsOneWidget);
    expect(find.text('Collection ends in: 2 minutes'), findsOneWidget);
    time = time.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('Old (1)'), findsOneWidget);
    expect(find.text('Collection ends in: 1 minute'), findsOneWidget);
    expect(api.ids, hasLength(1));
    time = cutoff;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(api.ids, hasLength(2));
    expect(find.text('COINS RETURNED'), findsOneWidget);
    expect(find.text('16'), findsOneWidget);
    expect(find.text('COLLECTING'), findsNothing);
  });

  testWidgets('a full request settles independently at its own deadline',
      (tester) async {
    var time = _now;
    final first = time.add(const Duration(minutes: 1));
    final second = time.add(const Duration(minutes: 2));
    final api = _Hiring(() => [
          {
            ..._row('one', first.subtract(const Duration(hours: 24)),
                active: time.isBefore(first)),
            'interestedCount': 5,
            if (!time.isBefore(first)) ...{
              'hiringCoinsUsed': 40,
              'hiringCoinsReturned': 0
            },
          },
          _row('two', second.subtract(const Duration(hours: 24)),
              active: time.isBefore(second)),
        ]);
    await _open(tester, api, now: () => time);
    expect(find.text('COLLECTING'), findsNWidgets(2));
    time = first;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('COINS RETURNED'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    expect(find.text('Collection ends in: 1 minute'), findsOneWidget);
    time = second;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('COINS RETURNED'), findsNWidgets(2));
    expect(find.text('16'), findsOneWidget);
    expect(api.ids, hasLength(3));
  });

  testWidgets('retry, empty state and incoming request refresh',
      (tester) async {
    var attempts = 0;
    final api = _Hiring(() => switch (++attempts) {
          1 => throw StateError('offline'),
          2 => [],
          _ => [_row('new', _now, active: true)],
        });
    await _open(tester, api);
    await _tap(tester, 'Retry');
    expect(find.text('No hiring requests'), findsOneWidget);
    ProviderScope.containerOf(tester.element(find.byType(HiringRequestsScreen)),
            listen: false)
        .invalidate(hiringRequestsProvider);
    await tester.pumpAndSettle();
    expect(find.text('COLLECTING'), findsOneWidget);
  });

  testWidgets('small and wide screens wrap long titles and schedule labels',
      (tester) async {
    final api = _Hiring(() => [
          _row('long', _now.subtract(const Duration(days: 2)),
              title: 'Senior electrical engineer and site supervisor')
        ]);
    await _open(tester, api, size: const Size(320, 900), scale: 1.5);
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(const Size(1100, 1000));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Coins Returned'), findsOneWidget);
  });
}
