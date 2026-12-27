import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/event_plans_screen.dart';
import 'package:gixbee/features/events/makeup_customer_model.dart';
import 'package:gixbee/features/events/makeup_customer_review.dart';
import 'package:gixbee/features/events/makeup_customer_screen.dart';
import 'package:gixbee/features/home/home_sections.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/repositories/events_repository.dart';

const _city = CityEntry(
    id: 'tvm',
    name: 'Thiruvananthapuram',
    state: 'Kerala',
    lat: 8.5,
    lng: 76.9);
final _date = makeupToday().add(const Duration(days: 5));
const _search = 'Search Beauty Salons & Makeover Studios';

Map<String, dynamic> _salon(int i, List<Map<String, dynamic>> items) => {
      'businessId': 'salon-$i',
      'name': 'Studio $i',
      'catalogue': {'items': items},
      'rating': 4,
      'reviewCount': 1,
      'reviewList': [
        {'name': 'Verified customer', 'stars': 4, 'text': 'Neat work'}
      ]
    };

MakeupItem _service(String id, String category, int price) => {
      'id': id,
      'name': id,
      'kind': 'ITEM',
      'audience': 'women',
      'categoryId': category,
      'price': price,
    };

final _items = [
  _service('Trim', 'ind_w_haircut', 350),
  _service('Cut', 'ind_w_haircut', 500),
  _service('Spa', 'ind_w_spa', 650),
  {
    ..._service('Draft', 'ind_w_spa', 100),
    'active': false,
    'photos': ['draft.jpg']
  },
];

