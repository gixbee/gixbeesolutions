import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/hall_bookings_screen.dart';
import 'package:gixbee/features/events/hall_customer_model.dart';
import 'package:gixbee/repositories/events_repository.dart';

typedef _Plan = Map<String, dynamic>;

_Plan _hall(String id, {String? status}) => {
      'id': id,
      'eventType': 'Wedding',
      'guestCount': 150,
      'location': 'Kochi',
      'targetBusinessId': 'venue',
      'isCustomer': true,
      'startTime': '2099-02-14T03:30:00Z',
      'endTime': '2099-02-14T08:30:00Z',
      'serviceRequest': {
        'kind': 'HALL',
        'hallId': 'hall-$id',
        'hallName': 'Hall $id',
        'providerName': 'Venue',
        'estimate': 9000,
        'withAc': false,
        'slot': 'Morning',
      },
      if (status != null)
        'hallQuote': {
          'id': 'quote-$id',
          'status': status,
          'amount': 10000,
          'expiresAt': '2099-02-12T08:30:00Z',
        },
    };

class _Repo extends EventsRepository {
  _Repo(this.items) : super(Dio());
  final List<_Plan> items;
  final List<String> operations = [];
  String? checkedDay;
  bool available = true;

  @override
  Future<_Plan> hallDetails(String hallId, String day) async {
    expect(hallId, 'hall-A');
    checkedDay = day;
    return {
      'hallId': hallId,
      'businessId': 'venue',
      'slots': [
        {
          'start': '${day}T03:30:00Z',
          'end': '${day}T08:30:00Z',
          'available': available,
          'offer': {'id': 'morning', 'offerNoAc': true, 'priceNoAc': 10000},
        },
      ]
    };
  }

  @override
  Future<List<_Plan>> plans({String? businessId}) async => items;
  @override
  Future<_Plan> detail(String id) async =>
      items.singleWhere((p) => p['id'] == id);
  @override
  Future<void> cancel(String id) async {
    operations.add('withdraw $id');
    (await detail(id))['cancelledAt'] = '2027-01-02T11:00:00Z';
  }

  @override
  Future<void> action(String quoteId, String action,
      [_Plan data = const {}]) async {
    operations.add('$action $quoteId ${data['updatedAt']}');
    final plan = items.singleWhere((p) => p['hallQuote']['id'] == quoteId);
    if (action == 'request-reschedule') {
      expect(data['requestedDate'], checkedDay);
      plan['serviceRequest']['rescheduleRequest'] = {'date': checkedDay};
      plan['quotes'].last['updatedAt'] = 'v3';
    } else if (action == 'withdraw-reschedule') {
      plan['serviceRequest'].remove('rescheduleRequest');
    }
    plan['hallQuote']['status'] = 'CONFIRMED';
    plan['quotes'].last['status'] = 'CONFIRMED';
  }
}

