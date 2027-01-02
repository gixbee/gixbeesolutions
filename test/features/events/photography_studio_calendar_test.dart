import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gixbee/features/events/event_vendor_calendar_screen.dart';
import 'package:gixbee/features/events/photography_calendar_math.dart';
import 'package:gixbee/features/events/photography_owner_calendar_screen.dart';
import 'package:gixbee/repositories/events_repository.dart';
import 'package:gixbee/shared/models/business.dart';

final _day = DateTime.utc(2035, 2, 5);
Map<String, dynamic> _entry(
  String id,
  int hour, {
  String? group,
  DateTime? hold,
}) =>
    {
      'id': id,
      'title': 'Workshop',
      'source': 'offline',
      'startAt': _day.add(Duration(hours: hour)).toIso8601String(),
      'endAt': _day.add(Duration(hours: hour + 1)).toIso8601String(),
      'details': {
        'service': 'PHOTOGRAPHY',
        'bookingId': group ?? id,
        'bookingState': hold == null ? 'confirmed' : 'hold',
        if (hold != null) 'holdUntil': hold.toIso8601String(),
      },
    };

Future<List<RequestOptions>> _launch(WidgetTester t, String section) async {
  await t.binding.setSurfaceSize(const Size(320, 760));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final writes = <RequestOptions>[];
  final dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (req, handler) {
          Object data = [];
          if (req.method != 'GET') {
            writes.add(req);
            data = {'id': 'saved'};
          } else if (req.path.contains('catalogues')) {
            data = {
              'revision': 4,
              'catalogue': {
                'items': [],
                'photos': [],
                'maxBookingsPerDay': 2,
                'maxAdvanceDays': 365,
                'minNoticeDays': 1,
              },
            };
          }
          handler.resolve(
            Response(requestOptions: req, statusCode: 200, data: data),
          );
        },
      ),
    );
  final studio = Business(
    id: 'studio',
    ownerId: 'owner',
    name: 'Town Studio',
    type: 'SERVICE',
    serviceType: 'PHOTOGRAPHY',
    status: 'VERIFIED',
  );
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => PhotographyOwnerCalendarScreen(
                    business: studio,
                    initialView: section,
                    initialDate: _day,
                  ),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('Open'));
  await t.pumpAndSettle();
  return writes;
}

