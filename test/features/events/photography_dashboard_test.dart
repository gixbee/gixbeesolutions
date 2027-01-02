import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/events/photography_dashboard.dart';
import 'package:gixbee/features/events/photography_studio_model.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/repositories/events_repository.dart';
import 'package:gixbee/shared/models/business.dart';

final _now = DateTime.now().toUtc();
String _time(int hours) => _now.add(Duration(hours: hours)).toIso8601String();
StudioRow _session(String title, int start) => {
      'title': title,
      'startAt': _time(start),
      'endAt': _time(start + 2),
    };
StudioRow _request() => {
      'id': 'request',
      'services': ['PHOTOGRAPHY'],
      'customerName': 'Anjali',
      'eventType': 'Wedding',
      'location': 'Kochi',
      'createdAt': _time(-2),
      'startTime': _time(48),
      'endTime': _time(50),
      'targetBusinessId': 'studio',
    };
StudioRow _booking() => {
      'id': 'shoot',
      'source': 'offline',
      'businessId': 'studio',
      'createdAt': _time(-72),
      ..._session('Celebration', 6),
      'details': <String, dynamic>{
        'bookingId': 'shoot',
        'bookingState': 'confirmed',
        'client': 'Manu',
        'phone': '9999999999',
        'service': 'PHOTOGRAPHY',
        'revision': 2,
        'total': 5000,
        'paid': 2000,
        'schedule': [_session('Ceremony', 6), _session('Reception', 50)],
      },
    };

class _StudioFixture {
  final writes = <RequestOptions>[];
  final reads = <String>[];
  final request = _request();
  final booking = _booking();
  bool locked = false, empty = false, fail = false;
  Future<void> mount(
    WidgetTester tester, {
    bool verified = true,
    bool units = false,
    StudioFilter? filter,
    double width = 320,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 750));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final b = Business(
      id: 'studio',
      ownerId: 'owner',
      name: 'Green Studio',
      type: 'SERVICE',
      serviceType: 'PHOTOGRAPHY',
      status: verified ? 'VERIFIED' : 'PENDING',
    );
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (req, h) {
            Object result = [];
            final details = booking['details'] as Map;
            if (req.method == 'GET') {
              reads.add(req.path);
              if (req.path.contains('catalogues')) {
                result = {
                  'revision': 3,
                  'catalogue': {
                    'serviceAreaIds': [if (!empty) 'city'],
                    'items': [
                      if (!empty)
                        {
                          'id': 'p',
                          'kind': 'PACKAGE',
                          'name': 'Gold package',
                          'active': true,
                          'price': 5000,
                        },
                    ],
                    'photos': [],
                  },
                };
              } else if (req.path.endsWith('/inbox')) {
                expect(req.queryParameters,
                    {'businessId': 'studio', 'studio': true});
                result = [request];
              } else if (req.path.endsWith('/overview')) {
                expect(req.queryParameters['studio'], true);
                if (locked) {
                  h.reject(
                    DioException(
                      requestOptions: req,
                      response: Response(requestOptions: req, statusCode: 403),
                    ),
                  );
                  return;
                }
                result = [
                  booking,
                  {...booking, 'id': 'reception'},
                  {'source': 'online', 'id': 'request'},
                ];
              }
            } else {
              writes.add(req);
              if (fail) {
                h.reject(
                  DioException(
                    requestOptions: req,
                    response: Response(
                      requestOptions: req,
                      statusCode: 409,
                      data: {'message': 'Booking changed'},
                    ),
                  ),
                );
                return;
              }
              if (req.path.endsWith('/decline')) {
                request['photographyDeclined'] = true;
              }
              if (req.method == 'DELETE') {
                booking['cancelledAt'] = _time(0);
              }
              if (req.path.endsWith('/action')) {
                final data = req.data as Map;
                if (data['action'] == 'receipt') {
                  details['paid'] += data['amount'];
                }
                if (data['action'] == 'refund') {
                  details['refunded'] = data['amount'];
                }
                if (data['action'] == 'confirm') {
                  details['bookingState'] = 'confirmed';
                }
                if (data['action'] == 'delivery') {
                  details['delivery'] = data;
                }
                if (data['action'] == 'complete') {
                  details['bookingState'] = 'completed';
                }
                details['revision']++;
              }
              result = {'ok': true};
            }
            h.resolve(
              Response(requestOptions: req, statusCode: 200, data: result),
            );
          },
        ),
      );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
          myBusinessesProvider.overrideWith((ref) async => [b]),
          myOperatorAccessProvider.overrideWith((ref) async => []),
          hasUnreadNotificationsProvider.overrideWith((ref) async => false),
        ],
        child: MaterialApp(
          home: units
              ? const BusinessUnitDashboard()
              : filter == null
                  ? PhotographyDashboard(business: b)
                  : PhotographyBookingsScreen(
                      business: b, initialFilter: filter),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, String label) async {
  final target = find.text(label);
  if (target.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      target,
      190,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 15,
    );
  }
  await t.ensureVisible(target.last);
  await t.pumpAndSettle();
  await t.tap(target.last);
  await t.pumpAndSettle();
}