Future<void> _show(WidgetTester tester, _Repo repo, {String? id}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 720);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(ProviderScope(
    overrides: [eventsRepositoryProvider.overrideWithValue(repo)],
    child: MaterialApp(
        home: id == null
            ? const HallBookingsScreen()
            : HallBookingDetailsScreen(planId: id)),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  if (find.text(text).evaluate().isEmpty) {
    await tester.scrollUntilVisible(find.text(text), 160,
        scrollable: find.byType(Scrollable).first);
  }
  await tester.ensureVisible(find.text(text));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  _Plan confirmedPlan({bool cancelling = false}) {
    final plan =
        _hall('A', status: cancelling ? 'CANCEL_REQUESTED' : 'CONFIRMED');
    plan['serviceRequest']['slotId'] = 'morning';
    plan['quotes'] = [
      {
        ...plan['hallQuote'] as Map,
        'serviceType': 'HALL',
        'businessId': 'venue',
        'updatedAt': 'v2',
        if (cancelling) 'cancellationRequestedByMe': true,
      }
    ];
    return plan;
  }

  testWidgets(
      'check availability, request a new date and withdraw it without changing the original booking',
      (tester) async {
    final plan = confirmedPlan();
    final repo = _Repo([plan])..available = false;
    await _show(tester, repo, id: 'A');
    await _tap(tester, 'Request reschedule');
    await _tap(tester, 'Requested date');
    await tester.tap(find.byIcon(Icons.chevron_right_rounded).last);
    await tester.pumpAndSettle();
    await _tap(tester, '15');
    await _tap(tester, 'Confirm date');
    expect(find.textContaining('unavailable on this date'), findsOneWidget);
    expect(find.text('Send reschedule request'), findsNothing);
    final today = HallCustomerModel.today();
    final next = DateTime(today.year, today.month + 1, 15);
    expect(repo.checkedDay, next.toIso8601String().split('T').first);
    repo.available = true;
    await tester.tap(find.byIcon(Icons.calendar_today_outlined));
    await tester.pumpAndSettle();
    await _tap(tester, '16');
    await _tap(tester, 'Confirm date');
    await _tap(tester, 'Send reschedule request');
    expect(repo.operations, ['request-reschedule quote-A v2']);
    expect(find.text('Reschedule requested'), findsOneWidget);
    await _tap(tester, 'Withdraw change request');
    await _tap(tester, 'Confirm');
    expect(repo.operations.last, 'withdraw-reschedule quote-A v3');
    expect(find.text('Your booking is confirmed.'), findsOneWidget);
    expect(plan['startTime'], '2099-02-14T03:30:00Z');
  });

  testWidgets(
      'only the requesting customer can withdraw a pending cancellation',
      (tester) async {
    final plan = confirmedPlan(cancelling: true);
    final repo = _Repo([plan]);
    plan['quotes'].last['cancellationRequestedByMe'] = false;
    await _show(tester, repo, id: 'A');
    expect(find.text('Review proposal'), findsOneWidget);
    expect(find.text('Withdraw change request'), findsNothing);
    plan['quotes'].last['cancellationRequestedByMe'] = true;
    await tester.tap(find.byTooltip('Refresh status'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Withdraw change request');
    await _tap(tester, 'Confirm');
    expect(repo.operations, ['withdraw-cancel quote-A v2']);
    expect(find.text('Your booking is confirmed.'), findsOneWidget);
  });

  testWidgets(
      'Customer hall list excludes other plans, refreshes on return and preserves history',
      (tester) async {
    final repo = _Repo([
      _hall('A'),
      {..._hall('B'), 'hallStatus': 'OWNER_DECLINED'},
      {
        ..._hall('C'),
        'serviceRequest': {'kind': 'MAKEUP'}
      },
      {..._hall('D'), 'isCustomer': false},
    ]);
    await _show(tester, repo);
    expect(find.text('Waiting for the hall (1)'), findsOneWidget);
    expect(find.text('Hall A'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Booking history (1)'), 160,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Booking history (1)'), findsOneWidget);
    await _tap(tester, 'View booking');
    expect(find.text('Booking details'), findsOneWidget);
    expect(find.text('9:00 AM – 2:00 PM IST'), findsOneWidget);
    await _tap(tester, 'Withdraw request');
    expect(repo.operations, isEmpty);
    await _tap(tester, 'Confirm');
    expect(repo.operations, ['withdraw A']);
    expect(find.text('Cancelled'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('No upcoming bookings'), -160,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('No upcoming bookings'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Booking history (2)'), 160,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Booking history (2)'), findsOneWidget);
    expect(find.text('Declined'), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Review and accept only the quoted revision and amount',
      (tester) async {
    final plan = _hall('A', status: 'OFFERED');
    plan['quotes'] = [
      {
        'serviceType': 'HALL',
        'businessId': 'venue',
        'id': 'old',
        'status': 'DECLINED',
        'amount': 8000
      },
      {
        ...plan['hallQuote'] as Map,
        'serviceType': 'HALL',
        'businessId': 'venue',
        'updatedAt': 'v2',
        'inclusions': 'Reception seating',
        'cancellationTerms': 'See agreement'
      },
    ];
    final repo = _Repo([plan]);
    await _show(tester, repo, id: 'A');
    expect(find.text('Hall quote · ₹10,000'), findsOneWidget);
    await _tap(tester, 'Accept quote');
    expect(repo.operations, isEmpty);
    await _tap(tester, 'Confirm');
    expect(repo.operations, ['accept quote-A v2']);
    expect(find.text('Your booking is confirmed.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Reported advances are never shown as verified or requested twice',
      (tester) async {
    final plan = _hall('A', status: 'CONFIRMED')
      ..['hallAdvance'] = {
        'id': 'advance',
        'amount': 2500,
        'reportStatus': 'REPORTED',
        'reportedAt': '2099-02-11T03:30:00Z',
      };
    final repo = _Repo([plan]);
    await _show(tester, repo, id: 'A');
    expect(find.text('Waiting for payment verification'), findsOneWidget);
    expect(find.text('Report advance paid'), findsNothing);
    expect(find.text('Advance confirmed'), findsNothing);
    plan['hallAdvance']['completedAt'] = '2099-02-11T08:30:00Z';
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(find.text('Balance to arrange with the hall'), findsOneWidget);
    expect(find.text('₹7,500'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
