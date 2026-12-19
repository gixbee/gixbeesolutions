import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/shared/models/business.dart';

void main() {
  testWidgets('business cards fit a narrow layout and show real request counts',
      (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(ProviderScope(
      overrides: [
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
                status: 'PENDING',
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
    expect(find.text('Items'), findsOneWidget);
    expect(find.text('Requests'), findsOneWidget);
    expect(find.text('Add Business'), findsOneWidget);
  });
}
