import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';

void main() {
  test('business cover and location are read without changing registration',
      () {
    final business = Business.fromJson({
      'id': 'hall',
      'name': 'Town Hall',
      'type': 'SERVICE',
      'location': 'Kochi, Kerala',
      'coverImageUrl': '/uploads/hall.jpg',
    });
    expect(business.address, 'Kochi, Kerala');
    expect(business.coverImageUrl, '/uploads/hall.jpg');
    expect(business.toJson(), isNot(contains('coverImageUrl')));
  });

  testWidgets('business cards fit a narrow layout and show real request counts',
      (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        myOperatorAccessProvider.overrideWith((ref) async => []),
        myBusinessesProvider.overrideWith((ref) async => [
              Business(
                id: 'hire',
                name: 'Electrical and Engineering Services',
                address: 'A long business address in Pathanamthitta, Kerala',
                type: 'HIRING',
                hiringProfile: const {'employerKind': 'DIRECT'},
                ownerId: 'owner',
                status: 'VERIFIED',
                pendingActionCount: 2,
              ),
              Business(
                id: 'rental',
                name: 'Equipment Rentals',
                type: 'RENTAL',
                ownerId: 'owner',
                status: 'VERIFIED',
              ),
            ]),
        hasUnreadNotificationsProvider.overrideWith((ref) async => false),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.35)),
          child: child!,
        ),
        home: const BusinessUnitDashboard(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Hire Employee Status'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Dashboard'), 180,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Requests'), findsOneWidget);
    expect(find.text('Add Business'), findsOneWidget);
  });
}
