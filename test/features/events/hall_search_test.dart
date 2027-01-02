import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

import 'package:gixbee/features/events/hall_customer_flow_screen.dart';
import 'package:gixbee/features/events/hall_customer_model.dart';
import 'package:gixbee/features/events/hall_customer_search_screen.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/repositories/events_repository.dart';

void main() {
  const city =
      CityEntry(id: 'home', name: 'Kochi', state: 'Kerala', lat: 10, lng: 76);
  final searches = <Map<String, dynamic>>[];
  final details = <String>[];
  late DateTime day;

  setUp(() {
    searches.clear();
    details.clear();
    day = DateUtils.addDaysToDate(HallCustomerModel.today(), 30);
  });

  String dayKey(DateTime date) =>
      DateFormat('yyyy-MM-dd', 'en_US').format(date);
  Map<String, dynamic> hall(String id, String name, int capacity, int price,
          {bool outdoor = false}) =>
      {
        'cityId': 'venue-city',
        'businessId': 'owner-$id',
        'hallId': id,
        'hallName': name,
        'businessName': 'Venue $id',
        'location': 'Kottayam, Kerala',
        'events': ['wedding'],
        'capacity': {'seat': capacity, 'dine': 100},
        'spaceType': outdoor ? 'outdoor' : 'indoor',
        'slotOffers': [
          {
            'id': 'morning',
            'label': 'Morning',
            'offerNoAc': true,
            'priceNoAc': price,
            'offerAc': !outdoor,
            if (!outdoor) 'priceAc': price + 10000,
          },
        ],
      };

  final halls = [
    hall('rose', 'Rose Hall', 400, 40000),
    hall('park', 'Park Lawn', 300, 20000, outdoor: true),
    hall('lake', 'Lake Hall', 900, 300000),
    hall('mini', 'Mini Hall', 50, 8000),
  ];

  Future<void> open(WidgetTester t,
      {bool firstDayFull = false, Size size = const Size(430, 932)}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      final date = o.queryParameters['day'];
      Object data;
      switch (o.path) {
        case '/hiring/locations/geography':
          data = {
            'districts': [
              {'id': 'd1', 'name': 'Kottayam', 'stateName': 'Kerala'},
              {'id': 'd2', 'name': 'Ernakulam', 'stateName': 'Kerala'},
            ],
          };
        case '/halls/discover':
          searches.add(o.queryParameters);
          data = firstDayFull && date == dayKey(day) ? [] : halls;
        case '/halls/saved':
          data = [];
        case '/halls/rose/customer':
          details.add(date as String);
          data = {
            ...halls.first,
            'package': {'capacity': halls.first['capacity']},
            'slots': [
              {
                'available': true,
                'start': '${date}T03:30:00Z',
                'end': '${date}T08:30:00Z',
                'offer': halls.first['slotOffers'][0],
              },
            ],
          };
        default:
          fail('Unexpected request ${o.path}');
      }
      h.resolve(Response(requestOptions: o, data: data));
    }));
    await t.pumpWidget(ProviderScope(
        overrides: [
          currentCityProvider.overrideWith((ref) => city),
          eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
        ],
        child: MaterialApp(
            home: HallCustomerSearchScreen(
                eventType: 'Wedding', date: day, guests: 150))));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    if (target.hitTestable().evaluate().isEmpty) {
      await t.ensureVisible(target);
      await t.pumpAndSettle();
    }
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Finder input(String hint) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == hint);

  testWidgets(
      'district and date flow through results, hall details and edit search',
      (t) async {
    await open(t, firstDayFull: true);
    await tap(t, find.text(city.displayName));
    await t.enterText(input('Search districts'), 'missing');
    await t.pumpAndSettle();
    expect(find.text('No matching districts.'), findsOneWidget);
    await t.enterText(input('Search districts'), 'KOTTA');
    await t.pumpAndSettle();
    expect(find.text('Ernakulam, Kerala'), findsNothing);
    await tap(t, find.text('Kottayam, Kerala'));
    await tap(t, find.text('Search halls'));
    expect(searches.single, {'districtId': 'd1', 'day': dayKey(day)});
    expect(find.text('No halls match your search'), findsOneWidget);
    final tomorrow = DateUtils.addDaysToDate(day, 1);
    await tap(t, find.text('Try next day'));
    expect(searches.last, {'districtId': 'd1', 'day': dayKey(tomorrow)});
    expect(find.text('3 halls available'), findsOneWidget);
    await tap(t, find.text('View hall').first);
    final profile = t.widget<HallCustomerProfileScreen>(
        find.byType(HallCustomerProfileScreen));
    expect(profile.cityId, 'venue-city');
    expect(profile.guests, 150);
    expect(profile.eventType, 'Wedding');
    expect(details.single, dayKey(tomorrow));
    await tap(t, find.text('Choose time & price'));
    await tap(t, find.byTooltip('Next day'));
    final selected = DateUtils.addDaysToDate(tomorrow, 1);
    expect(details.last, dayKey(selected));
    await tap(t, find.text('Edit search'));
    expect(find.text('Halls & venues'), findsOneWidget);
    expect(find.text('Kottayam, Kerala'), findsOneWidget);
    expect(
        find.text(DateFormat('d MMM yyyy').format(selected)), findsOneWidget);
    await tap(t, find.text('Search halls'));
    expect(searches.last, {'districtId': 'd1', 'day': dayKey(selected)});
  });

  testWidgets('results sort, search and reset the name query without reloading',
      (t) async {
    await open(t);
    await tap(t, find.text('Search halls'));
    expect(searches.single, {'cityId': city.id, 'day': dayKey(day)});
    final titles = find.byWidgetPredicate(
        (w) => w is Text && halls.any((h) => h['hallName'] == w.data));
    String? firstTitle() => t.widget<Text>(titles.first).data;
    expect(firstTitle(), 'Rose Hall');
    await tap(t, find.text('Recommended'));
    await tap(t, find.text('Price: low to high').last);
    expect(firstTitle(), 'Park Lawn');
    await tap(t, find.text('Price: low to high'));
    await tap(t, find.text('Largest capacity').last);
    expect(firstTitle(), 'Lake Hall');
    await t.drag(find.byType(ListView).first, const Offset(0, -850));
    await t.pumpAndSettle();
    await tap(t, find.byTooltip('Find by name'));
    expect(input('Hall, venue or location').hitTestable(), findsOneWidget);
    await t.enterText(input('Hall, venue or location'), 'rose');
    await t.pumpAndSettle();
    expect(find.text('1 hall available'), findsOneWidget);
    expect(firstTitle(), 'Rose Hall');
    await tap(t, find.byTooltip('Close search'));
    expect(find.text('3 halls available'), findsOneWidget);
    expect(firstTitle(), 'Lake Hall');
    expect(searches, hasLength(1));
  });

  testWidgets(
      'guest validation, optional filters and clear work on small screens',
      (t) async {
    await open(t, size: const Size(320, 720));
    await t.enterText(input('Guests'), '0');
    await tap(t, find.text('Search halls'));
    expect(
        find.textContaining('Enter a valid number of guests'), findsOneWidget);
    expect(searches, isEmpty);
    await t.enterText(input('Guests'), '200');
    await t.pumpAndSettle();
    await tap(t, find.text('Indoor'));
    await tap(t, find.text('With AC'));
    await tap(t, find.byType(Slider));
    expect(find.textContaining('Up to ₹'), findsOneWidget);
    await tap(t, find.text('Search halls'));
    expect(find.textContaining('200 guests'), findsOneWidget);
    expect(find.text('1 hall available'), findsOneWidget);
    expect(find.text('Rose Hall'), findsOneWidget);
    expect(find.text('₹50,000'), findsOneWidget);
    await tap(t, find.text('Clear'));
    expect(find.text('3 halls available'), findsOneWidget);
    expect(find.text('₹40,000'), findsOneWidget);
    expect(searches, hasLength(1));
    await tap(t, find.text('Edit search'));
    expect(find.text('Any budget'), findsOneWidget);
    final options =
        t.widgetList<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Any'));
    expect(options.where((chip) => chip.selected), hasLength(2));
    expect(t.takeException(), isNull);
  });
}