void main() {
  test(
      'Rescheduled calendar slots replace the enquiry time and expired holds stay in history',
      () {
    final release = _time(-1);
    final hold = _booking()..['cancelledAt'] = release;
    (hold['details'] as StudioRow)
        .addAll({'bookingState': 'hold', 'holdUntil': release});
    final entries = StudioBooking.collect('studio', [
      _request()..['lastQuote'] = {'status': 'CONFIRMED', 'amount': 9000}
    ], [
      {
        ..._session('Wedding', 10),
        'source': 'gixbee',
        'planId': 'request',
        'status': 'CONFIRMED'
      },
      hold,
    ]);
    expect(entries, hasLength(2));
    expect(entries.first.sessions.single.start, studioTime(_time(10)));
    expect(entries.first.total, 9000);
    expect(entries.last.state, 'expired');
    expect(entries.last.matches(StudioFilter.history), true);
  });

  testWidgets('Requests shortcut, upcoming and all use one booking index',
      (t) async {
    final f = _StudioFixture();
    await f.mount(t, units: true);
    await _tap(t, 'Requests');
    expect(find.text('Wedding'), findsOneWidget);
    await _tap(t, 'Upcoming (1)');
    expect(find.text('Wedding'), findsNothing);
    await _tap(t, 'All (2)');
    expect(find.text('Celebration'), findsOneWidget);
    expect(find.text('Wedding'), findsOneWidget);
    expect(f.reads.where((p) => p.endsWith('/overview')), hasLength(1));
    expect(f.writes, isEmpty);
  });

  testWidgets(
      'Studio settings and the customer preview are read-only until an owner edits',
      (t) async {
    final f = _StudioFixture();
    await f.mount(t, width: 390);
    await _tap(t, 'Business settings');
    expect(find.text('Studio profile'), findsOneWidget);
    expect(find.text('Portfolio'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await _tap(t, 'View customer listing');
    await _tap(t, 'Gold package');
    expect(find.text('Initiate Interest'), findsNothing);
    expect(f.writes, isEmpty);
  });

  test(
    'Separate studio records and sessions, keep one balance and apply the hold deadline',
    () {
      final booking = _booking();
      final details = booking['details'] as Map;
      details['bookingState'] = 'hold';
      details['holdUntil'] = _time(2);
      final rows = [
        booking,
        {...booking, 'id': 'reception'},
        {...booking, 'id': 'other', 'businessId': 'other'},
        {...booking, 'title': 'Unavailable'},
      ];
      final online = [
        _request(),
        {..._request(), 'id': 'other', 'targetBusinessId': 'other'},
        {
          ..._request(),
          'id': 'hall',
          'services': ['HALL'],
        },
      ];
      final entries = StudioBooking.collect(
        'studio',
        online,
        rows,
        asOf: studioTime(_time(1)),
      );
      expect(entries.length, 2);
      expect(entries.last.hold, true);
      expect(entries.last.sessions.length, 2);
      expect(entries.last.due, 3000);
      expect(
        StudioBooking.collect(
          'studio',
          [],
          rows,
          asOf: studioTime(_time(2)),
        ).single.state,
        'expired',
      );
      expect(
        studioTime('2026-12-31T19:00:00Z'),
        DateTime.utc(2027, 1, 1, 0, 30),
      );
    },
  );
  test(
    'Payment verification, fulfilment and completed history are independent',
    () {
      final quote = {
        'status': 'CONFIRMED',
        'amount': 5000,
        'paidAmount': 2000,
        'vendorReceivedAt': _time(-24),
        'deliveryCount': 2,
        'deliveredCount': 1,
        'milestones': [
          {'reportStatus': 'REPORTED'},
        ],
      };
      StudioBooking read() => StudioBooking.collect('studio', [
            {
              ..._request(),
              'startTime': _time(-24),
              'endTime': _time(-20),
              'lastQuote': quote,
            },
          ], []).single;
      expect(read().reviewPayment, true);
      expect(read().matches(StudioFilter.production), true);
      expect(read().due, 3000);
      quote.addAll({'milestones': [], 'paidAmount': 5000, 'deliveredCount': 2});
      expect(read().task, 'Close finished bookings');
      quote['status'] = 'COMPLETED';
      expect(read().matches(StudioFilter.history), true);
      expect(read().task, isNull);
    },
  );
  testWidgets(
    'Verified owner opens the studio, reviews and declines only the chosen request',
    (t) async {
      final f = _StudioFixture();
      await f.mount(t, units: true, width: 390);
      await _tap(t, 'Manage');
      expect(find.text('Accepting inquiries'), findsOneWidget);
      await _tap(t, 'Requests');
      expect(find.text('Requests (1)'), findsOneWidget);
      await _tap(t, 'Wedding');
      expect(find.text('Prepare quote'), findsOneWidget);
      await _tap(t, 'Decline request');
      expect(f.writes, isEmpty);
      await _tap(t, 'Decline request');
      expect(
        f.writes.single.path,
        '/events/vendor/photography/studio/requests/request/decline',
      );
      expect(find.text('Declined'), findsOneWidget);
    },
  );
  testWidgets('Unverified businesses make no studio requests', (t) async {
    final f = _StudioFixture();
    await f.mount(t, verified: false);
    expect(
      find.textContaining('Complete business verification'),
      findsOneWidget,
    );
    expect(f.reads, isEmpty);
  });
  testWidgets('Calendar lock preserves the inquiry list and setup reminder', (
    t,
  ) async {
    final f = _StudioFixture()
      ..locked = true
      ..empty = true;
    await f.mount(t);
    await _tap(t, 'Set up later');
    expect(find.byIcon(Icons.lock_outline), findsWidgets);
    expect(find.text('Service areas required'), findsOneWidget);
    await _tap(t, 'Requests');
    expect(find.text('Wedding'), findsOneWidget);
  });

  testWidgets(
    'Search and source filters retain a single card for a multi-day booking',
    (t) async {
      final f = _StudioFixture();
      await f.mount(t, filter: StudioFilter.all);
      expect(find.text('Celebration'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, '999999');
      await t.pumpAndSettle();
      expect(find.text('Wedding'), findsNothing);
      expect(find.text('2 sessions'), findsOneWidget);
      await t.tap(find.byTooltip('Clear search'));
      await t.pumpAndSettle();
      await _tap(t, 'Filters');
      await _tap(t, 'All sources');
      await _tap(t, 'Online');
      await _tap(t, 'Filters · Applied');
      expect(find.text('Celebration'), findsNothing);
      expect(find.text('Wedding'), findsOneWidget);
      expect(f.writes, isEmpty);
    },
  );
  testWidgets(
    'Receipt validates amount, uses the current revision, updates due and supports a separate refund',
    (t) async {
      final f = _StudioFixture();
      await f.mount(t, filter: StudioFilter.upcoming);
      await _tap(t, 'Celebration');
      await _tap(t, 'Record payment');
      await t.enterText(find.byType(TextFormField).first, '5001');
      await _tap(t, 'Record payment');
      expect(f.writes, isEmpty);
      await t.enterText(find.byType(TextFormField).first, '1000');
      await _tap(t, 'Record payment');
      expect(
        f.writes.single.path,
        '/events/vendor/calendar/studio/photography/shoot/action',
      );
      expect(f.writes.single.data, {
        'action': 'receipt',
        'revision': 2,
        'amount': 1000,
        'method': 'cash',
      });
      expect(find.text('Balance due · ₹2,000'), findsOneWidget);
      await _tap(t, 'Cancel booking');
      await _tap(t, 'Cancel booking');
      expect(f.writes.last.method, 'DELETE');
      await _tap(t, 'Record refund');
      await t.enterText(find.byType(TextFormField).first, '3000');
      await _tap(t, 'Record refund');
      expect(f.writes.last.data, {
        'action': 'refund',
        'revision': 3,
        'amount': 3000,
        'method': 'cash',
      });
      expect(find.text('Record refund'), findsNothing);
      expect(find.text('Refunded · ₹3,000'), findsOneWidget);
    },
  );
  testWidgets('A hold only moves to confirmed after the server succeeds', (
    t,
  ) async {
    final f = _StudioFixture()..fail = true;
    (f.booking['details'] as StudioRow).addAll({
      'bookingState': 'hold',
      'holdUntil': _time(1),
    });
    await f.mount(t, filter: StudioFilter.waiting, width: 390);
    await _tap(t, 'Celebration');
    await _tap(t, 'Confirm booking');
    await _tap(t, 'Confirm');
    expect(find.text('Temporary hold'), findsOneWidget);
    f.fail = false;
    await _tap(t, 'Confirm booking');
    await _tap(t, 'Confirm');
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.text('Confirm booking'), findsNothing);
    expect(f.writes.last.data, {'action': 'confirm', 'revision': 2});
  });
  testWidgets(
    'Completion is offered after the final session, full payment and delivery',
    (t) async {
      final f = _StudioFixture();
      (f.booking['details'] as StudioRow).addAll({
        'schedule': [_session('Ceremony', -4)],
        'paid': 5000,
      });
      await f.mount(t, filter: StudioFilter.production, width: 400);
      await _tap(t, 'Celebration');
      expect(find.text('Complete booking'), findsNothing);
      await _tap(t, 'Update delivery');
      await _tap(t, 'Pending');
      await _tap(t, 'Delivered');
      await _tap(t, 'Save');
      expect(f.writes.single.data['phase'], 'delivered');
      await _tap(t, 'Complete booking');
      await _tap(t, 'Complete');
      expect(f.writes.last.data, {'action': 'complete', 'revision': 3});
      expect(find.text('Completed'), findsOneWidget);
    },
  );
}
