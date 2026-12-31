import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/rentals/my_rentals_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/payments_repository.dart';
import 'package:gixbee/repositories/rentals_repository.dart';
import 'package:gixbee/shared/models/user.dart';

Map<String, dynamic> _row(int index, String status) => {
      'id': 'request-$index',
      'code': 'RN-$index',
      'startTime': '2030-02-19T03:30:00Z',
      'endTime': '2030-02-19T07:30:00Z',
      'item': {'name': 'Current name', 'businessName': 'Grove Cars'},
      'status': status,
      'totalPrice': '12499.50',
      'quantity': 2,
      'priceBreakdown': {
        'itemName': 'Booked car $index',
        'pricingMode': '4h_40km',
        'rentalTerms': {'track': 'vehicle', 'rentalMode': 'self_drive'},
      },
      if (status == 'CONFIRMED') 'handoverOtp': '6123',
    };

Future<void> _open(WidgetTester tester,
    void Function(RequestOptions, RequestInterceptorHandler) respond,
    {String? id}) async {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: respond));
  await tester.pumpWidget(ProviderScope(overrides: [
    currentUserProvider
        .overrideWith((_) => User(id: 'renter', phone: '9999901234')),
    rentalsRepositoryProvider.overrideWithValue(RentalsRepository(dio)),
    paymentsRepositoryProvider.overrideWithValue(PaymentsRepository(dio)),
  ], child: MaterialApp(home: MyRentalsScreen(initialReservationId: id))));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'My requests refreshes signed-in history and cancels only the chosen booking',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var status = 'PENDING_OWNER_CONFIRMATION';
    final calls = <RequestOptions>[];
    await _open(tester, (req, handler) {
      calls.add(req);
      if (req.method == 'PATCH') status = 'CANCELLED';
      handler.resolve(Response(requestOptions: req, data: [_row(7, status)]));
    });
    expect(calls.single.path, '/rentals/reservations/my');
    expect(calls.single.queryParameters, {'offset': 0});
    expect(find.text('My requests'), findsOneWidget);
    expect(find.textContaining('1234'), findsOneWidget);
    expect(find.textContaining('9999901234'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('RN-7'), findsOneWidget);
    expect(find.text('Grove Cars'), findsOneWidget);
    expect(find.text('Booked car 7'), findsOneWidget);
    expect(find.text('Current name'), findsNothing);
    expect(find.text('Pending'), findsOneWidget);
    expect(find.textContaining('19 Feb 2030, 9:00 AM'), findsOneWidget);
    expect(find.text('₹12,499.5 · 4 h / 40 km · 2 units · Self-drive'),
        findsOneWidget);
    status = 'CONFIRMED';
    await tester.tap(find.text('Show my bookings'));
    await tester.pumpAndSettle();
    expect(find.text('Confirmed'), findsOneWidget);
    await tester.tap(find.text('RN-7'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pickup OTP 6123'), findsOneWidget);
    await tester.tap(find.text('Cancel reservation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel rental'));
    await tester.pumpAndSettle();
    expect(calls.where((req) => req.method == 'PATCH').single.path,
        '/rentals/reservations/request-7/cancel');
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('My requests'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Older activity links load the matching page and show expired requests without actions',
      (tester) async {
    final offsets = <int>[];
    await _open(tester, (req, handler) {
      final offset = req.queryParameters['offset'] as int;
      offsets.add(offset);
      handler.resolve(Response(
          requestOptions: req,
          data: offset == 0
              ? List.generate(50, (i) => _row(i, 'COMPLETED'))
              : [
                  {..._row(50, 'CANCELLED'), 'paymentStatus': 'EXPIRED'}
                ]));
    }, id: 'request-50');
    expect(offsets, [0, 50]);
    expect(find.text('RN-50'), findsOneWidget);
    expect(find.text('Expired'), findsOneWidget);
    expect(find.text('Cancel reservation'), findsNothing);
    expect(find.textContaining('Pay advance'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Failed load can retry and does not show a false empty history',
      (tester) async {
    var retry = false;
    await _open(tester, (req, handler) {
      if (retry) {
        handler.resolve(Response(requestOptions: req, data: []));
      } else {
        handler.reject(DioException(requestOptions: req));
      }
    });
    expect(find.textContaining('Couldn’t load your requests'), findsOneWidget);
    expect(find.textContaining('No bookings yet'), findsNothing);
    retry = true;
    await tester.tap(find.text('Show my bookings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No bookings yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Advance uses only the selected hold, verifies capture and reloads the owner decision stage',
      (tester) async {
    const channel = MethodChannel('razorpay_flutter');
    final messenger = tester.binding.defaultBinaryMessenger;
    final checkouts = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'open') return null;
      checkouts.add(call.arguments as Map);
      return {
        'type': 0,
        'data': {
          'razorpay_order_id': 'order_7',
          'razorpay_payment_id': 'pay_7'
        },
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final calls = <RequestOptions>[];
    var paid = false;
    await _open(tester, (req, handler) {
      calls.add(req);
      if (req.path == '/payments/orders/order_7/verify') paid = true;
      final data = switch (req.path) {
        '/rentals/reservations/request-7/advance-order' => {
            'orderId': 'order_7',
            'amount': 25000,
            'keyId': 'test_key',
            'currency': 'INR',
          },
        '/payments/orders/order_7/verify' => {'status': 'CREDITED'},
        _ => [
            {
              ..._row(7, paid ? 'PENDING_OWNER_CONFIRMATION' : 'TEMP_HOLD'),
              'advanceAmount': 250,
              'paymentStatus': paid ? 'ADVANCE_PAID' : 'PAYMENT_PENDING',
              if (!paid)
                'holdExpiresAt': DateTime.now()
                    .add(const Duration(minutes: 10))
                    .toUtc()
                    .toIso8601String(),
            }
          ],
      };
      handler.resolve(Response(requestOptions: req, data: data));
    }, id: 'request-7');
    expect(find.textContaining('Pay before'), findsOneWidget);
    await tester.tap(find.text('Pay advance ₹250'));
    await tester.pumpAndSettle();
    expect(checkouts.single['order_id'], 'order_7');
    expect(checkouts.single['amount'], 25000);
    expect(calls.map((e) => e.path), [
      '/rentals/reservations/my',
      '/rentals/reservations/request-7/advance-order',
      '/payments/orders/order_7/verify',
      '/rentals/reservations/my',
    ]);
    expect(calls[2].data, {'paymentId': 'pay_7'});
    expect(find.text('Pending'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RN-7'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pay advance'), findsNothing);
    expect(find.text('Advance received · ₹250'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
