import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:gixbee/features/events/event_plan_detail_screen.dart';
import 'package:gixbee/features/hall_owner/hall_enquiries_inbox_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';

void main() {
  final venue = Business(
      id: 'venue',
      name: 'Venue',
      type: 'SERVICE',
      serviceType: 'HALL',
      ownerId: 'owner',
      status: 'VERIFIED');
  final year = DateTime.now().year + 1;
  final notice = find.text('Pending date change · 4 Feb $year');

  Future<void> open(WidgetTester t, Widget home,
      {bool customer = false,
      String status = 'CONFIRMED',
      bool readOnly = false}) async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      expect(o.method, 'GET');
      final start = '$year-01-20T03:30:00Z';
      final end = '$year-01-20T08:30:00Z';
      final enquiry = {
        'id': 'enquiry',
        'eventPlanId': 'plan',
        'businessId': venue.id,
        'assignedHallId': 'hall',
        'hallName': 'Grand Hall',
        'eventType': 'Wedding',
        'guestCount': 150,
        'startTime': start,
        'endTime': end,
        'status': 'CUSTOMER_ACCEPTED',
        'readOnly': readOnly,
      };
      final Object data = switch (o.path) {
        '/businesses/venue/hall-enquiries' => [enquiry],
        '/businesses/venue/offline-bookings' => [],
        '/events/plan' => {
            'id': 'plan',
            'isCustomer': customer,
            'services': ['HALL'],
            'startTime': start,
            'endTime': end,
            'guestCount': 150,
            'location': 'Kottayam',
            'eventType': 'Wedding',
            if (!customer) ...{
              'hallEnquiries': [enquiry],
              'customerContact': {
                'name': 'Anu',
                'phoneNumber': '+919876543210'
              },
            },
            'serviceRequest': {
              'kind': 'HALL',
              'hallName': 'Grand Hall',
              'slot': 'Morning',
              'withAc': true,
              'estimate': 50000,
              'rescheduleRequest': {
                'date': '$year-02-04',
                'requestedAt': '$year-01-03T05:00:00Z'
              },
            },
            'quotes': [
              {
                'id': 'quote',
                'businessId': venue.id,
                'businessName': venue.name,
                'serviceType': 'HALL',
                'status': status,
                'amount': 50000
              },
            ],
          },
        '/events/quotes/quote/milestones' => [],
        _ => fail('Unexpected request ${o.path}'),
      };
      h.resolve(Response(requestOptions: o, data: data));
    }));
    await t.pumpWidget(ProviderScope(overrides: [
      dioProvider.overrideWithValue(dio),
      myBusinessesProvider.overrideWith((ref) async => [venue]),
    ], child: MaterialApp(home: home)));
    await t.pumpAndSettle();
  }

  testWidgets(
      'accepted enquiries open the pending date beside the active booking',
      (t) async {
    await open(t, HallEnquiriesInboxScreen(business: venue));
    expect(find.text('Booking accepted'), findsOneWidget);
    expect(find.text('Reassign hall'), findsNothing);
    await t.ensureVisible(find.text('Open quote / booking details'));
    await t.tap(find.text('Open quote / booking details'));
    await t.pumpAndSettle();
    expect(notice, findsOneWidget);
    expect(find.textContaining('The current booking is still active.'),
        findsOneWidget);
    expect(find.textContaining('Contact the customer'), findsOneWidget);
    expect(find.text('Grand Hall · Morning · With AC'), findsOneWidget);
  });

  testWidgets('read-only staff cannot open an accepted booking', (t) async {
    await open(t, HallEnquiriesInboxScreen(business: venue), readOnly: true);
    expect(find.textContaining('View-only access'), findsOneWidget);
    expect(find.text('Open quote / booking details'), findsNothing);
  });

  const update = EventPlanDetailScreen(planId: 'plan');
  testWidgets('owner event update links include the requested date', (t) async {
    await open(t, update);
    expect(notice, findsOneWidget);
  });

  testWidgets('customer event links omit the owner reminder', (t) async {
    await open(t, update, customer: true);
    expect(find.text('Grand Hall · Morning · With AC'), findsOneWidget);
    expect(notice, findsNothing);
  });

  testWidgets('closed bookings no longer show a pending date', (t) async {
    await open(t, update, status: 'COMPLETED');
    expect(find.text('Grand Hall · Morning · With AC'), findsOneWidget);
    expect(notice, findsNothing);
  });
}
