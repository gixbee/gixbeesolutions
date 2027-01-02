import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/hall_owner/hall_booking_filters.dart';
import 'package:gixbee/features/hall_owner/hall_enquiries_inbox_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';

void main() {
  const accepted = {
    'id': 'online-a',
    'eventPlanId': 'plan-a',
    'status': 'CUSTOMER_ACCEPTED',
    'assignedHallId': 'a',
    'hallName': 'Main hall',
    'eventType': 'Wedding',
    'startTime': '2099-02-01T03:30:00Z',
    'endTime': '2099-02-01T08:30:00Z',
    'quoteStatus': 'CONFIRMED',
    'quoteAmount': 9000,
  };
  const offline = {
    'id': 'offline-b',
    'hallId': 'b',
    'hallName': 'Annex',
    'status': 'CONFIRMED',
    'startTime': '2099-02-02T03:30:00Z',
    'endTime': '2099-02-02T08:30:00Z',
    'event': 'Birthday',
    'amount': 25000,
    'advance': 2000,
  };

  test(
      'Each online and offline booking counts in one group, with owner actions first',
      () {
    final rows = combineHallBookings([
      accepted,
      {
        ...accepted,
        'id': 'advance',
        'advanceAmount': 1500,
        'advanceReportedAt': '2099-01-01'
      },
      {
        ...accepted,
        'id': 'cancel',
        'quoteStatus': 'CANCEL_REQUESTED',
        'customerRequestedCancel': true
      },
      {
        ...accepted,
        'id': 'date',
        'serviceRequest': {
          'rescheduleRequest': {'date': '2099-02-20'}
        }
      },
      {...accepted, 'id': 'await', 'advanceAmount': 1500},
      {
        ...accepted,
        'id': 'done',
        'advanceAmount': 1500,
        'advanceReportedAt': '2099-01-01',
        'advanceConfirmedAt': '2099-01-01'
      },
    ], [
      offline,
      {...offline, 'id': 'old', 'status': 'CANCELLED'}
    ]);
    expect(rows.take(3).map((r) => r['id']),
        unorderedEquals(['advance', 'cancel', 'date']));
    expect(
        rows.map(hallBookingFilter),
        unorderedEquals([
          'attention',
          'attention',
          'attention',
          'awaiting',
          'confirmed',
          'confirmed',
          'confirmed',
          'history',
        ]));
    expect(hallBookingHallId({'requestedHallId': 'a'}), 'a');
    expect(hallBookingHallId(offline), 'b');
    expect(offline.containsKey('source'), isFalse);
  });

  test('Upcoming bookings move to history at the venue’s next midnight', () {
    expect(
        hallBookingFilter(accepted, now: DateTime.parse('2099-02-01T18:29Z')),
        'confirmed');
    expect(
        hallBookingFilter(accepted, now: DateTime.parse('2099-02-01T18:30Z')),
        'history');
  });

  testWidgets('Channel and hall filters update the booking list and counts',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final business = Business(
        id: 'v',
        name: 'Venue',
        type: 'SERVICE',
        serviceType: 'HALL',
        ownerId: 'owner',
        status: 'VERIFIED');
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final data = switch (options.path) {
        '/businesses/v/hall-enquiries' => [accepted],
        '/businesses/v/offline-bookings' => [offline],
        _ => fail('Unexpected request ${options.path}'),
      };
      handler.resolve(Response(requestOptions: options, data: data));
    }));
    await tester.pumpWidget(ProviderScope(overrides: [
      dioProvider.overrideWithValue(dio),
      myBusinessesProvider.overrideWith((ref) async => [business]),
    ], child: MaterialApp(home: HallEnquiriesInboxScreen(business: business))));
    await tester.pumpAndSettle();
    expect(find.text('Confirmed (2)'), findsOneWidget);
    expect(find.text('Wedding'), findsOneWidget);
    await tester.tap(find.text('Offline'));
    await tester.pumpAndSettle();
    expect(find.text('Upcoming (1)'), findsOneWidget);
    expect(find.text('Birthday'), findsOneWidget);
    expect(find.text('Wedding'), findsNothing);
    await tester.tap(find.text('All halls (2)').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Main hall').last);
    await tester.pumpAndSettle();
    expect(find.text('Upcoming (0)'), findsOneWidget);
    expect(find.text('Birthday'), findsNothing);
    await tester.tap(find.text('Gixbee'));
    await tester.pumpAndSettle();
    expect(find.text('Confirmed (1)'), findsOneWidget);
    expect(find.text('Wedding'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
