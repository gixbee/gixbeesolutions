import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/shop_offers_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/services/user_access.dart';
import 'package:gixbee/shared/models/business.dart';

class _Allowed extends UserAccessController {
  @override
  UserAccess build() => const UserAccess();
}

final _shop = Business(
    id: 'unit',
    ownerId: 'owner',
    name: 'Market',
    status: 'VERIFIED',
    type: 'SHOP');
const _walkIn = {
  'id': 'walk',
  'title': 'Lunch special',
  'kind': 'NORMAL',
  'claimMode': 'DISPLAY',
  'status': 'LIVE',
  'usableToday': true,
  'terms': {'exclusion_note': 'Weekdays only'},
};

Map<String, dynamic> _batch() => {
      'id': 'coupon',
      'offerId': 'walk',
      'repeatFromId': 'yesterday',
      'status': 'LIVE',
      'title': 'Lunch coupon',
      'claimMode': 'CLAIM',
      'total': 10,
      'claimed': 2,
      'redeemed': 1,
      'available': 7,
      'serviceDate': DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 330))
          .toIso8601String()
          .substring(0, 10),
    };

Future<List<RequestOptions>> _open(
    WidgetTester tester, List<Map<String, dynamic>> rows,
    {bool cashier = false}) async {
  await tester.binding.setSurfaceSize(const Size(320, 850));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final writes = <RequestOptions>[];
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    if (options.method != 'GET') writes.add(options);
    final data = switch (options.path) {
      '/businesses/unit/subscription' => {
          'planCode': 'PRO',
          'status': 'ACTIVE',
          'startsAt': '2035-01-01T00:00:00Z',
          'expiresAt': '2035-01-31T00:00:00Z',
          'usage': {
            'liveOffers': 1,
            'dailyBatches': 1,
            'activeOperators': 0,
            'pendingOperators': 0,
          },
          'plans': [
            {
              'code': 'PRO',
              'pricePaise': 39900,
              'validityDays': 30,
              'generalOffers': null,
              'dailyBatches': 5,
              'couponsPerBatch': 100,
              'operators': 5,
              'repeatYesterday': true,
            }
          ],
          'yesterdayBatches': [
            {'id': 'yesterday', 'title': 'Old batch', 'claimLimit': 10}
          ],
        },
      '/businesses/unit/offers' => rows,
      _ => null,
    };
    handler.resolve(Response(requestOptions: options, data: data));
  }));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      userAccessProvider.overrideWith(_Allowed.new),
      businessRepositoryProvider.overrideWithValue(BusinessRepository(dio))
    ],
    child: MaterialApp(
      theme: ThemeData(splashFactory: InkRipple.splashFactory),
      home: ShopOffersScreen(
          business: _shop,
          initialTab: cashier ? 1 : 0,
          isOperator: cashier,
          canManageOffers: !cashier),
    ),
  ));
  await tester.pumpAndSettle();
  return writes;
}

void main() {
  testWidgets('walk-in search combines with schedule filter and can be reset',
      (tester) async {
    final writes = await _open(tester, [
      _walkIn,
      {
        ..._walkIn,
        'id': 'sale',
        'title': 'Spring sale',
        'validFrom': '2099-01-01'
      },
      {
        ..._walkIn,
        'id': 'package',
        'title': 'Enquiry package',
        'kind': 'PACKAGE'
      },
    ]);
    expect(find.text('Enquiry package'), findsNothing);
    await tester.tap(find.text('Search & filter'));
    await tester.pumpAndSettle();
    final scheduled = find.widgetWithText(ChoiceChip, 'Scheduled');
    await tester.ensureVisible(scheduled);
    await tester.pumpAndSettle();
    await tester.tap(scheduled);
    await tester.pumpAndSettle();
    expect(find.text('Spring sale'), findsOneWidget);
    expect(find.text('Lunch special'), findsNothing);
    await tester.enterText(find.byType(TextField), 'WEEKDAYS');
    await tester.pumpAndSettle();
    expect(find.text('Spring sale'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'lunch');
    await tester.pumpAndSettle();
    expect(find.text('No matching offers'), findsOneWidget);
    await tester.tap(find.text('Show all offers'));
    await tester.pumpAndSettle();
    expect(find.text('Lunch special'), findsOneWidget);
    expect(writes, isEmpty);
  });

  testWidgets(
      'linked coupon opens the current batch and prevents a duplicate repeat',
      (tester) async {
    final writes = await _open(tester, [_walkIn, _batch()]);
    expect(find.text('Use as daily coupon'), findsNothing);
    await tester.tap(find.text('Manage coupon'));
    await tester.pumpAndSettle();
    expect(find.text('Repeated today. Manage the new batch below.'),
        findsOneWidget);
    expect(find.text('Repeat for today'), findsNothing);
    expect(find.text('7 of 10 unclaimed'), findsOneWidget);
    expect(find.text('Change total'), findsOneWidget);
    expect(find.text('Lunch coupon'), findsOneWidget);
    expect(writes, isEmpty);
    await tester.tap(find.byKey(const ValueKey('batch-switch-coupon')));
    await tester.pumpAndSettle();
    expect(writes.single.method, 'PATCH');
    expect(writes.single.path, '/businesses/unit/shop-offers/coupon');
    expect(writes.single.data, {'paused': true});
  });

  testWidgets('cashier can read stock without access to publishing controls',
      (tester) async {
    final writes = await _open(tester, [_walkIn, _batch()], cashier: true);
    expect(find.text('7 of 10 unclaimed'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    for (final label in [
      'Walk-in offers',
      'Change total',
      'Repeat for today',
      'Create daily coupon'
    ]) {
      expect(find.text(label), findsNothing);
    }
    await tester.tap(find.text('Coupon details'));
    await tester.pumpAndSettle();
    expect(find.text('No additional conditions.'), findsOneWidget);
    expect(writes, isEmpty);
  });
}