Future<void> _show(WidgetTester tester, Widget child,
    Object Function(RequestOptions) handle) async {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, interceptor) {
    interceptor
        .resolve(Response(requestOptions: options, data: handle(options)));
  }));
  await tester.pumpWidget(ProviderScope(overrides: [
    currentCityProvider.overrideWith((_) => _city),
    citiesProvider.overrideWith((_) async => [_city]),
    eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
  ], child: MaterialApp(home: child)));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'Makeup shortcut opens the same search without an event or guest list',
      (tester) async {
    await _show(tester, const Scaffold(body: EventPackagesStrip()),
        (o) => fail('No requests before search'));
    await _tap(tester, find.text('Makeup'));
    final screen = tester.widget<MakeupCustomerSearchScreen>(
        find.byType(MakeupCustomerSearchScreen));
    expect(screen.guests, 1);
    expect(screen.eventType, 'Makeup');
    expect(find.text('Individual Services'), findsOneWidget);
    expect(find.text('Packages'), findsOneWidget);
  });

  testWidgets(
      'declined makeup requests move to Past with their date and requirements',
      (tester) async {
    final plan = {
      'id': 'declined',
      'isCustomer': true,
      'makeupDeclined': true,
      'eventType': 'Wedding',
      'guestCount': 12,
      'location': 'Kerala',
      'services': ['MAKEUP'],
      'startTime': _date.toUtc().toIso8601String(),
      'endTime': _date.add(const Duration(days: 1)).toUtc().toIso8601String(),
      'serviceRequest': {
        'kind': 'MAKEUP',
        'providerName': 'Glow Beauty',
        'estimate': 1200,
        'day': _date.toIso8601String().split('T').first,
        'customization': {'requirements': 'Include a trial session'},
      },
    };
    await _show(tester, const EventPlansScreen(interestService: 'MAKEUP'), (o) {
      if (o.path == '/events/declined') return plan;
      return [
        plan,
        {
          ...plan,
          'serviceRequest': {
            'kind': 'DECORATION',
            'providerName': 'Other business'
          }
        }
      ];
    });
    expect(find.text('No active interests yet.'), findsOneWidget);
    await _tap(tester, find.text('Past'));
    expect(find.text('Other business'), findsNothing);
    expect(find.text('Declined by studio'), findsOneWidget);
    await _tap(tester, find.text('Glow Beauty'));
    expect(find.text(makeupDate(_date)), findsOneWidget);
    expect(find.text('Requirements: Include a trial session'), findsOneWidget);
    expect(find.text('The studio declined this request.'), findsOneWidget);
    expect(find.text('Cancel event enquiry'), findsNothing);
  });

  test(
      'only a single package covering all ceremonies at the final price qualifies',
      () {
    MakeupItem package(String id, List<String> events, int price) => {
          'id': id,
          'kind': 'PACKAGE',
          'name': id,
          'gender': 'female',
          'packageCategory': 'wedding_related',
          'eventsCovered': events,
          'listPrice': 8000,
          'price': price
        };
    const events = ['bride_wedding', 'bride_engagement'];
    final query = MakeupSearch(
        city: _city,
        day: _date,
        gender: 'female',
        individual: false,
        category: 'wedding_related',
        events: events,
        minPrice: 1000,
        maxPrice: 4000);
    final separate = [
      package('Wedding', [events.first], 1500),
      package('Engagement', [events.last], 2000),
      package('Over budget', events, 4001),
      {...package('Other', events, 3000), 'gender': 'male'},
    ];
    expect(query.priceLabel(MakeupStudio(_salon(1, separate))), isNull);
    expect(
        query.priceLabel(MakeupStudio(
            _salon(2, [...separate, package('Both', events, 4000)]))),
        'Packages from ₹4,000');
  });

  test('individual total uses the cheapest active option once per service', () {
    MakeupSearch query(int max) => MakeupSearch(
        city: _city,
        day: _date,
        gender: 'female',
        individual: true,
        serviceIds: const ['ind_w_spa', 'ind_w_haircut'],
        maxPrice: max);
    final studio = MakeupStudio(_salon(1, _items));
    expect(studio.photos, isEmpty);
    expect(query(999).priceLabel(studio), isNull);
    expect(query(1000).priceLabel(studio), '2 services · ₹1,000');
    expect(query(1000).selectedServices(studio).map((item) => item['id']),
        ['Spa', 'Trim']);
    expect(
        query(1000)
            .priceLabel(MakeupStudio(_salon(2, _items.take(2).toList()))),
        isNull);
  });

  testWidgets(
      'changing audience clears old choices, results paginate and real reviews open',
      (tester) async {
    final calls = <Map>[];
    await _show(
        tester,
        MakeupCustomerSearchScreen(
            eventType: 'Wedding', date: _date, guests: 2), (request) {
      calls.add(request.queryParameters);
      if (request.queryParameters['offset'] == 0) {
        return List.generate(21, (index) => _salon(index, _items));
      }
      return [_salon(20, _items)];
    });
    await _tap(tester, find.text('Individual Services'));
    await _tap(tester, find.text('Women'));
    await _tap(tester, find.textContaining('Hair spa'));
    await _tap(tester, find.text('Men'));
    await _tap(tester, find.text(_search));
    expect(calls, isEmpty);
    await _tap(tester, find.text('Women'));
    await _tap(tester, find.textContaining('Haircut or trim'));
    await _tap(tester, find.textContaining('Hair spa'));
    expect(find.text('2 selected'), findsOneWidget);
    await _tap(tester, find.text(_search));
    expect(calls.single, {
      'serviceType': 'MAKEUP',
      'choice': 'ITEM',
      'gender': 'female',
      'cityId': 'tvm',
      'day': _date.toIso8601String().split('T').first,
      'serviceIds': 'ind_w_haircut,ind_w_spa',
      'limit': 21,
      'offset': 0,
    });
    expect(find.text('20+ studios'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Load more studios'), 450);
    await _tap(tester, find.text('Load more studios'));
    expect(calls.last['offset'], 20);
    await _tap(tester, find.text('Studio 20'));
    await _tap(tester, find.text('Photos'));
    expect(find.text('No photos yet.'), findsOneWidget);
    await _tap(tester, find.text('Reviews'));
    expect(find.text('Neat work'), findsOneWidget);
    expect(find.text('View Individual Services'), findsOneWidget);
  });

  testWidgets(
      'studio feedback requires stars and submits a trimmed comment for the quote',
      (tester) async {
    final posted = <RequestOptions>[];
    await _show(
        tester,
        Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                      child: const Text('Rate'),
                      onPressed: () => showModalBottomSheet<bool>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) =>
                              const MakeupReviewSheet(quoteId: 'quote-1')),
                    ))), (request) {
      posted.add(request);
      return {'ok': true};
    });
    await _tap(tester, find.text('Rate'));
    await _tap(tester, find.text('Submit review'));
    expect(posted, isEmpty);
    await _tap(tester, find.byTooltip('4 stars'));
    await tester.enterText(find.byType(TextField), '  Neat work  ');
    await _tap(tester, find.text('Submit review'));
    expect(posted.single.method, 'POST');
    expect(posted.single.path, '/events/quotes/quote-1/makeup-review');
    expect(posted.single.data, {'stars': 4, 'text': 'Neat work'});
    expect(find.byType(MakeupReviewSheet), findsNothing);
  });
}
