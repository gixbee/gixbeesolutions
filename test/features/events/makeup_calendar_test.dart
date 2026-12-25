import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/makeup_calendar_model.dart';
import 'package:gixbee/features/events/makeup_calendar_screen.dart';
import 'package:gixbee/repositories/events_repository.dart';
import 'package:gixbee/shared/models/business.dart';

final today = makeupToday;
final first = DateTime.utc(today.year, today.month);
final key = makeupDate(first);
const path = '/events/vendor/calendar/studio/makeup';
const catalogue = '/events/catalogues/studio/MAKEUP';

Map<String, dynamic> _booking(String id, String client) => {
      'id': id,
      'title': 'Makeup booking',
      'startAt': first
          .subtract(const Duration(hours: 5, minutes: 30))
          .toIso8601String(),
      'endAt':
          first.add(const Duration(hours: 18, minutes: 30)).toIso8601String(),
      'details': {
        'client': client,
        'service': 'MAKEUP',
        'operatorName': 'Owner',
        'operatorId': 'owner',
        'source': 'offline',
        'event': 'Wedding',
        'hasTime': false
      }
    };

Map<String, dynamic> _month({List bookings = const [], List days = const []}) =>
    {
      'actorId': 'owner',
      'operators': [
        {'id': 'owner', 'name': 'Ravi', 'owner': true}
      ],
      'settings': null,
      'days': days,
      'bookings': bookings,
    };

Future<void> _show(
    WidgetTester tester, Object Function(RequestOptions) response,
    {int tab = 0, bool operator = false}) async {
  await tester.binding.setSurfaceSize(const Size(320, 480));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    final data = response(options);
    if (data is DioException) {
      handler.reject(data);
    } else {
      handler.resolve(Response(requestOptions: options, data: data));
    }
  }));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      eventsRepositoryProvider.overrideWithValue(EventsRepository(dio))
    ],
    child: MaterialApp(
        home: MakeupCalendarScreen(
      business: Business(
          id: 'studio',
          name: 'Glow',
          ownerId: 'owner',
          status: 'VERIFIED',
          type: 'SERVICE',
          serviceType: 'MAKEUP'),
      initialTab: tab,
      isOperator: operator,
    )),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  // Let editable text finish any pending caret reveal before scrolling.
  await tester.pumpAndSettle();
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test(
      'IST midnight belongs to the correct day and offline capacity is independent of customer visibility',
      () {
    final month = MakeupMonth(
        first,
        _month(
          bookings: [_booking('a', 'Anu'), _booking('b', 'Manu')],
          days: [
            {'date': key, 'status': 'UNAVAILABLE', 'note': 'Private event'}
          ],
        ));
    final day = month.days.first;
    expect(day.bookings.length, 2);
    expect(day.unavailable, isTrue);
    expect(day.canAdd, isTrue);
    expect(month.days[1].bookings, isEmpty);
    day.status = 'FULL';
    expect(day.canAdd, isFalse);
    day.status = 'OPEN';
    day.bookings.add(MakeupBooking(_booking('c', 'John')));
    expect(day.canAdd, isFalse);
    expect(day.label, 'Capacity reached');
  });

  testWidgets(
      'operator can manage a day without access to owner booking settings',
      (tester) async {
    final writes = <RequestOptions>[];
    await _show(tester, (options) {
      if (options.method == 'GET') {
        expect(options.path, path);
        expect(options.queryParameters['month'], key);
        return _month();
      }
      writes.add(options);
      return {};
    }, operator: true);
    expect(find.text('Settings'), findsNothing);
    await _tap(tester, find.byKey(ValueKey('makeup-day-$key')));
    await _tap(tester, find.text('Day availability'));
    await _tap(tester, find.text('Not available'));
    await _tap(tester, find.text('Save'));
    expect(writes.single.method, 'PUT');
    expect(
        writes.single.data, {'date': key, 'status': 'UNAVAILABLE', 'note': ''});
    await _tap(tester, find.text('Add booking'));
    await tester.enterText(find.byType(TextFormField).first, 'Anu');
    await _tap(tester, find.text('Save booking'));
    expect(writes.last.method, 'POST');
    expect(writes.last.path, path);
    expect(writes.last.data['date'], key);
    expect(writes.last.data['client'], 'Anu');
    expect(writes.last.data['operatorId'], 'owner');
    expect(writes.last.data['startMinute'], 600);
    expect(writes.last.data['endMinute'], 1080);
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'monthly register opens the right record and confirms cancellation',
      (tester) async {
    final writes = <RequestOptions>[];
    await _show(tester, (options) {
      if (options.method == 'GET') {
        return _month(bookings: [_booking('a', 'Anu')]);
      }
      writes.add(options);
      return {};
    }, tab: 1, operator: true);
    expect(find.text('Booking requests'), findsOneWidget);
    await _tap(tester, find.text('Anu'));
    expect(find.text('Change history'), findsOneWidget);
    await _tap(tester, find.text('Edit booking'));
    await tester.enterText(find.byType(TextFormField).first, 'Anu Rao');
    await _tap(tester, find.text('Save booking'));
    expect(writes.single.method, 'PUT');
    expect(writes.single.path, '$path/a');
    expect(writes.single.data['client'], 'Anu Rao');
    expect(writes.single.data.containsKey('startMinute'), isFalse);
    await _tap(tester, find.text('Cancel booking'));
    expect(writes.length, 1);
    await _tap(tester, find.widgetWithText(FilledButton, 'Cancel booking'));
    expect(writes.last.method, 'DELETE');
    expect(writes.last.path, '/events/vendor/calendar/studio/a');
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'saving owner settings keeps the rest of the catalogue and its revision',
      (tester) async {
    final writes = <RequestOptions>[];
    await _show(tester, (options) {
      if (options.path == path) return _month();
      expect(options.path, catalogue);
      if (options.method == 'PUT') writes.add(options);
      return {
        'revision': 7,
        'catalogue': {
          'packages': [
            {'name': 'Wedding'}
          ]
        }
      };
    }, tab: 2);
    await _tap(tester, find.text('5'));
    await _tap(tester, find.text('12 mo'));
    await _tap(tester, find.text('Same day'));
    await _tap(tester, find.text('Save booking settings'));
    expect(writes.single.data, {
      'revision': 7,
      'catalogue': {
        'maxBookingsPerDay': 5,
        'maxAdvanceDays': 365,
        'minNoticeDays': 0,
        'packages': [
          {'name': 'Wedding'}
        ]
      }
    });
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('calendar errors expose a reachable retry on small screens',
      (tester) async {
    var calls = 0;
    await _show(
        tester,
        (options) =>
            calls++ == 0 ? DioException(requestOptions: options) : _month());
    await _tap(tester, find.text('Retry'));
    expect(find.byKey(ValueKey('makeup-day-$key')), findsOneWidget);
    expect(calls, 2);
    expect(tester.takeException(), isNull);
  });
}
