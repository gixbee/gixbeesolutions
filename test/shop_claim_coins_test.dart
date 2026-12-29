import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/home/home_sections.dart';
import 'package:gixbee/repositories/business_repository.dart';

Future<List<RequestOptions>> _open(
  WidgetTester tester, {
  int balance = 2,
  List<Map<String, dynamic>> coupons = const [],
  bool requiresClaim = true,
  bool Function()? available,
}) async {
  await tester.binding.setSurfaceSize(const Size(320, 700));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final requests = <RequestOptions>[];
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    requests.add(request);
    final data = switch (request.path) {
      '/businesses/shop-coins' => {'balance': balance},
      '/businesses/shop-offer-claims' => coupons,
      '/businesses/shop-offers' => [
          if (available?.call() ?? true) {'id': 'unit', 'claimMode': 'CLAIM'},
        ],
      '/businesses/shop-offers/unit/claim' => {
          'id': 'claim',
          'offerId': 'unit',
          'code': 'GX-8A7B',
          'status': 'ACTIVE',
          'coinsCharged': 2,
        },
      _ => throw StateError('Unexpected route: ${request.path}'),
    };
    handler.resolve(
        Response(requestOptions: request, statusCode: 200, data: data));
  }));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      businessRepositoryProvider.overrideWithValue(BusinessRepository(dio))
    ],
    child: MaterialApp(
        theme: ThemeData(splashFactory: InkRipple.splashFactory),
        home: Scaffold(
            body: SingleChildScrollView(
          child: ClaimDealSheet(
              deal: DealEntry(
            id: 'unit',
            title: 'Lunch',
            code: 'PUBLIC',
            discount: '15% off · Weekdays only',
            requiresClaim: requiresClaim,
          )),
        ))),
  ));
  await tester.pumpAndSettle();
  return requests;
}

void main() {
  testWidgets('Shop claims require a deliberate two-coin confirmation',
      (tester) async {
    final requests = await _open(tester);
    expect(find.text('15% off · Weekdays only'), findsOneWidget);
    expect(
        find.byWidgetPredicate(
            (w) => w is SelectableText && w.data == 'PUBLIC'),
        findsNothing);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    await tester.tap(find.text('Claim for 2 shop coins'));
    await tester.pumpAndSettle();
    final action = requests.singleWhere((r) => r.method == 'POST');
    expect(action.data, {'acceptCoins': 2});
    expect(
        find.byWidgetPredicate(
            (w) => w is SelectableText && w.data == 'GX-8A7B'),
        findsOneWidget);
    expect(find.text('Claim for 2 shop coins'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('No automatic debit, order or claim with an empty balance',
      (tester) async {
    final requests = await _open(tester, balance: 0);
    expect(find.text('Buy 2 shop coins · ₹2'), findsOneWidget);
    expect(find.text('Pending payments'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A stale listing never prompts for a coin purchase',
      (tester) async {
    final requests = await _open(tester, balance: 0, available: () => false);
    final check =
        requests.singleWhere((r) => r.path == '/businesses/shop-offers');
    expect(check.queryParameters, {'offerId': 'unit'});
    expect(find.text('Buy 2 shop coins · ₹2'), findsNothing);
    expect(find.textContaining('no longer available'), findsOneWidget);
    expect(find.text('Refresh'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets('Inventory is checked again before opening checkout',
      (tester) async {
    int checks = 0;
    final requests =
        await _open(tester, balance: 0, available: () => checks++ == 0);
    await tester.tap(find.text('Buy 2 shop coins · ₹2'));
    await tester.pumpAndSettle();
    expect(checks, 2);
    expect(find.textContaining('no longer available'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('A previously issued code remains usable when sales are paused',
      (tester) async {
    final requests =
        await _open(tester, balance: 0, available: () => false, coupons: [
      {'offerId': 'unit', 'status': 'ACTIVE', 'code': 'GX-8A7B'},
    ]);
    expect(
        find.byWidgetPredicate(
            (w) => w is SelectableText && w.data == 'GX-8A7B'),
        findsOneWidget);
    expect(requests.where((r) => r.path == '/businesses/shop-offers'), isEmpty);
    expect(find.text('Buy 2 shop coins · ₹2'), findsNothing);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets('A refunded claim does not offer another debit', (tester) async {
    final requests = await _open(tester, coupons: [
      {'offerId': 'unit', 'status': 'CANCELLED', 'coinsRefunded': 2},
    ]);
    expect(
        find.text('Coupon cancelled · 2 shop coins refunded'), findsOneWidget);
    expect(find.text('Claim for 2 shop coins'), findsNothing);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets('General offers remain free and keep the public code',
      (tester) async {
    final requests = await _open(tester, requiresClaim: false);
    expect(
        find.byWidgetPredicate(
            (w) => w is SelectableText && w.data == 'PUBLIC'),
        findsOneWidget);
    expect(requests, isEmpty);
  });
}
