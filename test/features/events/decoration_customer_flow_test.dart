import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/decoration_customer_model.dart';
import 'package:gixbee/features/events/event_service_browser.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/repositories/events_repository.dart';
import 'package:intl/intl.dart';

const _city =
    CityEntry(id: 'city', name: 'Kochi', state: 'Kerala', lat: 10, lng: 76);
final _day = decorToday().add(const Duration(days: 14));
const _package = {
  'kind': 'PACKAGE',
  'id': 'pkg',
  'name': 'Classic stage',
  'packageCategory': 'wedding',
  'level': 'Standard',
  'community': 'Christian',
  'listPrice': 10000,
  'price': 9000,
  'discountPct': 10,
  'components': [
    {
      'category': 'Florals',
      'name': 'Orchids',
      'quantity': 2,
      'unit': 'Set',
      'extra': false
    },
    {
      'category': 'Car',
      'name': 'Car ribbons',
      'quantity': 1,
      'unit': 'Set',
      'extra': true,
      'extraPrice': 500
    },
  ],
};
const _services = [
  {'kind': 'ITEM', 'id': 'arch', 'name': 'Arch', 'price': 500},
  {'kind': 'ITEM', 'id': 'lights', 'name': 'Lights', 'price': 2000},
];
Map<String, dynamic> _vendor(List<Map> items) => {
      'businessId': 'florist',
      'name': 'Kochi Flowers',
      'location': 'Kochi',
      'catalogue': {'items': items},
    };

Future<void> _tap(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<List<RequestOptions>> _openMenu(WidgetTester tester) async {
  final requests = <RequestOptions>[];
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    requests.add(request);
    if (request.path == '/events/new-plan') {
      final body = requests.firstWhere((r) => r.method == 'POST').data as Map;
      handler.resolve(Response(requestOptions: request, data: {
        ...body,
        'id': 'new-plan',
        'isCustomer': true,
        'serviceRequest': {
          'kind': 'DECORATION',
          'estimate': 2500,
          'customization': body['serviceRequest']['customization'],
        },
      }));
      return;
    }
    handler.resolve(Response(
        requestOptions: request,
        data: request.method == 'GET'
            ? [
                _vendor([_package, ..._services])
              ]
            : {'id': 'new-plan'}));
  }));
  await tester.binding.setSurfaceSize(const Size(390, 890));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
      overrides: [
        currentCityProvider.overrideWith((ref) => _city),
        citiesProvider.overrideWith((ref) async => [_city]),
        eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
      ],
      child: MaterialApp(
          home: EventServiceBrowser(
              service: 'DECORATION',
              eventType: 'Wedding',
              date: _day,
              guests: 70))));
  await tester.pumpAndSettle();
  expect(requests, isEmpty);
  await _tap(tester, 'Christian');
  await _tap(tester, 'Search Decorators');
  expect(requests.single.path, '/events/catalogues');
  expect(requests.single.queryParameters, {
    'cityId': _city.id,
    'serviceType': 'DECORATION',
    'day': DateFormat('yyyy-MM-dd', 'en_US').format(_day),
    'packageCategory': 'wedding',
    'choice': 'Christian',
    'limit': 21,
    'offset': 0,
  });
  await _tap(tester, 'View profile');
  await _tap(tester, 'Show Packages / Individual Services');
  return requests;
}

