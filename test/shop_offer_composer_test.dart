import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/shop_offers_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/services/user_access.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/models/shop_subscription.dart';

class _Allowed extends UserAccessController {
  @override
  UserAccess build() => const UserAccess();
}

typedef _Row = Map<String, dynamic>;

const _existing = {
  'id': 'saved',
  'title': 'Weekend offer',
  'scenarioType': 'flat_percent',
  'terms': {'reward_value': 12, 'exclusion_note': 'New customers only'},
};

class _Shop extends BusinessRepository {
  _Shop(this.rows) : super(Dio());
  final List<_Row> rows;
  final posts = <_Row>[];

  @override
  Future<List<_Row>> myShopOffers(String businessId) async => rows;

  @override
  Future<void> saveShopOffer(String id, _Row body) async => posts.add(body);

  @override
  Future<ShopSubscription> shopSubscription(String id) async =>
      ShopSubscription.fromJson({
        'planCode': 'STARTER',
        'status': 'ACTIVE',
        'usage': {
          'liveOffers': 0,
          'dailyBatches': 0,
          'activeOperators': 0,
          'pendingOperators': 0
        },
        'plans': [
          {
            'code': 'STARTER',
            'pricePaise': 19900,
            'validityDays': 30,
            'generalOffers': 3,
            'dailyBatches': 1,
            'couponsPerBatch': 20,
            'operators': 1,
            'repeatYesterday': true
          },
        ],
        'yesterdayBatches': [
          {..._existing, 'claimLimit': 15}
        ],
      });
}

Future<_Shop> _open(WidgetTester tester,
    {List<_Row> rows = const [], bool daily = false}) async {
  await tester.binding.setSurfaceSize(const Size(320, 730));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final repo = _Shop(rows);
  await tester.pumpWidget(ProviderScope(
      overrides: [
        userAccessProvider.overrideWith(_Allowed.new),
        businessRepositoryProvider.overrideWithValue(repo)
      ],
      child: MaterialApp(
          home: ShopOffersScreen(
              initialTab: daily ? 1 : 0,
              business: Business(
                  id: 'shop',
                  ownerId: 'owner',
                  name: 'Market',
                  status: 'VERIFIED',
                  type: 'SHOP')))));
  await tester.pumpAndSettle();
  return repo;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String name, String value) async {
  final field = find.byKey(ValueKey(name));
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String label) async {
  await _tap(tester, find.byKey(const ValueKey('offer-type')));
  await _tap(tester, find.text(label).last);
}

void main() {
  testWidgets(
      'switching modes keeps the reward, terms and mode-specific fields',
      (tester) async {
    final repo = await _open(tester);
    await _tap(tester, find.text('Create offer'));
    await _type(tester, 'Percentage discount (%)');
    await _enter(tester, 'reward_value', '18');
    await _tap(tester, find.text('Title, dates & conditions'));
    await _enter(tester, 'title', 'Store anniversary');
    await _enter(tester, 'exclusion_note', 'Shoes only');
    await _tap(tester, find.text('Daily coupon'));
    await _enter(tester, 'batch-count', '8');
    expect(find.text('Preview'), findsOneWidget);
    expect(find.text('Flat 18% off'), findsOneWidget);
    await _tap(tester, find.text('Walk-in offer'));
    expect(find.text('Store anniversary'), findsWidgets);
    await _tap(tester, find.text('Daily coupon'));
    expect(find.text('8'), findsOneWidget);
    await _tap(tester, find.text('Publish coupon'));
    final body = repo.posts.single;
    expect(body['title'], 'Flat 18% off');
    expect(body['claimLimit'], 8);
    expect(body['terms'], {'reward_value': 18, 'exclusion_note': 'Shoes only'});
    expect(find.text('Today’s coupons'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('custom benefit is required and cannot duplicate conditions',
      (tester) async {
    final repo = await _open(tester, daily: true);
    await _tap(tester, find.text('Create daily coupon'));
    await _type(tester, 'Custom offer');
    await _enter(tester, 'custom_headline', 'Free fitting');
    await _enter(tester, 'custom_summary', 'Selected items');
    await _enter(tester, 'exclusion_note', 'Selected items.');
    await _enter(tester, 'batch-count', '4');
    await _tap(tester, find.text('Publish coupon'));
    expect(
        find.textContaining('Describe the customer benefit'), findsOneWidget);
    expect(repo.posts, isEmpty);
    await _enter(tester, 'custom_summary', 'No fitting fee · Selected items');
    await _tap(tester, find.text('Publish coupon'));
    final terms = repo.posts.single['terms'];
    expect(terms['custom_summary'], 'No fitting fee');
    expect(terms['exclusion_note'], 'Selected items.');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('editing yesterday’s terms drops its repeat link',
      (tester) async {
    final repo = await _open(tester, daily: true);
    await _tap(tester, find.text('Repeat for today'));
    await _tap(tester, find.text('Edit offer details'));
    await _enter(tester, 'exclusion_note', 'All customers');
    await _tap(tester, find.text('Publish coupon'));
    final body = repo.posts.single;
    expect(body.containsKey('repeatFromId'), isFalse);
    expect(body['claimLimit'], 15);
    expect(body['title'], 'Flat 12% off');
    expect(body['terms']['exclusion_note'], 'All customers');
    await tester.pumpWidget(const SizedBox());
  });

  for (final renew in [true, false]) {
    testWidgets(
        renew
            ? 'renewal keeps the ID and clears expired dates'
            : 'editing an inactive offer leaves it paused', (tester) async {
      final repo = await _open(tester, rows: [
        {
          ..._existing,
          'status': renew ? 'ENDED' : 'PAUSED',
          'canRenew': renew,
          if (renew) ...{'validFrom': '2024-01-01', 'validUntil': '2024-01-12'}
        },
      ]);
      await _tap(tester, find.text(renew ? 'Renew' : 'Edit'));
      await _tap(
          tester, find.text(renew ? 'Publish renewed offer' : 'Save changes'));
      final body = repo.posts.single;
      expect(body['id'], 'saved');
      expect(body['status'], renew ? 'LIVE' : 'PAUSED');
      expect(body.containsKey('validUntil'), isFalse);
      expect(body.containsKey('validFrom'), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
