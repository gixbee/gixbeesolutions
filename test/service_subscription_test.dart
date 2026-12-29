import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/service_subscription_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/repositories/events_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/models/business_subscription.dart';
import 'service_subscription_fixture.dart';

final _business = Business(
    id: 'studio',
    ownerId: 'owner',
    name: 'Studio',
    status: 'VERIFIED',
    type: 'SERVICE',
    serviceType: 'MAKEUP');

Future<List<RequestOptions>> _show(
    WidgetTester tester, Widget screen, Map<String, dynamic> data,
    {double width = 320}) async {
  await tester.binding.setSurfaceSize(Size(width, 850));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final requests = <RequestOptions>[];
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    requests.add(request);
    handler.resolve(Response(requestOptions: request, data: data));
  }));
  await tester.pumpWidget(ProviderScope(overrides: [
    businessRepositoryProvider.overrideWithValue(BusinessRepository(dio)),
  ], child: MaterialApp(home: screen)));
  await tester.pumpAndSettle();
  return requests;
}

void main() {
  test('service searches keep the selected calendar day', () async {
    final dio = Dio();
    final sent = <RequestOptions>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      sent.add(request);
      handler.resolve(Response(requestOptions: request, data: []));
    }));
    final events = EventsRepository(dio);
    for (final type in ['PHOTOGRAPHY', 'CATERING', 'DECORATION', 'MAKEUP']) {
      await events.discover(type, 'city', day: '2030-01-03');
      expect(sent.last.queryParameters['day'], '2030-01-03');
      expect(sent.last.queryParameters['serviceType'], type);
    }
  });

  test('only service orders use the service route and confirmed server quote',
      () async {
    final dio = Dio();
    late RequestOptions sent;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      sent = request;
      handler
          .resolve(Response(requestOptions: request, data: {'orderId': 'o'}));
    }));
    final sub = ServiceSubscription.fromJson(servicePlanFixture('STARTER'));
    await BusinessRepository(dio)
        .createSubscriptionOrder('studio', sub.plans.last, sub.grantId);
    expect(sent.method, 'POST');
    expect(sent.path, '/payments/service-subscription/order');
    expect(sent.data, {
      'businessId': 'studio',
      'grantId': 'grant',
      'planCode': 'PRO',
      'amountPaise': 8000,
    });
  });

  for (final code in ['FREE', 'STARTER', 'PRO']) {
    test(
        '$code checks business-wide limits, reservations and calendar permissions',
        () {
      final plan =
          ServiceSubscription.fromJson(servicePlanFixture(code)).current;
      final sub = ServiceSubscription.fromJson(servicePlanFixture(
        code,
        usedPackages: plan.packages,
        usedPhotos: plan.photos - 1,
        operators: [for (var i = 1; i < plan.operators; i++) 'u$i'],
        pending: plan.operators > 0 ? 1 : 0,
      ));
      expect(sub.allows(ServiceFeature.packages), isFalse);
      expect(sub.allows(ServiceFeature.photos), isTrue);
      expect(sub.allows(ServiceFeature.photos, delta: 1), isFalse);
      expect(sub.allows(ServiceFeature.operators), isFalse);
      expect(
          sub.allows(ServiceFeature.operators, userId: 'u1'), code != 'FREE');
      expect(sub.allows(ServiceFeature.onlineCalendar), code != 'FREE');
      expect(sub.allows(ServiceFeature.offlineCalendar), code != 'FREE');
      expect(sub.upgradeFor(ServiceFeature.packages)?.code,
          {'FREE': 'STARTER', 'STARTER': 'PRO'}[code]);
    });
  }

  test(
      'after expiry excess packages and photos are retained, new additions are locked',
      () {
    final sub = ServiceSubscription.fromJson(
        servicePlanFixture('FREE', usedPackages: 10, usedPhotos: 8)
          ..addAll({'lastPlan': 'PRO', 'status': 'EXPIRED'}));
    expect(sub.packages, 10);
    expect(sub.photos, 8);
    expect(sub.allows(ServiceFeature.packages), isFalse);
    expect(sub.allows(ServiceFeature.photos), isFalse);
    expect(sub.upgradeFor(ServiceFeature.photos)?.code, 'PRO');
    expect(sub.allows(ServiceFeature.photos, delta: -6), isTrue);
  });

  testWidgets(
      'the fourth package prompts only on demand and opens the correct business plans',
      (tester) async {
    final data = servicePlanFixture('FREE', usedPackages: 3);
    var opened = false;
    final requests = await _show(
        tester,
        Scaffold(
          body: Consumer(
              builder: (context, ref, _) => TextButton(
                  onPressed: () async {
                    opened = await allowServiceFeature(
                        context, ref, _business, ServiceFeature.packages);
                  },
                  child: const Text('Create Package'))),
        ),
        data);
    expect(requests, isEmpty);
    await tester.tap(find.text('Create Package'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Free allows 3 active service packages'),
        findsOneWidget);
    expect(find.textContaining('Starter includes 8 active service packages'),
        findsOneWidget);
    await tester.tap(find.text('Upgrade to Starter · ${businessPrice(19900)}'));
    await tester.pumpAndSettle();
    expect(find.text('Service plans'), findsOneWidget);
    expect(find.text('Studio'), findsOneWidget);
    expect(
        requests.every((r) =>
            r.path == '/businesses/studio/service-subscription' &&
            r.method == 'GET'),
        isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(opened, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [320.0, 768.0, 1200.0]) {
    testWidgets('service plans show renewal and quoted upgrade at $width',
        (tester) async {
      final requests = await _show(
          tester,
          ServiceSubscriptionScreen(business: _business),
          servicePlanFixture('STARTER'),
          width: width);
      expect(requests.single.path, '/businesses/studio/service-subscription');
      expect(find.text('Recommended'), findsOneWidget);
      expect(find.text('8 service packages'), findsOneWidget);
      expect(find.text('6 business photos'), findsOneWidget);
      expect(find.text('2 additional operators'), findsOneWidget);
      expect(find.text('Online calendar management'), findsNWidgets(3));
      expect(find.text('Offline calendar management'), findsNWidgets(3));
      expect(find.textContaining('coupon'), findsNothing);
      expect(
          find.text('Renew Starter · ${businessPrice(19900)}'), findsOneWidget);
      final upgrade = find.text('Upgrade to Pro · ${businessPrice(8000)}');
      await tester.ensureVisible(upgrade);
      await tester.pumpAndSettle();
      await tester.tap(upgrade);
      await tester.pumpAndSettle();
      expect(find.text('Pay ${businessPrice(8000)}'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(requests.every((r) => r.method == 'GET'), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Free calendar is gated, Starter can open management',
      (tester) async {
    for (final code in ['FREE', 'STARTER']) {
      await _show(
          tester,
          ServiceCalendarGate(
              business: _business, child: const Text('Availability editor')),
          servicePlanFixture(code));
      if (code == 'FREE') {
        expect(find.text('Upgrade to Starter'), findsOneWidget);
        expect(find.textContaining('₹199'), findsOneWidget);
        expect(find.text('Availability editor'), findsNothing);
      } else {
        expect(find.text('Availability editor'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    }
  });
}
