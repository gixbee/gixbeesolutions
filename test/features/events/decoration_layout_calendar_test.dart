import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gixbee/features/events/decoration_customer_screen.dart';
import 'package:gixbee/features/events/photography_owner_calendar_screen.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/repositories/events_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:intl/intl.dart';

const _city =
    CityEntry(id: 'city', name: 'Kochi', state: 'Kerala', lat: 10, lng: 76);

Future<void> _show(WidgetTester tester, Size size, Widget screen, Dio dio,
    {double scale = 1}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      currentCityProvider.overrideWith((ref) => _city),
      citiesProvider.overrideWith((ref) async => [_city]),
      eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
    ],
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: screen,
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, Size size, Dio dio,
    {double scale = 1}) async {
  await _show(
      tester,
      size,
      DecorationCustomerSearchScreen(
          eventType: 'Birthday', date: DateTime.now(), guests: 50),
      dio,
      scale: scale);
  await _tap(tester, find.text('Search Decorators'));
}

void main() {
  testWidgets('a delayed availability change updates only the submitted day',
      (tester) async {
    final dio = Dio();
    final pending = <(RequestOptions, RequestInterceptorHandler)>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path.endsWith('/unavailable')) {
        pending.add((options, handler));
        return;
      }
      handler.resolve(Response(
          requestOptions: options,
          data: options.path.endsWith('/overview')
              ? []
              : {'revision': 1, 'catalogue': {}}));
    }));
    await _show(
        tester,
        const Size(390, 845),
        PhotographyOwnerCalendarScreen(
            service: 'DECORATION',
            business: Business(
              id: 'decor',
              name: 'Kochi Flowers',
              type: 'SERVICE',
              serviceType: 'DECORATION',
              ownerId: 'owner',
              status: 'VERIFIED',
            )),
        dio);
    final now = DateTime.now();
    String date(int day) =>
        DateFormat('yyyy-MM-dd').format(DateTime(now.year, now.month, day));
    Finder cell(int day) => find.byKey(ValueKey('decoration-day-${date(day)}'));
    await _tap(tester, cell(12));
    for (final block in [true, false]) {
      await _tap(
          tester, find.text(block ? 'Mark unavailable' : 'Mark available'));
      final (request, handler) = pending.single;
      pending.clear();
      expect(request.method, block ? 'POST' : 'DELETE');
      expect(block ? request.data['date'] : request.queryParameters['date'],
          date(12));
      await _tap(tester, cell(13));
      handler
          .resolve(Response(requestOptions: request, data: {'blocked': block}));
      await tester.pumpAndSettle();
      expect(find.text('Marked unavailable'), findsNothing);
      await _tap(tester, cell(12));
      expect(find.text('Marked unavailable'),
          block ? findsOneWidget : findsNothing);
    }
  });

  for (final (size, scale) in [
    (const Size(568, 320), 1.0),
    (const Size(320, 568), 1.6),
    (const Size(360, 640), 2.0),
  ]) {
    testWidgets('decorator search retry stays reachable at $size, scale $scale',
        (tester) async {
      final dio = Dio();
      var attempts = 0;
      dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
        if (++attempts == 1) {
          return handler.reject(DioException(
              requestOptions: request,
              type: DioExceptionType.connectionTimeout));
        }
        handler.resolve(Response(requestOptions: request, data: []));
      }));
      await _search(tester, size, dio, scale: scale);
      expect(tester.takeException(), isNull);
      await _tap(tester, find.text('Retry'));
      expect(attempts, 2);
      expect(find.text('No matching decorators'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'short decorator profile scrolls to the tabs and keeps its action',
      (tester) async {
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      handler.resolve(Response(requestOptions: request, data: [
        {
          'businessId': 'decor',
          'name': 'Kochi Flowers',
          'location': 'Kochi, Kerala',
          'catalogue': {
            'about': 'Custom floral arrangements',
            'items': [
              {'kind': 'ITEM', 'id': 'flowers', 'name': 'Flowers', 'price': 500}
            ]
          },
        }
      ]));
    }));
    await _search(tester, const Size(320, 480), dio);
    await _tap(tester, find.text('View profile'));
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(NestedScrollView), const Offset(0, -360));
    await tester.pumpAndSettle();
    expect(find.text('About Us').hitTestable(), findsOneWidget);
    await _tap(tester, find.text('Photos'));
    expect(find.text('No photos yet.').hitTestable(), findsOneWidget);
    await _tap(tester, find.text('Reviews'));
    expect(find.text('No reviews available.').hitTestable(), findsOneWidget);
    expect(find.text('Show Packages / Individual Services').hitTestable(),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
