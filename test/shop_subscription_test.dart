import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/shop_offers_screen.dart';
import 'package:gixbee/features/business/shop_owner_dashboard.dart';
import 'package:gixbee/features/business/shop_subscription_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/services/user_access.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/models/shop_subscription.dart';

class _Allowed extends UserAccessController {
  @override
  UserAccess build() => const UserAccess();
}

final _shop = Business(
    id: 'unit',
    ownerId: 'owner',
    name: 'Market',
    locationId: 'registered-town',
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
          'scenarioType': 'custom',
          'terms': <String, dynamic>{},
          'kind': 'NORMAL',
          'discount': '15%',
          'claimLimit': 12
        }
      ],
  };
}

Future<List<RequestOptions>> _open(
    WidgetTester tester, Widget screen, Map<String, dynamic> data,
    {double width = 320,
    String claimStatus = 'ACTIVE',
    List<Map<String, dynamic>> offers = const []}) async {
  await tester.binding.setSurfaceSize(Size(width, 850));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final requests = <RequestOptions>[];
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    requests.add(options);
    final result = switch (options.path) {
      '/businesses/unit/subscription' => data,
      '/businesses/unit/offers' => offers,
      '/businesses/shop-discovery' => {
          'shops': [
            {
              'id': 'unit',
              'name': 'Market',
              'category': 'Jewellery',
              'location': 'Registered address',
              'isOwner': true,
              'offers': offers
            }
          ]
        },
      '/businesses/unit/offer-claims' => [
          {
            'id': 'claim',
            'offerTitle': 'Lunch',
            'code': 'ABCD',
            'serviceDate': DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 330))
                .toIso8601String()
                .substring(0, 10),
            'claimedAt': DateTime.now().toUtc().toIso8601String(),
            'customerName': 'Asha',
            'phoneLast4': '1234',
            'coinsCharged': 2,
            'scenarioType': 'flat_percent',
            'status': claimStatus,
            if (claimStatus == 'REDEEMED')
              'redeemedAt': DateTime.now().toUtc().toIso8601String(),
          }
        ],
      '/businesses/unit/operator-summary' => [
          {'name': 'Maya', 'redeemed': 4, 'cancelled': 2}
        ],
      _ => [],
    };
    handler.resolve(Response(requestOptions: options, data: result));
  }));
  await tester.pumpWidget(ProviderScope(
      overrides: [
        userAccessProvider.overrideWith(_Allowed.new),
        businessRepositoryProvider.overrideWithValue(BusinessRepository(dio))
      ],
      child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: screen)));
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

Future<void> _selectType(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const ValueKey('offer-type')));
  await tester.pumpAndSettle();
  await _tap(tester, label);
}

