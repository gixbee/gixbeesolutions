import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/hall_owner/hall_calendar_screen.dart';
import 'package:gixbee/features/hall_owner/hall_offline_booking_screen.dart';
import 'package:gixbee/features/hall_owner/hall_owner_availability.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/models/service_subscription.dart';
import 'package:intl/intl.dart';

import 'service_subscription_fixture.dart';

const _package = {
  'facilities': ['AC'],
  'capacity': {'seat': 100},
  'slotOffers': [
    {
      'id': 'am',
      'label': 'Morning',
      'hallFrom': '09:00',
      'hallTo': '12:00',
      'enabled': true
    },
    {
      'id': 'pm',
      'label': 'Evening',
      'hallFrom': '17:00',
      'hallTo': '21:00',
      'enabled': true
    },
    {
      'id': 'full',
      'label': 'Full day',
      'hallFrom': '09:00',
      'hallTo': '21:00',
      'enabled': true
    },
    {
      'id': 'old',
      'label': 'Old',
      'hallFrom': '10:00',
      'hallTo': '11:00',
      'enabled': false
    },
  ],
};

final _business = Business(
    id: 'venue',
    name: 'Town Hall',
    type: 'SERVICE',
    serviceType: 'HALL',
    ownerId: 'owner',
    status: 'VERIFIED');

Future<List<RequestOptions>> _host(WidgetTester tester, Widget screen,
    {bool free = false, HallRow? booking}) async {
  await tester.binding.setSurfaceSize(const Size(340, 810));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final dio = Dio();
  final requests = <RequestOptions>[];
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    requests.add(request);
    final Object data = switch (request.path) {
      '/businesses/venue/halls' => [
          {'id': 'a', 'name': 'East', 'packageSaved': true},
          {'id': 'b', 'name': 'West', 'packageSaved': true},
          {'id': 'c', 'name': 'Draft', 'packageSaved': false},
        ],
      '/businesses/venue/halls/a/calendar' ||
      '/businesses/venue/halls/b/calendar' =>
        {'package': _package, 'blocks': [], 'reservations': []},
      '/businesses/venue/offline-bookings' => [if (booking != null) booking],
      _ => {'ok': true},
    };
    handler.resolve(Response(requestOptions: request, data: data));
  }));
  await tester.pumpWidget(ProviderScope(
      overrides: [
        dioProvider.overrideWithValue(dio),
        myBusinessesProvider.overrideWith((ref) async => [_business]),
        serviceSubscriptionProvider.overrideWith((ref, id) async =>
            ServiceSubscription.fromJson(
                servicePlanFixture(free ? 'FREE' : 'STARTER'))),
      ],
      child: MaterialApp(
          home: Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => Navigator.of(context)
                          .push(MaterialPageRoute(builder: (_) => screen)),
                      child: const Text('Launch')))))));
  await tester.tap(find.text('Launch'));
  await tester.pumpAndSettle();
  return requests;
}

