import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/shop_offers_screen.dart';
import 'package:gixbee/features/business/shop_subscription_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/models/shop_subscription.dart';

final _shop = Business(
    id: 'unit',
    ownerId: 'owner',
    name: 'Market',
    status: 'VERIFIED',
    type: 'SHOP');

Map<String, dynamic> _catalogue(String plan, {int batches = 0, int live = 0}) {
  final paid = plan != 'FREE';
  final pro = plan == 'PRO';
  return {
    'planCode': plan,
    'status': paid ? 'ACTIVE' : 'FREE',
    if (paid) ...{
      'grantId': 'grant',
      'startsAt': '2035-01-01T00:00:00Z',
      'expiresAt': '2035-01-31T00:00:00Z',
    },
    'usage': {
      'liveOffers': live,
      'dailyBatches': batches,
      'activeOperators': 0,
      'pendingOperators': 0
    },
    'plans': [
      {
        'code': 'FREE',
        'pricePaise': 0,
        'validityDays': 0,
        'generalOffers': 1,
        'dailyBatches': 0,
        'couponsPerBatch': 0,
        'operators': 0
      },
      {
        'code': 'STARTER',
        'pricePaise': 19900,
        'validityDays': 30,
        'generalOffers': 3,
        'dailyBatches': 1,
        'couponsPerBatch': 20,
        'operators': 1,
        'repeatYesterday': true,
        'redeem': true,
        'cancel': true,
        if (!pro) ...{
          'action': paid ? 'RENEW' : 'PURCHASE',
          'amountPaise': 19900
        }
      },
      {
        'code': 'PRO',
        'pricePaise': 39900,
        'validityDays': 30,
        'generalOffers': null,
        'dailyBatches': 5,
        'couponsPerBatch': 100,
        'operators': 5,
        'repeatYesterday': true,
        'redeem': true,
        'cancel': true,
        'operatorSummary': true,
        'action': pro
            ? 'RENEW'
            : paid
                ? 'UPGRADE'
                : 'PURCHASE',
        'amountPaise': plan == 'STARTER' ? 8000 : 39900
      },
    ],
    if (paid)
      'yesterdayBatches': [
        {
          'id': 'batch',
          'title': 'Lunch',
          'kind': 'NORMAL',
          'discount': '15%',
          'claimLimit': 12
        }
      ],
  };
}