void main() {
  test('legacy custom requests do not repeat requirements copied into notes',
      () {
    const values = {
      'theme': 'Garden',
      'colors': 'Blue',
      'setup': '',
      'extras': 'Ribbons'
    };
    expect(
        decorRequirements({'kind': 'DECORATION', 'customization': values},
            'Decoration theme: Garden'),
        ['Colours: Blue', 'Extras and add-ons: Ribbons']);
    expect(
        decorRequirements({'kind': 'PHOTOGRAPHY', 'customization': values}, ''),
        isEmpty);
  });
  test(
      'matching uses net price, wedding community and occasion, retaining older catalogues',
      () {
    final query = DecorSearch(
        city: _city,
        day: _day,
        guests: 50,
        category: 'wedding',
        choice: 'Christian',
        minPrice: 8000,
        maxPrice: 9000);
    expect(query.matches(_package), isTrue);
    expect(query.matches({..._package, 'price': 9001}), isFalse);
    expect(query.matches({..._package, 'price': 7999}), isFalse);
    expect(query.change(choice: 'Hindu').matches(_package), isFalse);
    expect(query.matches({'price': 8000}), isTrue);
    final baptism = DecorSearch(
        city: _city,
        day: _day,
        guests: 50,
        category: 'other',
        choice: 'baptism');
    expect(baptism.matches(_package), isFalse);
    expect(
        baptism.matches({
          'packageCategory': 'other',
          'otherFunctionType': 'birthday',
          'price': 100
        }),
        isFalse);
    expect(
        baptism.matches({
          'packageCategory': 'other',
          'otherFunctionType': 'baptism',
          'price': 100
        }),
        isTrue);
    expect(decorInstant(DateTime(2028, 1, 1), 0, 30),
        DateTime.utc(2027, 12, 31, 19));
  });

  test(
      'standalone services qualify outside package budgets, add-ons and inactive items never qualify alone',
      () async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      handler.resolve(Response(requestOptions: request, data: [
        _vendor([..._services]),
        _vendor([
          {..._services.first, 'addon': true},
          {..._package, 'active': false}
        ]),
      ]));
    }));
    final repo = EventsRepository(dio);
    final query = DecorSearch(
        city: _city,
        day: _day,
        guests: 50,
        category: 'wedding',
        choice: 'Christian');
    expect(await query.discover(repo), hasLength(1));
    final filtered = DecorSearch(
        city: _city,
        day: _day,
        guests: 50,
        category: 'wedding',
        choice: 'Christian',
        maxPrice: 50000);
    expect(await filtered.discover(repo), isEmpty);
  });

  test('search sends net budget and filters but date changes target one vendor',
      () async {
    final dio = Dio();
    late Map<String, dynamic> params;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      params = request.queryParameters;
      handler.resolve(Response(requestOptions: request, data: [
        _vendor([_package])
      ]));
    }));
    final repo = EventsRepository(dio);
    final query = DecorSearch(
        city: _city,
        day: _day,
        guests: 50,
        category: 'wedding',
        choice: 'Christian',
        minPrice: 8000,
        maxPrice: 9000);
    await query.discover(repo, limit: 21, offset: 100);
    expect(params['minPrice'], 8000);
    expect(params['maxPrice'], 9000);
    expect(params['offset'], 100);
    expect(params['choice'], 'Christian');
    final rows = await query.discover(repo, vendorId: 'florist');
    expect(rows.single.id, 'florist');
    expect(params, {
      'serviceType': 'DECORATION',
      'cityId': _city.id,
      'day': DateFormat('yyyy-MM-dd', 'en_US').format(_day),
      'vendorId': 'florist',
    });
  });

  testWidgets('more decorators retries the same page and keeps existing cards',
      (tester) async {
    final offsets = <int>[];
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      final offset = request.queryParameters['offset'] as int;
      offsets.add(offset);
      if (offsets.length == 2) {
        handler.reject(DioException(requestOptions: request));
        return;
      }
      handler.resolve(Response(requestOptions: request, data: [
        for (var i = offset; i <= 20; i++)
          {..._vendor([_package]), 'businessId': 'id-$i', 'name': 'Decor $i'}
      ]));
    }));
    await tester.pumpWidget(ProviderScope(
        overrides: [
          currentCityProvider.overrideWith((ref) => _city),
          citiesProvider.overrideWith((ref) async => [_city]),
          eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
        ],
        child: MaterialApp(
            home: EventServiceBrowser(
                service: 'DECORATION',
                eventType: 'Wedding',
                date: _day,
                guests: 70))));
    await tester.pumpAndSettle();
    await _tap(tester, 'Christian');
    await _tap(tester, 'Search Decorators');
    expect(find.text('20+ available'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Load more decorators'), 480,
        scrollable: find.byType(Scrollable).first);
    await _tap(tester, 'Load more decorators');
    expect(find.text('Decor 19'), findsOneWidget);
    await _tap(tester, 'Retry loading more decorators');
    expect(offsets, [0, 20, 20]);
    expect(find.text('Decor 20'), findsOneWidget);
    expect(find.text('Load more decorators'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('package interest excludes optional extras from the estimate',
      (tester) async {
    final requests = await _openMenu(tester);
    await _tap(tester, 'Classic stage');
    expect(find.text('Orchids'), findsOneWidget);
    await _tap(tester, 'Add-ons');
    expect(find.text('Car ribbons'), findsOneWidget);
    await _tap(tester, 'Initiate Interest');
    await _tap(tester, 'Send Interest');
    expect(find.text('Interest sent to Kochi Flowers'), findsOneWidget);
    expect(requests, hasLength(2));
    expect(requests.last.path, '/events');
    expect(requests.last.data['serviceRequest'], {
      'itemIds': ['pkg'],
      'expectedEstimate': 9000,
      'customization': {},
    });
  });

  testWidgets(
      'combines services with custom requirements in one targeted interest',
      (tester) async {
    final requests = await _openMenu(tester);
    await _tap(tester, 'Individual Services (2)');
    await tester.tap(find.byTooltip('Add Arch'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Lights');
    await _tap(tester, 'Add to selection');
    await _tap(tester, 'Continue with 2 services');
    final theme = find.widgetWithText(TextFormField, 'Theme');
    await tester.ensureVisible(theme);
    await tester.enterText(theme, 'Garden');
    await tester.pumpAndSettle();
    await _tap(tester, 'Send Interest');
    expect(find.text('Interest sent to Kochi Flowers'), findsOneWidget);
    final body = requests.last.data as Map;
    expect(body['targetBusinessId'], 'florist');
    expect(body['services'], ['DECORATION']);
    expect(body['guestCount'], 70);
    expect(body['startTime'], decorInstant(_day, 10, 0).toIso8601String());
    expect(body['endTime'], decorInstant(_day, 16, 0).toIso8601String());
    await _tap(tester, 'View Interest Details');
    expect(find.text('Theme: Garden'), findsOneWidget);
    expect(body['serviceRequest'], {
      'itemIds': ['arch', 'lights'],
      'expectedEstimate': 2500,
      'customization': {'theme': 'Garden'},
    });
  });
}
