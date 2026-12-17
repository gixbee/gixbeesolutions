import 'dart:async';

import 'package:carousel_slider/carousel_slider.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/home/advertisement_card.dart';
import 'package:gixbee/features/home/home_sections.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/location_service.dart';
import 'package:gixbee/shared/models/user.dart';

const _base = 'https://api.example.test/api';
const _link = 'https://example.test/offer?code=shop';

Map<String, dynamic> _ad(
  String id, {
  String? link = _link,
  String expiry = '2030-04-01T00:00:00Z',
}) =>
    {
      'id': id,
      'viewId': 'view-$id',
      'title': 'Poster $id',
      'description': 'Limited offer',
      'posterUrl': '/advertisements/$id/poster?v=1',
      'redirectUrl': link,
      'expiresAt': expiry,
    };

class _Home {
  final feedRequests = <Map<String, dynamic>>[];
  final events = <RequestOptions>[];
  final opened = <Uri>[];
  List<Map<String, dynamic>> items = [_ad('a')];
  bool eventsOffline = false;
  bool feedOffline = false;
  Completer<void>? delay;

  Future<void> show(
    WidgetTester tester, {
    double header = 0,
    bool includeDeal = false,
    bool dealOffline = false,
    Size size = const Size(360, 600),
    double textScale = 1,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    // Use decoded in-memory frames so a test can distinguish a visible
    // poster from a request or an offscreen preload without network access.
    for (final id in ['a', 'b']) {
      final image =
          await tester.runAsync(() => createTestImage(width: 8, height: 4));
      imageCache.putIfAbsent(
          NetworkImage('$_base/advertisements/$id/poster?v=1'),
          () => OneFrameImageStreamCompleter(
              Future.value(ImageInfo(image: image!))));
    }
    final dio = Dio(BaseOptions(baseUrl: '$_base/'));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (req, handler) async {
      if (req.path == '/advertisements/feed') {
        feedRequests.add(req.queryParameters);
        if (delay != null) await delay!.future;
        if (feedOffline) {
          return handler.reject(DioException(requestOptions: req));
        }
        return handler.resolve(Response(requestOptions: req, data: {
          'serverTime': '2030-03-01T00:00:00Z',
          'refreshAt': '2030-03-01T00:05:00Z',
          'items': items,
        }));
      }
      events.add(req);
      if (eventsOffline) {
        return handler.reject(DioException(requestOptions: req));
      }
      handler.resolve(Response(requestOptions: req, data: {}));
    }));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        dioProvider.overrideWithValue(dio),
        currentUserProvider.overrideWith((_) async => User(id: 'u', phone: '')),
        dealsProvider.overrideWith((_) => dealOffline
            ? AsyncError('offline', StackTrace.current)
            : AsyncData((
                incomplete: false,
                items: [
                  if (includeDeal)
                    const DealEntry(
                        id: 'd', title: 'Member offer', code: 'DEAL')
                ],
              ))),
        advertisementLauncherProvider.overrideWithValue((url) async {
          opened.add(url);
          return true;
        }),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!),
        home: Scaffold(
          body: ListView(
            children: [
              SizedBox(height: header),
              const DealsStrip(),
              const SizedBox(height: 600),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(DealsStrip)));

void main() {
  testWidgets('long campaign text fits compact screens at double text size',
      (tester) async {
    final home = _Home()
      ..items = [
        {
          ..._ad('a'),
          'title': 'A' * 150,
          'description': 'Offer ' * 250,
        },
        _ad('b'),
      ];
    await home.show(tester, size: const Size(320, 568), textScale: 2);
    expect(tester.takeException(), isNull);
    expect(home.events.single.data['viewId'], 'view-a');
    await tester.tap(find.text('A' * 150));
    await tester.pumpAndSettle();
    expect(home.opened.single, Uri.parse(_link));
    await tester.drag(find.byType(CarouselSlider), const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(home.events.last.data['viewId'], 'view-b');
    expect(tester.takeException(), isNull);
  });

  testWidgets('tablet counts both visible posters in the same carousel',
      (tester) async {
    final home = _Home()..items = [_ad('a'), _ad('b')];
    await home.show(tester, size: const Size(820, 600));
    expect(find.byType(CarouselSlider), findsOneWidget);
    expect(home.events.map((e) => e.data['viewId']),
        unorderedEquals(['view-a', 'view-b']));
    expect(tester.takeException(), isNull);
  });

  testWidgets('pausing stops refresh and resuming replaces disabled campaigns',
      (tester) async {
    final home = _Home();
    await home.show(tester);
    final lifecycle = tester.binding.handleAppLifecycleStateChanged;
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
    home.items = [_ad('b')];
    await tester.pump(const Duration(minutes: 6));
    expect(home.feedRequests, hasLength(1));
    expect(home.events, hasLength(1));
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(home.feedRequests, hasLength(2));
    expect(find.text('Poster a'), findsNothing);
    expect(find.text('Poster b'), findsOneWidget);
    expect(home.events.map((e) => e.data['viewId']), ['view-a', 'view-b']);
  });

  testWidgets(
      'one carousel, visible posters only, ordinary deals stay actionable',
      (tester) async {
    final home = _Home()..items = [_ad('a'), _ad('a'), _ad('b', link: null)];
    await home.show(tester, header: 640, includeDeal: true);
    expect(home.events, isEmpty);
    await tester.drag(find.byType(ListView), const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(find.byType(CarouselSlider), findsOneWidget);
    expect(tester.widget<CarouselSlider>(find.byType(CarouselSlider)).itemCount,
        3);
    expect(home.events.single.data, {'viewId': 'view-a', 'kind': 'impression'});
    await tester.tap(find.text('Poster a'));
    await tester.pumpAndSettle();
    expect(home.opened.single, Uri.parse(_link));
    expect(home.events.last.path, '/advertisements/a/events');
    expect(home.events.last.data['kind'], 'click');
    await tester.drag(find.byType(CarouselSlider), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(home.events.last.data, {'viewId': 'view-b', 'kind': 'impression'});
    await tester.tap(find.text('Poster b'));
    await tester.pumpAndSettle();
    expect(home.opened.length, 1);
    await tester.drag(find.byType(CarouselSlider), const Offset(-300, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Member offer'));
    await tester.pumpAndSettle();
    expect(find.text('Offer details'), findsOneWidget);
    expect(home.events.length, 3);
  });

  testWidgets(
      'selected place, service city and unmapped pin replace registered targeting',
      (tester) async {
    final home = _Home();
    await home.show(tester);
    expect(home.feedRequests.single, isEmpty);
    final scope = _container(tester);
    scope.read(currentCityProvider.notifier).state = const CityEntry(
        id: 'city', name: 'City', state: 'State', lat: 10, lng: 76);
    home.delay = Completer<void>();
    await tester.pumpAndSettle();
    expect(find.text('Poster a'), findsNothing);
    expect(home.feedRequests.last, {'selected': true, 'cityId': 'city'});
    home.items = [_ad('b')];
    home.delay!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Poster b'), findsOneWidget);
    expect(home.events.last.data, {
      'selected': true,
      'cityId': 'city',
      'kind': 'impression',
      'viewId': 'view-b',
    });
    scope.read(currentPlaceIdProvider.notifier).state = 'place';
    await tester.pumpAndSettle();
    expect(home.feedRequests.last, {'selected': true, 'locationId': 'place'});
    scope.read(currentCityProvider.notifier).state = null;
    scope.read(currentPlaceIdProvider.notifier).state = null;
    scope.read(selectedLocationProvider.notifier).state =
        (lat: 10, lng: 76, address: 'Custom pin');
    await tester.pumpAndSettle();
    expect(home.feedRequests.last, {'selected': true});
  });

  testWidgets(
      'server deadlines remove expired posters, blocked URLs do not launch',
      (tester) async {
    final home = _Home()
      ..items = [
        _ad('a', expiry: '2030-03-01T00:00:00Z'),
        _ad('b', link: 'javascript:alert(1)', expiry: '2030-03-01T00:00:02Z')
      ];
    await home.show(tester, dealOffline: true);
    expect(find.text('Poster a'), findsNothing);
    await tester.tap(find.text('Poster b'));
    await tester.pumpAndSettle();
    expect(home.opened, isEmpty);
    expect(home.events.single.data['kind'], 'impression');
    home.items = [];
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(home.feedRequests.length, 2);
    expect(find.byType(AdvertisementCard), findsNothing);
  });

  testWidgets(
      'covered posters do not count, returning to the same view counts once',
      (tester) async {
    final home = _Home();
    await home.show(tester, header: 640);
    final context = tester.element(find.byType(ListView));
    final navigator = Navigator.of(context);
    unawaited(navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Another screen')))));
    await tester.pumpAndSettle();
    final list = tester.state<ScrollableState>(
        find.byType(Scrollable, skipOffstage: false).first);
    list.position.jumpTo(450);
    await tester.pumpAndSettle();
    expect(home.events, isEmpty);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(home.events.single.data['kind'], 'impression');
    list.position.jumpTo(0);
    await tester.pumpAndSettle();
    list.position.jumpTo(450);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(home.feedRequests.length, 2);
    expect(home.events.length, 1);
  });

  testWidgets(
      'tracking failures never block redirects and feed failures preserve deals',
      (tester) async {
    final home = _Home()..eventsOffline = true;
    await home.show(tester, includeDeal: true);
    await tester.tap(find.text('Poster a'));
    await tester.pumpAndSettle();
    expect(home.opened.single, Uri.parse(_link));
    home.feedOffline = true;
    await tester.pump(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(find.text('Poster a'), findsNothing);
    expect(find.text('Member offer'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