Future<List<RequestOptions>> _open(
    WidgetTester tester, Widget screen, Map<String, dynamic> data,
    {double width = 320}) async {
  await tester.binding.setSurfaceSize(Size(width, 850));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final requests = <RequestOptions>[];
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    requests.add(options);
    final result = switch (options.path) {
      '/businesses/unit/subscription' => data,
      '/businesses/unit/offer-claims' => [
          {
            'id': 'claim',
            'offerTitle': 'Lunch',
            'code': 'ABCD',
            'status': 'ACTIVE'
          }
        ],
      '/businesses/unit/operator-summary' => [
          {'name': 'Maya', 'redeemed': 4, 'cancelled': 2}
        ],
      _ => [],
    };
    handler.resolve(Response(requestOptions: options, data: result));
  }));
  await tester.pumpWidget(ProviderScope(overrides: [
    businessRepositoryProvider.overrideWithValue(BusinessRepository(dio))
  ], child: MaterialApp(home: screen)));
  await tester.pumpAndSettle();
  return requests;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test('a shop order is bound to the grant, shop and quoted upgrade amount',
      () async {
    final sub = ShopSubscription.fromJson(_catalogue('STARTER'));
    final dio = Dio();
    late RequestOptions sent;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      sent = request;
      handler.resolve(
          Response(requestOptions: request, data: {'orderId': 'order'}));
    }));
    await BusinessRepository(dio)
        .createShopOrder('unit', sub.plans.last, sub.grantId);
    expect(sent.path, '/payments/shop-subscription/order');
    expect(sent.method, 'POST');
    expect(sent.data, {
      'businessId': 'unit',
      'planCode': 'PRO',
      'grantId': 'grant',
      'amountPaise': 8000
    });
    expect(sub.current.couponsPerBatch, 20);
    expect(ShopSubscription.fromJson(_catalogue('PRO', live: 1000)).fullOffers,
        isFalse);
  });

  for (final width in [320.0, 768.0, 1200.0]) {
    testWidgets(
        'shop plan selector shows renewal and prorated upgrade at $width',
        (tester) async {
      final requests = await _open(tester,
          ShopSubscriptionScreen(business: _shop), _catalogue('STARTER'),
          width: width);
      expect(find.text('Recommended'), findsOneWidget);
      expect(find.text('Current plan'), findsOneWidget);
      expect(find.text('Renew Starter · ${shopPrice(19900)}'), findsOneWidget);
      await _tap(tester, 'Upgrade to Pro · ${shopPrice(8000)}');
      expect(find.text('Pay ${shopPrice(8000)}'), findsOneWidget);
      await _tap(tester, 'Cancel');
      expect(requests.every((r) => r.method == 'GET'), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'Free after expiry keeps claims read-only and prompts only on blocked creation',
      (tester) async {
    final data = _catalogue('FREE', live: 1)
      ..addAll({'status': 'EXPIRED', 'lastPlan': 'STARTER'});
    final requests =
        await _open(tester, ShopOffersScreen(business: _shop), data);
    expect(find.text('Upgrade to Starter'), findsOneWidget);
    expect(find.text('Publish'), findsNothing);
    await _tap(tester, 'Coupon batch');
    expect(find.text('Upgrade to Starter'), findsOneWidget);
    expect(find.text('Publish coupon batch'), findsNothing);
    await _tap(tester, 'Coupon history');
    expect(find.text('Lunch'), findsOneWidget);
    expect(find.text('Redeem'), findsNothing);
    expect(find.text('Cancel coupon'), findsNothing);
    expect(requests.every((r) => r.method == 'GET'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Starter can edit a repeated coupon batch and must stay within its limit',
      (tester) async {
    final requests = await _open(
        tester, ShopOffersScreen(business: _shop), _catalogue('STARTER'));
    await _tap(tester, 'Coupon batch');
    await _tap(tester, 'Lunch · 12');
    final count = find.byType(TextField).at(1);
    await tester.enterText(count, '21');
    await tester.pumpAndSettle();
    expect(find.text('Upgrade to Pro'), findsOneWidget);
    await tester.enterText(count, '17');
    await tester.pumpAndSettle();
    await _tap(tester, 'Publish coupon batch');
    final sent = requests.singleWhere((r) => r.method == 'POST');
    expect(sent.path, '/businesses/unit/offers');
    expect(sent.data, {
      'kind': 'NORMAL',
      'title': 'Lunch',
      'discount': '15%',
      'claimLimit': 17,
      'claimMode': 'CLAIM',
      'repeatFromId': 'batch'
    });
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Starter daily limit points to Pro instead of publishing another batch',
      (tester) async {
    await _open(tester, ShopOffersScreen(business: _shop),
        _catalogue('STARTER', batches: 1));
    await _tap(tester, 'Coupon batch');
    expect(find.text('Upgrade to Pro'), findsOneWidget);
    expect(find.text('Publish coupon batch'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Pro displays activity per operator and allows coupon actions',
      (tester) async {
    await _open(tester, ShopOffersScreen(business: _shop), _catalogue('PRO'));
    await _tap(tester, 'Coupon history');
    await _tap(tester, 'Operator-wise summary');
    expect(find.text('Maya'), findsOneWidget);
    expect(find.text('4 redeemed · 2 cancelled'), findsOneWidget);
    expect(find.text('Redeem'), findsOneWidget);
    expect(find.text('Cancel coupon'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
