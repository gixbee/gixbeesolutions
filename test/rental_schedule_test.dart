import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/rentals/rental_calendar_screen.dart';
import 'package:gixbee/features/rentals/rental_requests.dart';
import 'package:gixbee/features/rentals/rental_fulfillment_card.dart';
import 'package:gixbee/features/rentals/rental_schedule.dart';
import 'package:gixbee/repositories/rentals_repository.dart';
import 'package:gixbee/features/rentals/owner_rentals_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';

const item = <String, dynamic>{
  'id': 'camera',
  'name': 'Camera',
  'isAvailable': true,
  'quantity': 1,
  'bufferMinutes': 0,
  'depositPerUnit': 50,
  'minHoursToRent': 1,
  'rentalTerms': {
    'track': 'equipment',
    'rates': {'hourly': 120}
  }
};
final day = DateTime.utc(2027, 1, 1);
RentalRow block(int from, int to) => {
      'itemId': 'camera',
      'quantity': 1,
      'status': 'CONFIRMED',
      'startTime': day
          .add(Duration(hours: from))
          .subtract(rentalOffset)
          .toIso8601String(),
      'endTime':
          day.add(Duration(hours: to)).subtract(rentalOffset).toIso8601String()
    };
RentalRow calendar({bool owner = true}) => {
      'isOwner': owner,
      'items': [item],
      'bookings': [],
      'overrides': [],
      'operators': [
        {'id': 'user', 'name': 'Owner'}
      ]
    };

Widget app(Widget child, Dio dio) => ProviderScope(overrides: [
      rentalsRepositoryProvider.overrideWithValue(RentalsRepository(dio))
    ], child: MaterialApp(home: child));

