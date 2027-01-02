import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/home/active_booking_card.dart';
import 'package:gixbee/features/home/home_screen.dart';
import 'package:gixbee/features/home/shop_discovery.dart';
import 'package:gixbee/features/home/shop_offers_detail.dart';
import 'package:gixbee/features/home/todays_offers_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/services/location_service.dart';
import 'package:gixbee/theme.dart';

void main() {
  late List<RequestOptions> requests;
  late List<Map<String, dynamic>> claims;
  final batch = {
    'id': 'batch',
    'businessId': 'a',
    'businessName': 'Swarnam Jewellers',
    'claimMode': 'CLAIM',
    'title': 'Gold festival',
    'discount': '₹750 off on ₹30,000+',
    'total': 20,
    'available': 6,
  };

  Future<void> start(WidgetTester tester,
      {double scale = 1, double width = 390}) async {
    requests = [];
    claims = [];
    await tester.binding.setSurfaceSize(Size(width, 810));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (r, handler) {
      requests.add(r);
      final district = r.queryParameters['districtId'] ?? 'pta';
      final Object body;
      switch (r.path) {
        case '/businesses/shop-discovery':
          body = {
            'districts': [
              {'id': 'pta', 'name': 'Pathanamthitta', 'stateName': 'Kerala'},
              {
                'id': 'tvm',
                'name': 'Thiruvananthapuram',
                'stateName': 'Kerala'
              },
              {'id': 'empty', 'name': 'Kollam', 'stateName': 'Kerala'},
            ],
            'districtId': district,
            'shops': [
              if (district == 'pta') ...[
                {
                  'id': 'a',
                  'name': 'Swarnam Jewellers',
                  'category': 'Jewellery',
                  'location': 'Tiruvalla',
                  'offers': [
                    {
                      'id': 'free',
                      'claimMode': 'DISPLAY',
                      'title': 'Gold exchange'
                    },
                    {...batch, 'available': 6 - claims.length},
                  ]
                },
                {
                  'id': 'b',
                  'name': 'River Gold',
                  'category': 'Jewellery',
                  'location': 'Market',
                  'offers': [
                    {
                      ...batch,
                      'id': 'other',
                      'businessId': 'b',
                      'paused': true
                    },
                    {...batch, 'id': 'sold', 'businessId': 'b', 'available': 0},
                  ]
                },
                {
                  'id': 'c',
                  'name': 'Evergreen',
                  'category': 'Dental',
                  'offers': []
                },
              ],
              if (district == 'tvm')
                {
                  'id': 'd',
                  'name': 'Capital Furniture',
                  'category': 'Furniture',
                  'offers': [
                    {
                      'id': 'local',
                      'claimMode': 'DISPLAY',
                      'title': 'Free delivery'
                    }
                  ]
                },
            ],
          };
        case '/businesses/shop-coins':
          body = {'balance': 8 - 2 * claims.length};
        case '/businesses/shop-offer-claims':
          body = claims;
        case '/businesses/shop-offers':
          body = [batch];
        case '/businesses/shop-offers/batch/claim':
          final issued = {
            ...batch,
            'id': 'pass',
            'offerId': 'batch',
            'code': 'GX-777',
            'offerTitle': 'Gold festival',
            'serviceDate': shopTodayIst(),
            'status': 'ACTIVE',
          };
          claims.add(issued);
          body = issued;
        case '/master-entries':
          body = [];
        default:
          throw StateError('Unexpected request ${r.path}');
      }
      handler.resolve(Response(requestOptions: r, data: body));
    }));
    await tester.pumpWidget(ProviderScope(
      retry: (_, __) => null,
      overrides: [
        dioProvider.overrideWithValue(dio),
        currentUserProvider.overrideWith((_) async => null),
        currentPlaceIdProvider.overrideWith((_) => 'tiruvalla'),
        currentAddressProvider.overrideWith((_) => 'Tiruvalla, Kerala'),
        activeBookingProvider.overrideWith((_) async => null),
      ],
      child: MaterialApp(
        theme: GixbeeTheme.lightTheme(null),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              textScaler: TextScaler.linear(scale),
            ),
            child: child!),
        home: const HomeScreen(),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label);
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(target, 200,
          scrollable: find.byType(Scrollable).first);
    }
    await tester.ensureVisible(target.first);
    await tester.pumpAndSettle();
    await tester.tap(target.first);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.pageBack();
    await tester.pumpAndSettle();
  }

  testWidgets('Home to district, search, shop, claim and active pass',
      (tester) async {
    await start(tester);
    await tap(tester, 'Offers Near You');
    expect(find.text('8 coins'), findsOneWidget);
    expect(find.text('6 coupons left'), findsOneWidget);
    expect(find.text('1 walk-in offer'), findsOneWidget);
    await tap(tester, 'Pathanamthitta');
    await tap(tester, 'Thiruvananthapuram');
    expect(find.text('Furniture'), findsOneWidget);
    expect(find.text('Jewellery'), findsNothing);
    expect(
        requests
            .where((r) => r.path.endsWith('shop-discovery'))
            .last
            .queryParameters,
        {'districtId': 'tvm'});
    await tap(tester, 'Thiruvananthapuram');
    await tap(tester, 'Use Home location');
    expect(
        requests
            .where((r) => r.path.endsWith('shop-discovery'))
            .last
            .queryParameters,
        {'locationId': 'tiruvalla'});
    await tester.enterText(find.byType(TextField), 'swarnam');
    await tester.pumpAndSettle();
    expect(find.text('Dental Clinics'), findsNothing);
    await tap(tester, 'Jewellery');
    expect(find.text('1 business'), findsOneWidget);
    expect(find.text('6/20'), findsOneWidget);
    await tap(tester, 'Coupons');
    await tap(tester, 'Swarnam Jewellers');
    await tap(tester, 'Claim coupon · 2 coins');
    expect(find.text('Confirm claim'), findsOneWidget);
    expect(claims, isEmpty);
    await tap(tester, 'Confirm & claim · 2 coins');
    expect(find.text('Coupon claimed!'), findsOneWidget);
    expect(claims, hasLength(1));
    await tap(tester, 'Back to offers');
    expect(find.byType(TodaysOffersScreen), findsOneWidget);
    expect(find.text('6 coins'), findsOneWidget);
    await tap(tester, '1 active coupon');
    expect(find.text('Show at counter'), findsOneWidget);
    expect(find.text('GX-777'), findsOneWidget);
    await back(tester);
    await back(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST'), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Featured shop opens directly and View all retains unavailable listings',
      (tester) async {
    await start(tester, width: 320, scale: 1.3);
    await tap(tester, 'Swarnam Jewellers');
    expect(find.byType(ShopOffersDetail), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Gold exchange'), 150,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Gold exchange'), findsOneWidget);
    await back(tester);
    final allOffers = find.byWidgetPredicate(
        (w) => w is Text && w.semanticsLabel == 'View all Offers Near You');
    await tester.scrollUntilVisible(allOffers, -160,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(allOffers);
    await tester.pumpAndSettle();
    expect(find.byType(TodaysOffersScreen), findsOneWidget);
    await tap(tester, 'View all businesses');
    expect(find.text('3 businesses'), findsOneWidget);
    await tap(tester, 'Walk-in offers');
    expect(find.text('1 business'), findsOneWidget);
    await tap(tester, 'Coupons');
    expect(find.text('1 business'), findsOneWidget);
    await tap(tester, 'All');
    expect(find.text('3 businesses'), findsOneWidget);
    await back(tester);
    await tester.scrollUntilVisible(find.text('Pathanamthitta'), -200,
        scrollable: find.byType(Scrollable).first);
    await tap(tester, 'Pathanamthitta');
    await tap(tester, 'Kollam');
    await tester.scrollUntilVisible(
        find.textContaining('No offers in this district'), 150,
        scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('No offers in this district'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Empty wallet from featured shop can return to discovery',
      (tester) async {
    await start(tester);
    await tap(tester, 'Swarnam Jewellers');
    await tester.tap(find.byTooltip('My coupons'));
    await tester.pumpAndSettle();
    await tap(tester, 'Explore offers');
    expect(find.byType(TodaysOffersScreen), findsOneWidget);
    await back(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
  });
}
