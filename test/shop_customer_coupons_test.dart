import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/home/shop_coupons.dart';
import 'package:gixbee/features/home/shop_discovery.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/theme.dart';

const _batch = {
  'id': 'batch',
  'businessId': 'shop',
  'businessName': 'Swarnam Jewellers',
  'title': 'Jewellery festival',
  'claimMode': 'CLAIM',
  'discount': '₹750 off on ₹30,000+',
  'exclusionNote': 'Excludes coins',
  'available': 3,
  'total': 20,
};

Map<String, dynamic> _pass({String status = 'ACTIVE'}) => {
      'id': 'issued',
      'offerId': 'batch',
      'businessId': 'shop',
      'businessName': _batch['businessName'],
      'offerTitle': _batch['title'],
      'offerSummary': _batch['discount'],
      'serviceDate': shopTodayIst(),
      'code': 'GX-3C983E2F116D',
      'location': 'Tiruvalla',
      'openingHours': '9 AM – 8 PM',
      'phone': '5550100',
      'status': status,
    };

void main() {
  late List<Map<String, dynamic>> claims;
  late List<RequestOptions> posts;
  late int coins;

  setUp(() {
    claims = [];
    posts = [];
    coins = 6;
  });

  Future<void> open(WidgetTester tester, Widget screen) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      if (request.method == 'POST') posts.add(request);
      Object data;
      switch (request.path) {
        case '/businesses/shop-coins':
          data = {'balance': coins};
        case '/businesses/shop-offer-claims':
          data = claims;
        case '/businesses/shop-offers':
          data = [_batch];
        case '/businesses/shop-offers/batch/claim':
          coins -= 2;
          final claim = _pass();
          claims.add(claim);
          data = claim;
        default:
          throw StateError('Unexpected route: ${request.path}');
      }
      handler.resolve(
          Response(requestOptions: request, statusCode: 200, data: data));
    }));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        businessRepositoryProvider.overrideWithValue(BusinessRepository(dio)),
        currentUserProvider.overrideWith((_) async => null),
        shopDiscoveryProvider.overrideWith((_) async => ShopDiscovery.fromJson({
              'shops': [
                {
                  'id': 'shop',
                  'name': _batch['businessName'],
                  'offers': [_batch]
                },
              ],
            })),
      ],
      child: MaterialApp(theme: GixbeeTheme.lightTheme(null), home: screen),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
      'confirmation charges once and the same pass reflects counter redemption',
      (tester) async {
    await open(tester, const DailyCouponClaim(offer: _batch));
    expect(find.text('Claim summary'), findsOneWidget);
    expect(find.text('4 coins'), findsOneWidget);
    expect(find.text('3 of 20 coupons remaining'), findsOneWidget);
    expect(find.textContaining('Excludes coins'), findsOneWidget);
    expect(posts, isEmpty);
    final confirm = find.text('Confirm & claim · 2 coins');
    await tester.tap(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(posts.single.data, {'acceptCoins': 2});
    expect(find.text('Coupon claimed!'), findsOneWidget);
    expect(find.text('GX-3C983E2F116D'), findsOneWidget);
    await tap(tester, 'Open coupon pass');
    expect(find.text('Show at counter'), findsOneWidget);
    expect(find.text('How to redeem this coupon'), findsOneWidget);
    claims[0] = _pass(status: 'REDEEMED');
    await tap(tester, 'Refresh status');
    expect(find.text('Coupon details'), findsOneWidget);
    expect(find.text('Redeemed'), findsOneWidget);
    expect(find.text('How to redeem this coupon'), findsNothing);
    await tester.scrollUntilVisible(find.text('Tiruvalla'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Tiruvalla'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Coupon claimed!'), findsNothing);
    await tap(tester, 'My coupons');
    expect(find.text('0 active · 4 coins available'), findsOneWidget);
    expect(find.text('History (1)'), findsOneWidget);
    expect(posts, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'history filters use IST and refund details come from the selected claim',
      (tester) async {
    claims.addAll([
      _pass(),
      {..._pass(), 'id': 'old', 'serviceDate': '2020-01-01', 'code': 'GX-OLD'},
      {
        ..._pass(status: 'CANCELLED'),
        'id': 'refund',
        'code': 'GX-REFUND',
        'coinsRefunded': 2,
        'cancelReason': 'size_stock_unavailable'
      },
    ]);
    await open(tester, const MyCouponsScreen());
    expect(find.text('All (3)'), findsOneWidget);
    await tap(tester, 'Active (1)');
    expect(find.text('Ready to redeem'), findsOneWidget);
    expect(find.text('GX-REFUND'), findsNothing);
    await tap(tester, 'History (2)');
    expect(find.text('Expired'), findsOneWidget);
    expect(find.text('Ready to redeem'), findsNothing);
    await tap(tester, 'GX-REFUND');
    expect(find.text('Coupon reference · no longer active'), findsOneWidget);
    expect(find.text('Size or stock unavailable. 2 shop coins refunded.'),
        findsOneWidget);
    expect(posts, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second batch at the same business cannot charge again today',
      (tester) async {
    claims.add({..._pass(), 'offerId': 'other-batch'});
    await open(tester, const DailyCouponClaim(offer: _batch));
    expect(find.text('You already have a coupon for this business today.'),
        findsOneWidget);
    expect(find.text('Open coupon pass'), findsOneWidget);
    expect(find.text('Confirm & claim · 2 coins'), findsNothing);
    expect(posts, isEmpty);
  });

  testWidgets('insufficient balance keeps the explicit purchase path',
      (tester) async {
    coins = 1;
    await open(tester, const DailyCouponClaim(offer: _batch));
    expect(find.text('Buy 2 shop coins · ₹2'), findsOneWidget);
    expect(find.text('Confirm & claim · 2 coins'), findsNothing);
    expect(posts, isEmpty);
  });
}