Future<void> _enter(WidgetTester t, Finder field, String value) async {
  await t.ensureVisible(field);
  await t.pumpAndSettle();
  await t.enterText(field, value);
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'Generic operator schedule hides owner actions on reserved studio time',
    (t) async {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              handler.resolve(
                Response(
                  requestOptions: req,
                  statusCode: 200,
                  data: [
                    {..._entry('a', 3), 'title': 'Reserved', 'readOnly': true},
                    {..._entry('b', 7), 'title': 'Outside booking'},
                  ],
                ),
              );
            },
          ),
        );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
          ],
          child: const MaterialApp(
            home: EventVendorCalendarScreen(businessId: 'studio'),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byTooltip('Booking actions'), findsOneWidget);
      final reserved = find.widgetWithText(ListTile, 'Reserved');
      expect(t.widget<ListTile>(reserved).onTap, isNull);
      expect(
        t
            .widget<ListTile>(find.widgetWithText(ListTile, 'Outside booking'))
            .onTap,
        isNotNull,
      );
    },
  );

  test('Only relevant open online requests appear as inquiries', () {
    final plan = {
      'services': ['PHOTOGRAPHY'],
      'startTime': _entry('p', 5)['startAt'],
      'endTime': _entry('p', 5)['endAt'],
      'targetBusinessId': 'here',
    };
    final index = StudioCalendarIndex(
      businessId: 'here',
      entries: [],
      plans: [
        {...plan, 'id': 'p', 'photographyDeclined': true},
        {
          ...plan,
          'id': 'q',
          'lastQuote': {'status': 'WITHDRAWN'},
        },
        {
          ...plan,
          'id': 'r',
          'lastQuote': {
            'status': 'OFFERED',
            'expiresAt': _day.toIso8601String(),
          },
        },
        {...plan, 'id': 's', 'targetBusinessId': 'elsewhere'},
        {...plan, 'id': 't'},
      ],
      limit: 1,
      now: _day,
    );
    final day = index.day(_day);
    expect(day.closed, hasLength(3));
    expect(day.inquiries.single['planId'], 't');
    expect(day.available, 1);
  });
  test(
    'Count one place per booking per IST day, excluding inquiries and cancelled bookings',
    () {
      final index = StudioCalendarIndex(
        entries: [
          _entry('a', 0),
          _entry('b', 2, group: 'a'),
          _entry('c', 19, group: 'a'),
          {..._entry('d', 4), 'cancelledAt': _day.toIso8601String()},
        ],
        plans: [
          {
            'id': 'plan',
            'services': ['PHOTOGRAPHY'],
            'startTime': _entry('p', 5)['startAt'],
            'endTime': _entry('p', 5)['endAt'],
          },
        ],
        limit: 1,
      );
      final current = index.day(_day);
      expect(current.reserved['a'], hasLength(2));
      expect(current.closed, contains('d'));
      expect(current.inquiries, hasLength(1));
      expect(current.available, 0);
      expect(
        index.day(_day.add(const Duration(days: 1))).reserved['a'],
        hasLength(1),
      );
      expect(index.nextOpen(_day), _day.add(const Duration(days: 2)));
      final start = _day.add(const Duration(hours: 9));
      final end = start.add(const Duration(hours: 1));
      expect(index.conflict(start, end), isNotNull);
      expect(index.conflict(start, end, editingId: 'a'), isNull);
    },
  );

  test(
    'A hold expires exactly at its deadline and an unavailable day stays blocked',
    () {
      final entries = [
        _entry('hold', 3, hold: _day),
        {
          ..._entry('closed', 19),
          'title': 'Unavailable',
          'details': {'note': 'Leave'},
        },
      ];
      StudioCalendarIndex at(DateTime instant) => StudioCalendarIndex(
            entries: entries,
            plans: [],
            limit: 2,
            now: instant,
          );
      final before = at(_day.subtract(const Duration(seconds: 1)));
      expect(before.day(_day).held, isTrue);
      expect(before.day(_day).available, 1);
      expect(before.refreshAt, _day);
      final after = at(_day);
      expect(after.day(_day).available, 2);
      expect(after.refreshAt, isNull);
      expect(after.day(_day.add(const Duration(days: 1))).available, 0);
    },
  );

  testWidgets('Narrow studio calendar switches week and month with no writes', (
    t,
  ) async {
    final writes = await _launch(t, 'calendar');
    expect(find.text('Booking calendar'), findsOneWidget);
    final day = find.byKey(const ValueKey('photo-day-2035-02-05'));
    expect(day, findsOneWidget);
    await t.tap(find.text('Week'));
    await t.pumpAndSettle();
    expect(day, findsOneWidget);
    await t.tap(find.text('Month'));
    await t.pumpAndSettle();
    expect(day, findsOneWidget);
    expect(writes, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Offline booking validates advance and sends one IST session', (
    t,
  ) async {
    final writes = await _launch(t, 'offline');
    await _enter(t, find.byKey(const ValueKey('title')), 'Family event');
    await _enter(
      t,
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Agreed total (₹)',
      ),
      '900',
    );
    final paid = find.byKey(const ValueKey('paid'));
    await _enter(t, paid, '1000');
    final confirm = find.text('Confirm offline booking');
    await t.tap(confirm);
    await t.pumpAndSettle();
    expect(find.text('Advance exceeds the agreed total'), findsOneWidget);
    expect(writes, isEmpty);
    await _enter(t, paid, '500');
    await t.tap(confirm);
    await t.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    final req = writes.single;
    expect(req.path, '/events/vendor/calendar/studio/photography');
    expect(req.data['title'], 'Family event');
    expect(req.data['bookingState'], 'confirmed');
    expect(req.data['method'], 'cash');
    expect(req.data['total'], 900);
    expect(req.data['paid'], 500);
    final slot = req.data['schedule'].single;
    expect(DateTime.parse(slot['startAt']), DateTime.utc(2035, 2, 5, 3, 30));
    expect(DateTime.parse(slot['endAt']), DateTime.utc(2035, 2, 5, 5, 30));
  });

  testWidgets('Studio block uses the selected local date and owner reason', (
    t,
  ) async {
    final writes = await _launch(t, 'block');
    await _enter(t, find.byKey(const ValueKey('note')), 'Training');
    await t.tap(find.text('Save availability'));
    await t.pumpAndSettle();
    expect(
      writes.single.path,
      '/events/vendor/calendar/studio/photography/block',
    );
    expect(writes.single.data, {
      'start': '2035-02-05',
      'end': '2035-02-05',
      'blocked': true,
      'note': 'Training',
    });
  });

  testWidgets(
    'Preferences retain catalogue revision and exact original booking window',
    (t) async {
      final writes = await _launch(t, 'settings');
      await _enter(t, find.byKey(const ValueKey('limit')), '3');
      await _enter(t, find.byKey(const ValueKey('notice')), '4');
      await t.tap(find.text('Save preferences'));
      await t.pumpAndSettle();
      final req = writes.single;
      expect(req.path, '/events/catalogues/studio/PHOTOGRAPHY');
      expect(req.data['revision'], 4);
      expect(req.data['catalogue']['maxBookingsPerDay'], 3);
      expect(req.data['catalogue']['minNoticeDays'], 4);
      expect(req.data['catalogue']['maxAdvanceDays'], 365);
    },
  );
}
