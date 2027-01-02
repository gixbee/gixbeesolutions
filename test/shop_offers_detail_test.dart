import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/home/shop_directory_screen.dart';
import 'package:gixbee/features/home/shop_discovery.dart';
import 'package:gixbee/features/home/shop_offers_detail.dart';
import 'package:gixbee/theme.dart';

Map<String, dynamic> _batch(String id, {bool paused = false, int left = 3}) => {
      'id': id,
      'businessId': 'shop',
      'title': 'Coupon $id',
      'claimMode': 'CLAIM',
      'paused': paused,
      'serviceDate': shopTodayIst(),
      'available': left,
      'total': 20,
    };

Map<String, dynamic> _claim(String status, {String shop = 'shop'}) => {
      'id': 'issued',
      'businessId': shop,
      'offerId': 'A',
      'status': status,
      'serviceDate': shopTodayIst(),
      'code': 'GX-1234',
      'offerTitle': 'Original benefit',
    };

Future<void> _open(
  WidgetTester tester, {
  required List<Map<String, dynamic>> offers,
  List<Map<String, dynamic>> claims = const [],
  bool coupons = true,
  bool owner = false,
}) async {
  await tester.binding.setSurfaceSize(const Size(320, 680));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final discovery = ShopDiscovery.fromJson({
    'shops': [
      {
        'id': 'other',
        'name': 'Same Dental',
        'offers': [_batch('Other')]
      },
      {
        'id': 'shop',
        'name': 'Same Dental',
        'category': 'Dental',
        'location': 'Tiruvalla',
        'openingHours': '9 AM – 6 PM',
        'phone': '1234567890',
        'isOwner': owner,
        'offers': offers,
      },
    ],
  });
  await tester.pumpWidget(ProviderScope(
    overrides: [
      shopDiscoveryProvider.overrideWith((ref) async => discovery),
      customerCouponsProvider.overrideWith((ref) async => claims),
    ],
    child: MaterialApp(
      theme: GixbeeTheme.lightTheme(null),
      home: MediaQuery(
        data: const MediaQueryData(
            size: Size(320, 680), textScaler: TextScaler.linear(1.25)),
        child: ShopOffersDetail(businessId: 'shop', showCoupons: coupons),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'Walk-in terms, enquiry and daily tabs stay separate at narrow widths',
      (tester) async {
    await _open(tester, coupons: false, offers: [
      {
        'id': 'walk',
        'claimMode': 'DISPLAY',
        'title': 'Dental check-up',
        'discount': '10% off',
        'exclusionNote': 'Excludes prior appointments',
      },
      _batch('A'),
      _batch('B', paused: true),
    ]);
    expect(find.text('Clinic offers (1)'), findsOneWidget);
    expect(find.text('Daily coupons (1)'), findsOneWidget);
    expect(find.text('Coupon A'), findsNothing);
    expect(find.text('9 AM – 6 PM'), findsOneWidget);
    await tester.tap(find.text('Send enquiry'));
    await tester.pumpAndSettle();
    expect(find.byType(ShopEnquiryScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Offer terms'), 180);
    await tester.pumpAndSettle();
    expect(find.text('10% off'), findsOneWidget);
    await tester.tap(find.text('Offer terms'));
    await tester.pumpAndSettle();
    expect(find.text('Excludes prior appointments'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('View daily coupons'), 180);
    await tester.pumpAndSettle();
    await tester.tap(find.text('View daily coupons'));
    await tester.pumpAndSettle();
    expect(find.text('Dental check-up'), findsNothing);
    expect(find.text('Coupon A'), findsOneWidget);
    expect(find.text('Coupon B'), findsNothing);
    expect(find.text('3 of 20 coupons remaining'), findsOneWidget);
    expect(find.textContaining('Resets in'), findsOneWidget);
    expect(find.text('Claim coupon · 2 coins'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final status in ['ACTIVE', 'REDEEMED']) {
    testWidgets(
        '$status pass stays accessible when paused and blocks other batches',
        (tester) async {
      await _open(tester,
          offers: [_batch('A', paused: true), _batch('B')],
          claims: [_claim(status)]);
      expect(find.text('Original benefit'), findsOneWidget);
      expect(find.text('Open coupon pass'), findsOneWidget);
      expect(find.text('Claim coupon · 2 coins'), findsNothing);
      expect(find.text('Coupon B'), findsOneWidget);
    });
  }

  testWidgets('Only cancelled and sold out batches are gated after a refund',
      (tester) async {
    await _open(tester, offers: [
      _batch('A'),
      _batch('B'),
      _batch('C', left: 0)
    ], claims: [
      _claim('CANCELLED'),
      _claim('ACTIVE', shop: 'other'),
    ]);
    expect(find.text('Open coupon pass'), findsNothing);
    expect(find.textContaining('This coupon was cancelled'), findsOneWidget);
    expect(find.text('Sold out today'), findsOneWidget);
    expect(find.text('Claim coupon · 2 coins'), findsOneWidget);
  });

  testWidgets('Paused inventory is distinguished from an empty shop',
      (tester) async {
    await _open(tester, offers: [_batch('A', paused: true)]);
    expect(find.textContaining('Claiming paused'), findsOneWidget);
    expect(find.text('Claim coupon · 2 coins'), findsNothing);
  });

  testWidgets('The owner can inspect stock without claiming', (tester) async {
    await _open(tester, offers: [_batch('A')], owner: true);
    expect(find.text('3 of 20 coupons remaining'), findsOneWidget);
    expect(find.text('Claim coupon · 2 coins'), findsNothing);
  });
}
