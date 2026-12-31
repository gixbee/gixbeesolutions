import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/rentals/rental_customer_checkout.dart';
import 'package:gixbee/features/rentals/rental_customer_quote.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/rentals_repository.dart';
import 'package:gixbee/services/location_service.dart';
import 'package:gixbee/shared/models/user.dart';
import 'package:gixbee/shared/widgets/gx_button.dart';

void main() {
  final item = <String, dynamic>{
    'id': 'equipment',
    'name': 'Power generator',
    'vendorName': 'City Rentals',
    'quantity': 3,
    'depositPerUnit': '100.00',
    'deliveryFee': '80.00',
    'deliveryAvailable': true,
    'bufferMinutes': 30,
    'rentalTerms': {
      'track': 'equipment',
      'minBillingMode': 'min_hours',
      'minHours': 3,
      'rates': {'hourly': 100, 'half_day': 350},
    },
  };

  test(
      'Kolkata slot, partial stock, fee, minimum bill and turnaround boundaries',
      () {
    final now = DateTime.utc(2026, 1, 1);
    final start = DateTime.utc(2026, 1, 2, 10);
    final quote = RentalCustomerQuote(
      item: {
        ...item,
        'bookedRanges': [
          {
            'start': '2026-01-02T03:00:00Z',
            'end': '2026-01-02T04:00:00Z',
            'quantity': 3
          },
          {
            'start': '2026-01-02T05:00:00Z',
            'end': '2026-01-02T07:00:00Z',
            'quantity': 1
          },
        ]
      },
      start: start,
      hours: 1.5,
      quantity: 2,
      delivery: true,
      mode: 'hourly',
    );
    expect(quote.startInstant, DateTime.utc(2026, 1, 2, 4, 30));
    expect(quote.endInstant, DateTime.utc(2026, 1, 2, 6));
    expect(quote.available, 2);
    expect(quote.validate(now), isNull);
    expect(quote.validate(quote.startInstant), contains('future'));
    expect(quote.billedAs, contains('Minimum'));
    expect(quote.rent, 600);
    expect(quote.total, 880);
  });

  test(
      'booking rules apply to each day, pickup, return, overrides and input bounds',
      () {
    final start = DateTime.utc(2026, 1, 2, 10);
    String? error(
            {double hours = 3,
            int quantity = 1,
            Map<String, dynamic> extra = const {}}) =>
        RentalCustomerQuote(
                item: {...item, ...extra},
                start: start,
                hours: hours,
                mode: 'hourly',
                quantity: quantity)
            .validate(DateTime.utc(2026, 1, 1));
    expect(error(hours: 2.25), contains('half-hour'));
    expect(error(hours: 8784.5), contains('366'));
    expect(error(quantity: 4), contains('quantity'));
    expect(error(extra: {'availableFrom': '2026-01-03'}),
        contains('listing period'));
    expect(error(hours: 24, extra: {'availableUntil': '2026-01-02'}),
        contains('listing period'));
    expect(
        error(hours: 48, extra: {
          'availableWeekdays': [5, 7]
        }),
        contains('closed'));
    expect(error(extra: {'slotStartMinute': 620, 'slotEndMinute': 800}),
        contains('opening hours'));
    expect(error(extra: {'slotStartMinute': 540, 'slotEndMinute': 720}),
        contains('opening hours'));
    expect(
        error(extra: {
          'bookedRanges': [
            {
              'start': '2026-01-01T18:30:00Z',
              'end': '2026-01-02T18:30:00Z',
              'quantity': 3,
              'isOverride': true
            }
          ]
        }),
        contains('different time'));
  });

  Future<void> open(WidgetTester tester, Map<String, dynamic> listing,
      void Function(RequestOptions, RequestInterceptorHandler) send) async {
    await tester.binding.setSurfaceSize(const Size(340, 690));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio()..interceptors.add(InterceptorsWrapper(onRequest: send));
    await tester.pumpWidget(ProviderScope(
        overrides: [
          currentUserProvider.overrideWith(
              (_) async => User(id: 'u', name: 'Alex', phone: '9000001234')),
          currentAddressProvider.overrideWith((_) => 'Home, Market Road'),
          rentalsRepositoryProvider.overrideWithValue(RentalsRepository(dio)),
        ],
        child: MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                RentalCustomerCheckout(item: listing),
                          )),
                      child: const Text('Open checkout')))),
        )));
    await tester.tap(find.text('Open checkout'));
    await tester.pumpAndSettle();
    expect(find.textContaining('9000001234'), findsNothing);
    expect(find.textContaining('•••• 1234'), findsOneWidget);
  }

  testWidgets(
      'self-drive requires consent, sends once and displays the actual payment hold',
      (tester) async {
    final responses = Completer<void>();
    final calls = <RequestOptions>[];
    await open(tester, {
      'id': 'car',
      'name': 'City car',
      'quantity': 1,
      'rentalTerms': {
        'track': 'vehicle',
        'rentalMode': 'self_drive',
        'blackPlateConfirmed': true,
        'licence': '2 years of experience',
        'nightHaltRate': 100,
        'rates': {'4h_40km': 1200, '8h_80km': 1900},
      },
    }, (request, handler) async {
      calls.add(request);
      await responses.future;
      handler.resolve(Response(requestOptions: request, data: {
        'id': 'booking-1',
        'code': 'GX-001',
        'status': 'TEMP_HOLD',
        'holdExpiresAt': '2026-01-01T12:00:00Z',
        'advanceAmount': '380.00',
        'totalPrice': '1900.00',
        'startTime': request.data['startTime'],
        'endTime': request.data['endTime'],
      }));
    });
    final button = find.byType(GxButton);
    expect(tester.widget<GxButton>(button).onTap, isNull);
    expect(find.textContaining('Night halt'), findsNothing);
    final slab = find.textContaining('8 h / 80 km ·');
    await tester.ensureVisible(slab);
    await tester.tap(slab);
    await tester.pumpAndSettle();
    final consent = find.byType(CheckboxListTile);
    await tester.ensureVisible(consent);
    await tester.pumpAndSettle();
    await tester.tap(consent);
    await tester.pumpAndSettle();
    final submit = tester.widget<GxButton>(button).onTap!;
    submit();
    submit();
    await tester.pump();
    responses.complete();
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    final body = calls.single.data as Map;
    expect(body['licenceConfirmed'], true);
    expect(body['pricingMode'], '8h_80km');
    expect(body['nightHalt'], isNull);
    expect(body['phone'], isNull);
    expect(
        DateTime.parse(body['endTime'])
            .difference(DateTime.parse(body['startTime'])),
        const Duration(hours: 8));
    expect(find.text('Slot held'), findsOneWidget);
    expect(find.text('₹380'), findsOneWidget);
    expect(find.text('1 Jan 2026, 5:30 PM IST'), findsOneWidget);
    await tester.ensureVisible(find.text('Find more rentals'));
    await tester.tap(find.text('Find more rentals'));
    await tester.pumpAndSettle();
    expect(find.text('Open checkout'), findsOneWidget);
  });

  testWidgets(
      'equipment checkout sends quantity, selected package, account address and slot',
      (tester) async {
    RequestOptions? sent;
    await open(tester, item, (request, handler) {
      sent = request;
      handler.resolve(Response(requestOptions: request, data: {
        'id': 'booking-2',
        'code': 'GX-002',
        'status': 'PENDING_OWNER_CONFIRMATION',
        'startTime': request.data['startTime'],
        'endTime': request.data['endTime'],
        'totalPrice': '1680.00',
        'quantity': 2,
      }));
    });
    final slab = find.textContaining('Half day (4 h) ·');
    await tester.ensureVisible(slab);
    await tester.tap(slab);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '4.5');
    await tester.enterText(find.byType(TextFormField).last, '2');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Request delivery'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Request delivery'));
    await tester.pumpAndSettle();
    expect(find.text('Home, Market Road'), findsOneWidget);
    expect(find.text('₹1,680'), findsOneWidget);
    await tester.tap(find.text('Request booking'));
    await tester.pumpAndSettle();
    expect(sent?.path, '/rentals/equipment/reserve');
    final body = sent!.data as Map;
    expect(body['pricingMode'], 'half_day');
    expect(body['quantity'], 2);
    expect(body['fulfillment'], 'DELIVERY');
    expect(body['deliveryAddress'], 'Home, Market Road');
    expect(body['licenceConfirmed'], isNull);
    expect(
        DateTime.parse(body['endTime'])
            .difference(DateTime.parse(body['startTime'])),
        const Duration(minutes: 270));
    expect(find.text('Request GX-002'), findsOneWidget);
    expect(find.text('Pending owner confirmation'), findsOneWidget);
  });
}
