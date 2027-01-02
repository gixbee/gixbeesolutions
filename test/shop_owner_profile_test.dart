import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/deleted_businesses_screen.dart';
import 'package:gixbee/features/business/shop_gallery_screen.dart';
import 'package:gixbee/features/business/shop_profile_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';

final _shop = Business(
    id: 'shop',
    type: 'SHOP',
    name: 'Market',
    status: 'VERIFIED',
    ownerId: 'owner');

Future<List<RequestOptions>> _open(WidgetTester tester, Widget screen) async {
  await tester.binding.setSurfaceSize(const Size(360, 920));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final requests = <RequestOptions>[];
  final profile = <String, dynamic>{
    'name': 'Market',
    'category': 'Opticals',
    'phone': '+919876543210',
    'address': 'City Centre',
    'openingHours': '9 am – 5 pm',
    'gstin': '32ABCDE1234F1Z0',
    'canEdit': true,
    'verified': true,
  };
  var photos = ['/uploads/a.jpg', '/uploads/b.jpg'];
  final deleted = [
    {
      'type': 'SHOP',
      'name': 'Market',
      'id': 'shop',
      'remainingDays': 2,
      'kept': {'offers': 2, 'coupons': 7, 'refunds': 1}
    },
    {'type': 'SERVICE', 'name': 'Studio', 'id': 'studio', 'remainingDays': 8}
  ];
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    requests.add(request);
    if (request.method == 'PATCH') {
      if (request.path.endsWith('/shop-gallery')) {
        photos = List<String>.from(request.data['photos']);
      } else {
        profile.addAll(request.data);
      }
    } else if (request.path == '/businesses/shop/restore') {
      deleted.removeWhere((row) => row['id'] == 'shop');
    }
    final result = switch (request.path) {
      '/businesses/shop/shop-profile' => profile,
      '/businesses/deleted' => [...deleted],
      '/businesses/shop/subscription' => {
          'planCode': 'FREE',
          'status': 'FREE',
          'photos': photos,
          'plans': [
            {
              'code': 'FREE',
              'pricePaise': 0,
              'validityDays': 0,
              'generalOffers': 1,
              'dailyBatches': 0,
              'couponsPerBatch': 0,
              'operators': 0
            }
          ],
          'usage': {
            'liveOffers': 0,
            'dailyBatches': 0,
            'activeOperators': 0,
            'pendingOperators': 0
          }
        },
      _ => <String, dynamic>{},
    };
    handler.resolve(Response(requestOptions: request, data: result));
  }));
  await tester.pumpWidget(ProviderScope(
      overrides: [
        businessRepositoryProvider.overrideWithValue(BusinessRepository(dio)),
      ],
      child: MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: screen)));
  await tester.pumpAndSettle();
  return requests;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'shop contact and billing validate independently and preserve the pin and name',
      (tester) async {
    final sent = await _open(tester, ShopProfileScreen(business: _shop));
    await _tap(tester, find.text('Edit contact & hours'));
    await tester.enterText(find.byType(TextFormField).first, '1234');
    await _tap(tester, find.text('Save'));
    expect(find.text('Enter a 10-digit phone number.'), findsOneWidget);
    expect(sent.where((r) => r.method == 'PATCH'), isEmpty);
    await tester.enterText(find.byType(TextFormField).first, '9123456789');
    await tester.enterText(
        find.byType(TextFormField).last, 'Daily 8 am – 4 pm');
    await _tap(tester, find.text('Save'));
    expect(sent.singleWhere((r) => r.method == 'PATCH').data,
        {'phone': '9123456789', 'openingHours': 'Daily 8 am – 4 pm'});
    expect(find.text('Daily 8 am – 4 pm'), findsOneWidget);
    // Let the app-wide success message clear the next sheet's Save button.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Edit billing'));
    await tester.enterText(find.byType(TextFormField), 'bad');
    await _tap(tester, find.text('Save'));
    expect(find.text('Enter 15 letters and numbers.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '32abcde1234f1z1');
    await _tap(tester, find.text('Save'));
    expect(sent.lastWhere((r) => r.method == 'PATCH').data,
        {'gstin': '32ABCDE1234F1Z1'});
    expect(find.text('32ABCDE1234F1Z1'), findsOneWidget);
  });

  testWidgets('operator never sees owner billing or edit controls',
      (tester) async {
    await _open(tester, ShopProfileScreen(business: _shop, isOperator: true));
    expect(find.text('City Centre'), findsOneWidget);
    for (final label in [
      'Edit contact & hours',
      'Edit billing',
      'Delete Business',
      '32ABCDE1234F1Z0'
    ]) {
      expect(find.text(label), findsNothing);
    }
  });

  testWidgets(
      'deleted shop list isolates makeup, shows counts, refreshes after restore',
      (tester) async {
    final sent =
        await _open(tester, const DeletedBusinessesScreen(shopOnly: true));
    expect(find.text('Studio'), findsNothing);
    expect(find.text('2 days left to restore'), findsOneWidget);
    expect(find.textContaining('7 coupon records'), findsOneWidget);
    await _tap(tester, find.text('View history'));
    expect(find.text('Business history'), findsOneWidget);
    expect(find.text('Coupon records kept · 7'), findsOneWidget);
    expect(sent.where((r) => r.method == 'POST'), isEmpty);
    await _tap(tester, find.text('Close'));
    await _tap(tester, find.text('Restore Business'));
    expect(sent.singleWhere((r) => r.method == 'POST').path,
        '/businesses/shop/restore');
    expect(find.text('No deleted businesses'), findsOneWidget);
  });

  testWidgets('shop deletion requires confirmation', (tester) async {
    final sent = await _open(tester, ShopProfileScreen(business: _shop));
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Delete Business'));
    expect(find.text('Delete business?'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(sent.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets('gallery cover and order persist as one ordered list',
      (tester) async {
    final sent = await _open(tester, ShopGalleryScreen(business: _shop));
    await _tap(tester, find.byTooltip('Set as cover').last);
    expect(sent.lastWhere((r) => r.method == 'PATCH').data, {
      'photos': ['/uploads/b.jpg', '/uploads/a.jpg']
    });
    await _tap(tester, find.byTooltip('Move later').first);
    expect(sent.lastWhere((r) => r.method == 'PATCH').data, {
      'photos': ['/uploads/a.jpg', '/uploads/b.jpg']
    });
  });

  testWidgets('operator only sees the public gallery', (tester) async {
    await _open(tester, ShopGalleryScreen(business: _shop, isOperator: true));
    expect(find.text('Cover'), findsOneWidget);
    expect(find.text('Upload Photos'), findsNothing);
    expect(find.byTooltip('Remove photo'), findsNothing);
    expect(find.byTooltip('Set as cover'), findsNothing);
  });
}