void main() {
  testWidgets(
      'pending listing explains verification and cannot open a customer preview',
      (tester) async {
    final pending = Business(
        id: 'unit',
        name: 'Pending shop',
        ownerId: 'owner',
        type: 'SHOP',
        status: 'PENDING');
    await _open(
        tester, ShopOwnerDashboard(business: pending), _catalogue('FREE'));
    expect(find.text('Pending verification'), findsOneWidget);
    expect(
        find.textContaining('once your business is verified'), findsOneWidget);
    expect(find.text('Preview My Listing'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'counter lookup identifies a redeemed code and cannot redeem it again',
      (tester) async {
    final calls = await _open(tester,
        ShopOffersScreen(business: _shop, initialTab: 2), _catalogue('STARTER'),
        claimStatus: 'REDEEMED');
    expect(find.text('ABCD'), findsNothing);
    await tester.enterText(find.byType(TextField), 'abcd');
    await tester.pumpAndSettle();
    expect(find.text('ABCD'), findsOneWidget);
    expect(find.text('Redeemed'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Redeem coupon'), findsNothing);
    expect(find.text('Cancel'), findsNothing);
    expect(calls.every((r) => r.method == 'GET'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'listing preview uses the registered shop, hides customer actions and returns to the dashboard',
      (tester) async {
    final calls = await _open(
        tester, ShopOwnerDashboard(business: _shop), _catalogue('PRO'),
        offers: [
          {
            'id': 'discount',
            'claimMode': 'DISPLAY',
            'title': 'Anniversary',
            'discount': 'Flat 5% off'
          },
          {
            'id': 'batch',
            'claimMode': 'CLAIM',
            'title': 'Morning deal',
            'discount': 'Flat 10% off',
            'available': 4,
            'total': 10
          }
        ]);
    await _tap(tester, 'Preview My Listing');
    expect(find.text('Listing preview'), findsOneWidget);
    expect(find.text('Registered address'), findsOneWidget);
    expect(find.text('Anniversary'), findsOneWidget);
    expect(find.text('Send enquiry'), findsNothing);
    final request = calls.singleWhere((r) => r.path.endsWith('shop-discovery'));
    expect(request.queryParameters,
        {'businessId': 'unit', 'locationId': 'registered-town'});
    await _tap(tester, 'Daily coupons (1)');
    expect(find.text('Morning deal'), findsOneWidget);
    expect(find.textContaining('Claim coupon'), findsNothing);
    expect(calls.any((r) => r.path.endsWith('offer-claims')), isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('My business'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'dashboard starts the editor directly and dismissal returns without publishing',
      (tester) async {
    final calls = await _open(
        tester, ShopOwnerDashboard(business: _shop), _catalogue('STARTER'));
    await _tap(tester, 'Create offer');
    expect(find.text('Walk-in offer'), findsOneWidget);
    expect(find.text('Daily coupon'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('My business'), findsOneWidget);
    expect(calls.every((r) => r.method == 'GET'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [320.0, 768.0, 1200.0]) {
    testWidgets('shop dashboard shows live data and opens claims at $width',
        (tester) async {
      final data = _catalogue('STARTER', live: 2, batches: 1);
      data['usage']['couponsLeft'] = 17;
      data['usage']['pendingClaims'] = 3;
      data['usage']['redeemedToday'] = 6;
      data['usage']['walkIns'] = 1;
      final calls = await _open(
          tester, ShopOwnerDashboard(business: _shop), data,
          width: width);
      expect(find.text('My business'), findsOneWidget);
      expect(find.text('Preview My Listing'), findsOneWidget);
      expect(find.text('6'), findsOneWidget);
      expect(find.text('17'), findsOneWidget);
      expect(find.text('3'), findsWidgets);
      expect(find.text('Create offer'), findsOneWidget);
      expect(
          find.text('1 active walk-in · 1 daily coupon batch'), findsOneWidget);
      await _tap(tester, 'Business settings');
      expect(find.text('Operators'), findsOneWidget);
      expect(find.text('Shop plans'), findsOneWidget);
      expect(find.text('Photos & gallery'), findsOneWidget);
      expect(find.text('Delete Business'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _tap(tester, 'Redeem coupon');
      expect(find.byType(ShopOffersScreen), findsOneWidget);
      expect(
          calls.any((r) => r.path == '/businesses/unit/offer-claims'), isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  for (final role in ['CASHIER', 'MANAGER']) {
    testWidgets('shop dashboard limits staff actions for $role',
        (tester) async {
      await _open(
          tester,
          ShopOwnerDashboard(business: _shop, operatorRole: role),
          _catalogue('PRO'));
      expect(find.text('My offers'),
          role == 'MANAGER' ? findsOneWidget : findsNothing);
      expect(find.text('Operators'), findsNothing);
      expect(find.text('Shop plans'), findsNothing);
      expect(find.text('Deleted Business'), findsNothing);
      await _tap(tester, 'Redeem coupon');
      final screen =
          tester.widget<ShopOffersScreen>(find.byType(ShopOffersScreen));
      expect(screen.initialTab, 2);
      expect(screen.isOperator, isTrue);
      expect(screen.canManageOffers, role == 'MANAGER');
    });
  }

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
    await _tap(tester, 'Daily coupons');
    expect(find.text('Upgrade to Starter'), findsOneWidget);
    expect(find.text('Create daily coupon'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    final history = await _open(
        tester,
        ShopOffersScreen(business: _shop, initialTab: 2, initialHistory: true),
        data);
    expect(find.text('Coupon history'), findsOneWidget);
    expect(find.text('Lunch'), findsOneWidget);
    expect(history.every((r) => r.method == 'GET'), isTrue);
    expect(find.text('Redeem coupon'), findsNothing);
    expect(find.text('Mark Redeemed'), findsNothing);
    expect(find.text('Cancel'), findsNothing);
    expect(requests.every((r) => r.method == 'GET'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'expiry before midnight IST directs the owner to renew before publishing',
      (tester) async {
    const india = Duration(minutes: 330);
    final now = DateTime.now().toUtc().add(india);
    final cutoff = DateTime.utc(now.year, now.month, now.day + 1)
        .subtract(india)
        .subtract(const Duration(microseconds: 1));
    final data = _catalogue('STARTER')
      ..['startsAt'] =
          cutoff.subtract(const Duration(days: 30)).toIso8601String()
      ..['expiresAt'] = cutoff.toIso8601String();
    final requests = await _open(
        tester, ShopOffersScreen(business: _shop, initialTab: 1), data);
    expect(find.text('Renew Starter'), findsOneWidget);
    expect(find.text('Create daily coupon'), findsNothing);
    await _tap(tester, 'Renew Starter');
    expect(find.text('Renew Starter · ${shopPrice(19900)}'), findsOneWidget);
    expect(requests.every((r) => r.method == 'GET'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a paused batch outside the downgraded limit is read-only',
      (tester) async {
    final data = _catalogue('STARTER', batches: 2);
    final requests = await _open(
        tester, ShopOffersScreen(business: _shop, initialTab: 1), data,
        offers: [
          {
            'id': 'old',
            'title': 'Lunch',
            'claimMode': 'CLAIM',
            'status': 'PAUSED',
            'paused': true,
            'planEligible': false,
            'isActive': false,
            'total': 25,
            'available': 24,
            'claimed': 1,
            'serviceDate': DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 330))
                .toIso8601String()
                .substring(0, 10)
          },
        ]);
    expect(find.text('Unavailable on this plan'), findsOneWidget);
    expect(find.text('24'), findsNothing);
    expect(find.text('Resume claiming'), findsNothing);
    expect(find.text('Change total'), findsNothing);
    expect(requests.every((r) => r.method == 'GET'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Starter can edit a repeated coupon batch and must stay within its limit',
      (tester) async {
    final requests = await _open(
        tester, ShopOffersScreen(business: _shop), _catalogue('STARTER'));
    await _tap(tester, 'Daily coupons');
    await _tap(tester, 'Repeat for today');
    final count = find.byKey(const ValueKey('batch-count'));
    await tester.ensureVisible(count);
    await tester.enterText(count, '21');
    await tester.pumpAndSettle();
    expect(find.text('Upgrade to Pro'), findsOneWidget);
    await tester.enterText(count, '17');
    await tester.pumpAndSettle();
    await _tap(tester, 'Publish coupon');
    final sent = requests.singleWhere((r) => r.method == 'POST');
    expect(sent.path, '/businesses/unit/shop-offers');
    expect(sent.data, {
      'kind': 'NORMAL',
      'title': 'Lunch',
      'status': 'LIVE',
      'scenarioType': 'custom',
      'terms': {
        'custom_headline': 'Lunch',
        'custom_summary': '15%',
        'exclusion_note': ''
      },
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
    await _tap(tester, 'Daily coupons');
    expect(find.text('Upgrade to Pro'), findsOneWidget);
    expect(find.text('Create daily coupon'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Pro displays activity per operator and allows coupon actions',
      (tester) async {
    await _open(tester, ShopOffersScreen(business: _shop, initialTab: 2),
        _catalogue('PRO'));
    await _tap(tester, 'History');
    await _tap(tester, 'Operator-wise summary');
    expect(find.text('Maya'), findsOneWidget);
    expect(find.text('4 redeemed · 2 cancelled'), findsOneWidget);
    expect(find.text('Redeem coupon'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('validated preview can be saved as a draft at the live limit',
      (tester) async {
    final requests = await _open(
        tester, ShopOffersScreen(business: _shop), _catalogue('FREE', live: 1));
    await _tap(tester, 'Create offer');
    await _selectType(tester, 'Percentage discount (%)');
    final amount = find.byKey(const ValueKey('reward_value'));
    await tester.ensureVisible(amount);
    await tester.enterText(amount, '95');
    await tester.pumpAndSettle();
    expect(find.text('Enter a discount between 1% and 90%.'), findsOneWidget);
    await tester.enterText(amount, '15');
    await _tap(tester, 'Title, dates & conditions');
    await tester.enterText(
        find.byKey(const ValueKey('title')), 'Weekend savings');
    await tester.pumpAndSettle();
    expect(find.text('Flat 15% off'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Publish offer'))
            .onPressed,
        isNull);
    await _tap(tester, 'Save as draft');
    final sent = requests.singleWhere((r) => r.method == 'POST');
    expect(sent.data['status'], 'DRAFT');
    expect(sent.data['title'], 'Weekend savings');
    expect(sent.data['terms']['reward_value'], 15);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'editing a voucher draft publishes the same offer and discards old inputs',
      (tester) async {
    final requests = await _open(
        tester,
        ShopOffersScreen(business: _shop, isOperator: true),
        _catalogue('STARTER'),
        width: 768,
        offers: [
          {
            'id': 'voucher',
            'title': 'Gift shopping',
            'status': 'DRAFT',
            'scenarioType': 'spend_gift_voucher',
            'terms': {
              'min_spend_inr': 750,
              'reward_value': 250,
              'exclusion_note': 'Shoes only'
            }
          },
        ]);
    await _tap(tester, 'Search & filter');
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Draft'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Draft'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Edit draft');
    await _selectType(tester, 'Cashback');
    final reward = find.byKey(const ValueKey('reward_value'));
    await tester.ensureVisible(reward);
    await tester.enterText(reward, '65');
    await tester.pumpAndSettle();
    expect(find.textContaining('Shoes only'), findsWidgets);
    await _tap(tester, 'Publish offer');
    final sent = requests.singleWhere((r) => r.method == 'POST');
    expect(sent.data['id'], 'voucher');
    expect(sent.data['status'], 'LIVE');
    expect(sent.data['scenarioType'], 'cashback');
    expect(sent.data['terms'],
        {'reward_value': 65, 'exclusion_note': 'Shoes only'});
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('published coupon references the selected live offer',
      (tester) async {
    final requests = await _open(
        tester, ShopOffersScreen(business: _shop), _catalogue('STARTER'),
        offers: [
          {
            'id': 'o1',
            'title': 'Summer sale',
            'discount': 'Flat 10% off',
            'kind': 'NORMAL',
            'status': 'LIVE',
            'usableToday': true,
            'scenarioType': 'flat_percent',
            'terms': {'reward_value': 10}
          },
        ]);
    await _tap(tester, 'Use as daily coupon');
    await tester.enterText(find.byKey(const ValueKey('batch-count')), '12');
    await _tap(tester, 'Publish coupon');
    final sent = requests.singleWhere((r) => r.method == 'POST');
    expect(sent.data['offerId'], 'o1');
    expect(sent.data['claimLimit'], 12);
    expect(sent.data['claimMode'], 'CLAIM');
    expect(sent.data.containsKey('terms'), isFalse);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('manager can create a one-day rupee discount and pause claims',
      (tester) async {
    final requests = await _open(
        tester,
        ShopOffersScreen(business: _shop, initialTab: 1, isOperator: true),
        _catalogue('PRO', batches: 1),
        width: 1200,
        offers: [
          {
            'id': 'b2',
            'title': 'Showroom offer',
            'status': 'LIVE',
            'claimMode': 'CLAIM',
            'serviceDate': DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 330))
                .toIso8601String()
                .substring(0, 10),
            'total': 11,
            'available': 11
          },
        ]);
    await tester.tap(find.byKey(const ValueKey('batch-switch-b2')));
    await tester.pumpAndSettle();
    expect(requests.singleWhere((r) => r.method == 'PATCH').data,
        {'paused': true});
    await _tap(tester, 'Create daily coupon');
    await _selectType(tester, 'Fixed discount (₹)');
    await tester.enterText(
        find.byKey(const ValueKey('reward_value')), '123.50');
    await tester.enterText(find.byKey(const ValueKey('min_spend_inr')), '500');
    await tester.enterText(find.byKey(const ValueKey('batch-count')), '100');
    await _tap(tester, 'Publish coupon');
    final sent = requests.singleWhere((r) => r.method == 'POST');
    expect(sent.data['scenarioType'], 'flat_amount');
    expect(sent.data['terms'],
        {'reward_value': 123.5, 'min_spend_inr': 500, 'exclusion_note': ''});
    expect(sent.data['claimLimit'], 100);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('filter and redeem an active claim with confirmation',
      (tester) async {
    final requests = await _open(tester,
        ShopOffersScreen(business: _shop, initialTab: 2), _catalogue('STARTER'),
        width: 768);
    await _tap(tester, 'History');
    await _tap(tester, 'More filters');
    await _tap(tester, 'Expired');
    expect(find.text('Lunch'), findsNothing);
    await _tap(tester, 'Claimed');
    await _tap(tester, '% Off');
    await _tap(tester, 'Redeem coupon');
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    await _tap(tester, 'Mark Redeemed');
    final sent = requests.singleWhere((r) => r.method == 'POST');
    expect(sent.path, '/businesses/unit/offer-claims/claim/redeem');
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Cashier can find a claim by phone suffix and cancel with reason',
      (tester) async {
    final requests = await _open(
        tester,
        ShopOffersScreen(
            business: _shop,
            initialTab: 2,
            isOperator: true,
            canManageOffers: false),
        _catalogue('PRO'));
    expect(find.text('Offers'), findsNothing);
    expect(find.text('Operator-wise summary'), findsNothing);
    expect(find.text('Enquiries'), findsNothing);
    await tester.enterText(find.byType(TextField), '0987');
    await tester.pumpAndSettle();
    expect(find.text('Lunch'), findsNothing);
    await tester.enterText(find.byType(TextField), '1234');
    await tester.pumpAndSettle();
    await _tap(tester, 'Cancel');
    expect(find.text('The customer will receive a refund of 2 coins.'),
        findsOneWidget);
    expect(find.text('Reason (optional)'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    await _tap(tester, 'Size / stock unavailable');
    await _tap(tester, 'Confirm cancellation');
    final sent = requests.singleWhere((r) => r.method == 'POST');
    expect(sent.path, '/businesses/unit/offer-claims/claim/cancel');
    expect(sent.data['reason'], 'size_stock_unavailable');
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cancellation can be confirmed without choosing a reason',
      (tester) async {
    final requests = await _open(
        tester,
        ShopOffersScreen(business: _shop, initialTab: 2),
        _catalogue('STARTER'));
    await _tap(tester, 'Cancel');
    await _tap(tester, 'Confirm cancellation');
    final sent = requests.singleWhere((r) => r.method == 'POST');
    expect(sent.path, '/businesses/unit/offer-claims/claim/cancel');
    expect(sent.data['reason'], 'other');
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('batch resize protects claimed and redeemed slots',
      (tester) async {
    final requests = await _open(
        tester,
        ShopOffersScreen(business: _shop, initialTab: 1),
        _catalogue('STARTER', batches: 1),
        offers: [
          {
            'id': 'daily',
            'title': 'Lunch',
            'status': 'LIVE',
            'claimMode': 'CLAIM',
            'serviceDate': DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 330))
                .toIso8601String()
                .substring(0, 10),
            'total': 10,
            'available': 3,
            'claimed': 4,
            'redeemed': 3,
            'cancelled': 2
          },
        ]);
    await _tap(tester, 'Change total');
    await tester.enterText(find.byType(TextFormField), '6');
    await _tap(tester, 'Save');
    expect(find.text('At least 7 coupons are claimed or redeemed.'),
        findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '7');
    await _tap(tester, 'Save');
    final sent = requests.singleWhere((r) => r.method == 'PATCH');
    expect(sent.path, '/businesses/unit/shop-offers/daily');
    expect(sent.data, {'total': 7});
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpWidget(const SizedBox());
  });
}