Future<void> tap(WidgetTester tester, String text) async {
  final finder = find.text(text).last;
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'vehicle pickup requires a valid OTP, meter and confirmed inspection',
      (tester) async {
    final dio = Dio();
    final writes = <RequestOptions>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (req, h) {
      writes.add(req);
      h.resolve(Response(requestOptions: req, data: {'status': 'ACTIVE'}));
    }));
    await tester.pumpWidget(app(
        Scaffold(
            body: SingleChildScrollView(
                child: RentalFulfillmentCard(
                    isOwner: true,
                    onChanged: () async {},
                    reservation: {
              ...block(8, 12),
              'id': 'vehicle',
              'priceBreakdown': {
                'rentalTerms': {'track': 'vehicle'}
              }
            }))),
        dio));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '7654');
    await tap(tester, 'Verify pickup OTP');
    final commit = find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(FilledButton));
    expect(tester.widget<FilledButton>(commit).onPressed, isNull);
    await tester.enterText(find.byType(TextFormField).first, '1245');
    await tap(tester, 'Vehicle walkaround completed');
    await tester.ensureVisible(commit);
    await tester.tap(commit);
    await tester.pumpAndSettle();
    expect(writes.single.path, '/rentals/reservations/vehicle/otp');
    expect(writes.single.data['usage']['meter'], 1245);
    expect(writes.single.data['usage']['walkaroundOk'], true);
    expect(writes.single.data['kind'], 'handover');
    expect(writes.single.data['code'], '7654');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'owner dashboard opens the matching calendar and handles a pending online request',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio();
    var confirmed = false;
    final actions = <String>[];
    final rental = Business(
        id: 'shop',
        ownerId: 'user',
        name: 'Event Rentals',
        type: 'RENTAL',
        status: 'VERIFIED',
        specialty: 'equipment');
    dio.interceptors.add(InterceptorsWrapper(onRequest: (req, h) {
      if (req.method == 'PATCH') {
        actions.add(req.path);
        confirmed = true;
      }
      final data = switch (req.path) {
        '/rentals/calendar' => calendar(),
        '/rentals/my-items' => [item],
        '/rentals/reservations/owner' => [
            {
              ...block(6, 10),
              'id': 'reservation',
              'code': 'RN-5432',
              'status': confirmed ? 'CONFIRMED' : 'PENDING_OWNER_CONFIRMATION',
              'renter': {'name': 'Abhi', 'phoneLast4': '1234'},
              'item': item,
              'totalPrice': 530,
              'priceBreakdown': {
                'itemName': 'Camera',
                'rent': 480,
                'deposit': 50,
                'delivery': 0,
                'pricingMode': 'hourly',
                'rentalTerms': item['rentalTerms']
              }
            }
          ],
        _ => [],
      };
      h.resolve(Response(requestOptions: req, data: data));
    }));
    await tester.pumpWidget(ProviderScope(overrides: [
      rentalsRepositoryProvider.overrideWithValue(RentalsRepository(dio)),
      myBusinessesProvider.overrideWith((ref) async => [rental]),
    ], child: const MaterialApp(home: OwnerRentalsScreen(businessId: 'shop'))));
    await tester.pumpAndSettle();
    expect(find.text('Event Rentals'), findsOneWidget);
    expect(find.text('1 pending · 1 total'), findsOneWidget);
    await tap(tester, 'Active Out');
    expect(find.text('RN-5432'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, 'Calendar & Bookings');
    expect(find.text('Bookings'), findsOneWidget);
    await tester.tap(find.byTooltip('Jump to month'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next year'));
    await tester.pumpAndSettle();
    await tap(tester, 'Mar');
    expect(find.text('March ${rentalClock(DateTime.now()).year + 1}'),
        findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, 'Pending Requests');
    expect(find.text('RN-5432'), findsOneWidget);
    await tap(tester, 'All');
    await tap(tester, 'Accept / Confirm');
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    await tester.pumpAndSettle();
    expect(actions, ['/rentals/reservations/reservation/confirm']);
    expect(find.text('Cancel booking'), findsOneWidget);
    expect(find.text('Verify pickup OTP'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('payment timeouts stay distinct from customer cancellation', () {
    expect(rentalStage({'status': 'CANCELLED', 'paymentStatus': 'EXPIRED'}),
        'Expired');
    expect(
        rentalStage({
          'status': 'CANCELLED',
          'priceBreakdown': {'cancellationReason': 'OWNER_CONFIRMATION_TIMEOUT'}
        }),
        'Expired');
    expect(rentalStage({'status': 'CANCELLED'}), 'Cancelled');
    expect(rentalStage({'status': 'RETURN_PENDING'}), 'Returned');
  });

  test('IST day, adjacent windows, peak stock and overnight buffers', () {
    expect(rentalTime('2026-12-31T18:30:00Z'), day);
    final slots = RentalSchedule({
      'bookings': [block(6, 12), block(12, 22)]
    });
    expect(slots.day(item, day).state, RentalAvailability.full);
    expect(slots.day({...item, 'quantity': 2}, day).free, 1);
    expect(
        slots.day({...item, 'quantity': 2, 'bufferMinutes': 15}, day).free, 0);
    final gap = RentalSchedule({
      'bookings': [block(6, 12), block(13, 22)]
    });
    expect(gap.day(item, day).state, RentalAvailability.partial);
    final earlier = RentalSchedule({
      'bookings': [block(-2, 0)]
    });
    expect(earlier.day(item, day).state, RentalAvailability.open);
    expect(earlier.day({...item, 'bufferMinutes': 30}, day).state,
        RentalAvailability.partial);
  });
  test('day closures and item hours cannot be bypassed by a cleared override',
      () {
    final schedule = RentalSchedule({
      'bookings': [
        {...block(7, 9), 'status': 'CANCELLED'}
      ],
      'overrides': [
        {'itemId': 'camera', 'date': '2027-01-01', 'state': 'disabled'}
      ]
    });
    expect(schedule.day(item, day).state, RentalAvailability.disabled);
    expect(schedule.day(item, day).slots, isEmpty);
    expect(schedule.day({...item, 'id': 'other'}, day).state,
        RentalAvailability.open);
    expect(
        schedule.day({
          ...item,
          'id': 'other',
          'availableWeekdays': [1, 2]
        }, day).state,
        RentalAvailability.disabled);
  });
  testWidgets(
      'owner changes buffer and adds an offline booking without posting a client price',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio();
    final writes = <RequestOptions>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (req, h) {
      if (req.method != 'GET') writes.add(req);
      h.resolve(Response(
          requestOptions: req,
          data: req.method == 'GET' ? calendar() : {'id': 'new'}));
    }));
    await tester.pumpWidget(app(
        const RentalCalendarScreen(businessId: 'shop', initialItemId: 'camera'),
        dio));
    await tester.pumpAndSettle();
    await tap(tester, 'Settings');
    await tester.enterText(find.byType(TextFormField), '60');
    await tap(tester, 'Save buffer');
    expect(writes.single.path, '/rentals/calendar/buffer');
    expect(writes.single.data,
        {'businessId': 'shop', 'itemId': 'camera', 'bufferMinutes': 60});
    await tap(tester, 'Bookings');
    await tap(tester, 'Add offline booking');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Customer name'), 'Anu');
    await tester.pumpAndSettle();
    await tap(tester, 'Confirm offline booking');
    expect(writes.length, 2);
    expect(writes.last.path, '/rentals/calendar/offline');
    final body = writes.last.data;
    expect(body['clientName'], 'Anu');
    expect(body['operatorId'], 'user');
    expect(body['pricingMode'], 'hourly');
    expect(body['price'], isNull);
    expect(
        DateTime.parse(body['endTime'])
            .difference(DateTime.parse(body['startTime'])),
        const Duration(hours: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('operator calendar hides owner settings and reassignment',
      (tester) async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (req, h) {
      h.resolve(Response(requestOptions: req, data: {
        ...calendar(owner: false),
        'bookings': [
          {
            ...block(9, 10),
            'id': 'a',
            'name': 'Camera',
            'offline': true,
            'canManage': false
          }
        ]
      }));
    }));
    await tester
        .pumpWidget(app(const RentalCalendarScreen(businessId: 'shop'), dio));
    await tester.pumpAndSettle();
    await tap(tester, 'Bookings');
    expect(find.text('Settings'), findsNothing);
    expect(find.text('Assign operator'), findsNothing);
    expect(find.text('Manage booking'), findsNothing);
    expect(find.textContaining('Camera × 1'), findsOneWidget);
  });

  testWidgets(
      'search by masked phone, dispatch and return use the exact booking id',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(340, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio();
    final writes = <RequestOptions>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (req, h) {
      writes.add(req);
      h.resolve(Response(requestOptions: req, data: {'status': 'DISPATCHED'}));
    }));
    final rows = [
      for (final id in ['a', 'b'])
        {
          ...block(8, 11),
          'id': id,
          'code': 'RN-$id',
          'clientName': 'Guest',
          'name': 'Camera',
          'phoneLast4': id == 'a' ? '1234' : '4321',
          'offline': true,
          'rentalTerms': item['rentalTerms'],
          'price': 410
        }
    ];
    await tester.pumpWidget(app(
        Scaffold(
            body: StatefulBuilder(
                builder: (context, setState) => RentalRequests(
                    rows: rows,
                    businessId: 'shop',
                    items: const [item],
                    onChanged: () async {
                      setState(() => rows.last['status'] =
                          writes.length == 1 ? 'DISPATCHED' : 'RETURNED');
                    }))),
        dio));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '4321');
    await tester.pumpAndSettle();
    expect(find.text('RN-a'), findsNothing);
    expect(find.text('RN-b'), findsOneWidget);
    for (final label in ['Mark Dispatched', 'Mark Returned']) {
      await tap(tester, label);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
      await tester.pumpAndSettle();
    }
    expect(
        writes.map((w) => w.path), everyElement('/rentals/calendar/offline/b'));
    expect(writes.map((w) => w.data['action']), ['dispatch', 'return']);
    expect(find.text('Mark Returned'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
