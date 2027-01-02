import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:gixbee/features/events/hall_customer_flow_screen.dart';
import 'package:gixbee/features/events/hall_customer_model.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/events_repository.dart';
import 'package:gixbee/shared/models/user.dart';

void main() {
  const hallId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const businessId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  const cityId = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  const planId = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  late DateTime day;
  late String start, end;

  setUp(() {
    day = DateUtils.addDaysToDate(HallCustomerModel.today(), 40);
    start = DateTime.utc(day.year, day.month, day.day, 3, 30).toIso8601String();
    end = DateTime.utc(day.year, day.month, day.day, 8, 30).toIso8601String();
  });

  void phone(WidgetTester t, Size size) {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
  }

  final overview = <String, dynamic>{
    'hallId': hallId,
    'businessId': businessId,
    'businessName': 'Hall Center',
    'hallName': 'Grand Hall',
    'location': 'Kottayam',
    'spaceType': 'indoor',
    'coverImageUrl': null,
  };

  Map<String, dynamic> detail() => {
        ...overview,
        'cityId': cityId,
        'package': {
          'capacity': {'seat': 500, 'dine': 300, 'rooms': 2},
          'facilities': ['AC', 'Stage'],
          'payment': {
            'advanceType': 'fixed',
            'advanceFixed': 10000,
            'advancePct': 0,
            'fullDueDays': 5,
          },
          'cancelRules': [
            {
              'minDaysBeforeEvent': 30,
              'maxDaysBeforeEvent': null,
              'deductionPercent': 10
            },
          ],
        },
        'parking': {'car': 90, 'bike': 130},
        'photos': <String>[],
        'slots': [
          {
            'start': start,
            'end': end,
            'available': true,
            'offer': {
              'id': 'morning',
              'label': 'Morning',
              'hallFrom': '09:00',
              'hallTo': '14:00',
              'offerNoAc': true,
              'offerAc': true,
              'priceNoAc': 49500,
              'priceAc': 60000,
              'listPriceNoAc': 55000,
              'listPriceAc': 75000,
              'discountNoAcPct': 10,
              'discountAcPct': 20,
              'acUsage': 'partial',
              'acHours': 2.5,
              'acTiming': 'fixed',
              'acFrom': '10:00',
              'acTo': '12:30',
            },
          },
          {
            'start': start,
            'end': end,
            'available': false,
            'offer': {
              'id': 'evening',
              'label': 'Evening',
              'offerNoAc': true,
              'priceNoAc': 55000
            },
          },
        ],
      };

  final reads = <String>[];
  final sent = <Map<String, dynamic>>[];
  late bool blocked;
  late int acPrice;
  setUp(() {
    reads.clear();
    sent.clear();
    blocked = false;
    acPrice = 60000;
  });

  Future<void> open(WidgetTester t, Widget home,
      {Size size = const Size(440, 960)}) async {
    phone(t, size);
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      Object data;
      if (o.method == 'GET' && o.path == '/halls/$hallId/customer') {
        final requested = o.queryParameters['day'] as String;
        reads.add(requested);
        final hall = detail();
        hall['slots'][0]['offer']['priceAc'] = acPrice;
        if (blocked || requested != day.toIso8601String().split('T').first) {
          hall['slots'][0]['available'] = false;
        }
        data = hall;
      } else if (o.method == 'GET' && o.path == '/halls/saved') {
        data = [];
      } else if (o.method == 'POST' && o.path == '/events') {
        sent.add(Map<String, dynamic>.from(o.data as Map));
        data = {'id': planId};
      } else if (o.method == 'GET' && o.path == '/events/$planId') {
        data = {
          ...sent.single,
          'id': planId,
          'isCustomer': true,
          'serviceRequest': {
            ...sent.single['serviceRequest'] as Map,
            'kind': 'HALL',
            'hallName': 'Grand Hall',
            'slot': 'Morning',
            'estimate': acPrice,
          },
        };
      } else {
        fail('Unexpected ${o.method} ${o.path}');
      }
      h.resolve(Response(requestOptions: o, data: data));
    }));
    await t.pumpWidget(ProviderScope(overrides: [
      eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
      currentUserProvider.overrideWith((ref) async =>
          User(id: 'customer', name: 'Anu', phone: '+919876543210')),
    ], child: MaterialApp(home: home)));
    await t.pumpAndSettle();
  }

  final withoutAc = find.byKey(const ValueKey('hall-slot-morning|false'));
  final withAc = find.byKey(const ValueKey('hall-slot-morning|true'));
  final review = find.widgetWithText(FilledButton, 'Review booking');

  Future<void> tap(WidgetTester t, Finder target,
      {bool reverse = false}) async {
    await t.pumpAndSettle();
    if (reverse) {
      t
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await t.pumpAndSettle();
    }
    if (target.evaluate().isEmpty) {
      await t.scrollUntilVisible(target, 180,
          scrollable: find.byType(Scrollable).first);
    }
    if (target.hitTestable().evaluate().isEmpty) await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  HallCustomerSlotsScreen slots({int? maxPrice}) => HallCustomerSlotsScreen(
        hall: overview,
        cityId: cityId,
        eventType: 'Wedding',
        date: day,
        guests: 200,
        acPreference: 'ac',
        maxPrice: maxPrice,
      );

  testWidgets('hall profile, package prices and review use the selected venue',
      (t) async {
    await open(
        t,
        HallCustomerProfileScreen(
            hall: overview,
            cityId: cityId,
            eventType: 'Wedding',
            date: day,
            guests: 200,
            acPreference: 'any'));
    expect(find.text('Grand Hall'), findsOneWidget);
    expect(find.text('Seating'), findsOneWidget);
    expect(find.byTooltip('Save hall'), findsOneWidget);
    await tap(t, find.text('Choose time & price'));
    expect(find.text('Choose time & price'), findsOneWidget);
    expect(find.text('₹49,500'), findsOneWidget);
    expect(find.text('₹55,000'), findsOneWidget);
    expect(find.text('10% off'), findsOneWidget);
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.byKey(const ValueKey('hall-slot-evening|false')), findsNothing);
    expect(t.widget<FilledButton>(review).onPressed, isNull);
    await tap(t, withoutAc);
    await tap(t, review);
    expect(find.text('Review booking'), findsOneWidget);
    expect(find.text('₹49,500'), findsWidgets);
    expect(find.text('₹10,000'), findsWidgets);
    expect(find.text('₹39,500'), findsWidgets);
    expect(find.textContaining('Remaining balance'), findsWidgets);
    expect(sent, isEmpty);
  });

  testWidgets(
      'clear budget and AC filters, change date and discard stale selection',
      (t) async {
    await open(t, slots(maxPrice: 55000), size: const Size(320, 700));
    await t.scrollUntilVisible(find.text('Not in filters'), 150,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Not in filters'), findsOneWidget);
    expect(withAc, findsNothing);
    expect(withoutAc, findsNothing);
    await tap(t, find.text('Clear'), reverse: true);
    await tap(t, withAc);
    expect(t.widget<FilledButton>(review).onPressed, isNotNull);
    expect(find.textContaining('2 h 30 min AC'), findsOneWidget);
    await tap(t, find.byTooltip('Next day'), reverse: true);
    expect(reads.last,
        DateUtils.addDaysToDate(day, 1).toIso8601String().split('T').first);
    expect(withAc, findsNothing);
    expect(withoutAc, findsNothing);
    expect(review, findsNothing);
    await tap(t, find.byTooltip('Previous day'));
    expect(reads.last, reads.first);
    expect(t.widget<FilledButton>(review).onPressed, isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('review rechecks availability before creating an enquiry',
      (t) async {
    await open(t, slots());
    await tap(t, withAc);
    await tap(t, review);
    await tap(t, find.byType(Checkbox));
    blocked = true;
    final previous = reads.length;
    await tap(t, find.text('Send booking request'));
    expect(reads.length, greaterThan(previous));
    expect(sent, isEmpty);
    expect(find.text('Booking request sent'), findsNothing);
    await tap(t, find.text('Review available packages'));
    expect(withAc, findsNothing);
  });

  testWidgets('a changed rent requires a new package selection', (t) async {
    await open(t, slots());
    await tap(t, withAc);
    await tap(t, review);
    await tap(t, find.byType(Checkbox));
    acPrice = 62000;
    await tap(t, find.text('Send booking request'));
    expect(sent, isEmpty);
    await tap(t, find.text('Review available packages'));
    expect(find.text('₹62,000'), findsWidgets);
    expect(t.widget<FilledButton>(review).onPressed, isNull);
  });

  testWidgets(
      'one idempotent booking request uses the chosen slot and GST-inclusive price',
      (t) async {
    await open(t, slots());
    expect(withoutAc, findsNothing);
    await tap(t, withAc);
    await tap(t, review);
    await tap(t, find.byType(Checkbox));
    final send = find.text('Send booking request');
    await t.tap(send);
    await t.tap(send);
    await t.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(sent.single['serviceRequest'], {
      'hallId': hallId,
      'slotId': 'morning',
      'withAc': true,
      'expectedEstimate': 60000,
    });
    expect(sent.single['clientRequestId'], isNotEmpty);
    expect(sent.single['services'], ['HALL']);
    expect(sent.single['targetBusinessId'], businessId);
    expect(sent.single['cityId'], cityId);
    expect(find.text('Booking request sent'), findsOneWidget);
    await tap(t, find.text('Track this request'));
    expect(find.text('Booking details'), findsOneWidget);
    expect(find.text('Grand Hall'), findsOneWidget);
    expect(find.text('Awaiting owner response'), findsOneWidget);
    expect(sent, hasLength(1));
  });
}