void main() {
  test('local slots exclude disabled offers, expired holds and released blocks',
      () {
    final day = DateTime(2030, 2, 4);
    final now = DateTime.utc(2030, 2, 3, 19);
    final data = HallAvailability({
      'package': _package,
      'blocks': [
        {
          'id': '1',
          'offlineBookingId': 'booking',
          'startAt': '2030-02-04T03:30:00Z',
          'endAt': '2030-02-04T06:30:00Z'
        },
        {
          'id': '2',
          'startAt': '2030-02-04T11:30:00Z',
          'endAt': '2030-02-04T15:30:00Z',
          'releasedAt': '2030-02-03T17:00:00Z'
        },
      ],
      'reservations': [
        {
          'status': 'HELD',
          'startAt': '2030-02-04T11:30:00Z',
          'endAt': '2030-02-04T15:30:00Z',
          'expiresAt': '2030-02-03T19:00:00Z'
        },
        {
          'status': 'CONFIRMED',
          'startAt': '2030-02-04T01:30:00Z',
          'endAt': '2030-02-04T03:30:00Z'
        },
      ],
    });
    final slots = data.slots(day, now).toList();
    expect(slots.first.start, DateTime.utc(2030, 2, 4, 3, 30));
    expect(slots.map((s) => s.state), [
      HallSlotState.offline,
      HallSlotState.available,
      HallSlotState.offline
    ]);
    expect(
        data
            .slots(day, now, editing: 'booking')
            .every((s) => s.state == HallSlotState.available),
        isTrue);
    expect(data.slots(day, now, editing: 'another').first.state,
        HallSlotState.offline);
  });

  testWidgets('Free calendar gate keeps private booking APIs locked',
      (tester) async {
    final requests = await _host(
        tester, HallCalendarScreen.all(business: _business),
        free: true);
    expect(find.textContaining('Upgrade to Starter'), findsOneWidget);
    expect(requests, isEmpty);
  });

  testWidgets(
      'overview fetches saved halls only and keeps the selected date on manage day',
      (tester) async {
    final requests =
        await _host(tester, HallCalendarScreen.all(business: _business));
    expect(find.text('All halls calendar'), findsOneWidget);
    expect(
        requests.where((r) => r.path.endsWith('/calendar')).map((r) => r.path),
        unorderedEquals([
          '/businesses/venue/halls/a/calendar',
          '/businesses/venue/halls/b/calendar'
        ]));
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    final now = hallCivilDay(DateTime.now(), hallIndiaOffset);
    final expected = DateTime(now.year, now.month + 1);
    final manage = find.text('Manage day ›').first;
    await tester.ensureVisible(manage);
    await tester.pumpAndSettle();
    await tester.tap(manage);
    await tester.pumpAndSettle();
    expect(find.text('Manage availability'), findsOneWidget);
    expect(find.text(DateFormat('EEE, d MMM yyyy').format(expected)),
        findsOneWidget);
    expect(requests.last.path, '/businesses/venue/halls/a/calendar');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'offline booking uses the chosen hall and prevents overpayment before POST',
      (tester) async {
    final day = hallCivilDay(
        DateTime.now().add(const Duration(days: 2)), hallIndiaOffset);
    final requests = await _host(
        tester,
        HallOfflineBookingScreen(
            business: _business,
            hallId: 'a',
            initialDate: day,
            initialSlotId: 'pm'));
    Future<void> enter(String field, String value) async {
      final input = find.widgetWithText(TextFormField, field);
      await tester.ensureVisible(input);
      await tester.enterText(input, value);
      await tester.pumpAndSettle();
    }

    await enter('Agreed hall rent (₹)', '2000');
    await enter('Advance received (₹)', '2100');
    await tester.tap(find.text('Save offline booking'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    await enter('Advance received (₹)', '600');
    await tester.tap(find.text('Save offline booking'));
    await tester.pumpAndSettle();
    final post = requests.singleWhere((r) => r.method == 'POST');
    expect(post.path, '/businesses/venue/halls/a/offline-bookings');
    expect(post.data['date'], DateFormat('yyyy-MM-dd').format(day));
    expect(post.data['slotId'], 'pm');
    expect(post.data['advance'], 600);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'offline cancellation sends a mandatory reason and latest update token',
      (tester) async {
    final day = hallCivilDay(
        DateTime.now().add(const Duration(days: 3)), hallIndiaOffset);
    final requests = await _host(
        tester,
        HallOfflineBookingScreen(
            business: _business,
            hallId: 'a',
            booking: const {'id': 'x', 'hallId': 'a'}),
        booking: {
          'id': 'x',
          'hallId': 'a',
          'hallName': 'East',
          'status': 'CONFIRMED',
          'date': DateFormat('yyyy-MM-dd').format(day),
          'slotId': 'am',
          'slotLabel': 'Morning',
          'updatedAt': 'revision-2',
        });
    await tester.tap(find.text('Cancel offline booking'));
    await tester.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, 'Cancel booking');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'Customer cancelled');
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    final cancel = requests.singleWhere((r) => r.method == 'POST');
    expect(cancel.path, '/businesses/venue/halls/a/offline-bookings/x/cancel');
    expect(cancel.data,
        {'reason': 'Customer cancelled', 'updatedAt': 'revision-2'});
  });
}
