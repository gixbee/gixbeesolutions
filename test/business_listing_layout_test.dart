import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/business/list_business_type_screen.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/shared/models/business.dart';

Future<void> _open(WidgetTester tester, Widget screen,
    {Business? business,
    double scale = 2,
    double width = 320,
    Brightness brightness = Brightness.light}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 680);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      currentUserProvider.overrideWith((ref) async => null),
      hasUnreadNotificationsProvider.overrideWith((ref) async => false),
      if (business != null)
        myBusinessesProvider.overrideWith((ref) async => [business]),
    ],
    child: MaterialApp(
      theme: ThemeData(brightness: brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: screen,
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final text = find.text(label);
  await tester.ensureVisible(text);
  await tester.pumpAndSettle();
  await tester.tap(text);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'large text keeps the review state and address readable on narrow phones',
      (tester) async {
    const address = 'A long street name in Pathanamthitta, Kerala';
    await _open(tester, const BusinessUnitDashboard(),
        business: Business(
          id: 'review',
          name: 'Acme Staffing',
          address: address,
          ownerId: 'owner',
          type: 'HIRING',
          status: 'NEEDS_CHANGES',
        ));
    await tester.scrollUntilVisible(find.text('NEEDS CHANGES'), 180,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('NEEDS CHANGES'), findsOneWidget);
    expect(tester.getBottomLeft(find.text('NEEDS CHANGES')).dy,
        lessThan(tester.getTopLeft(find.text('Add Business')).dy));
    expect(tester.getTopLeft(find.text(address)).dy,
        greaterThan(tester.getBottomLeft(find.text('NEEDS CHANGES')).dy));
    await tester.ensureVisible(find.text('Update & Resubmit'));
    await tester.pumpAndSettle();
    expect(find.text('Update & Resubmit').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'actions align and a wide badge stays inside its own button width',
      (tester) async {
    await _open(tester, const BusinessUnitDashboard(),
        scale: 1,
        width: 360,
        business: Business(
          id: 'hire',
          name: 'Acme Staffing',
          ownerId: 'owner',
          type: 'HIRING',
          status: 'VERIFIED',
          pendingActionCount: 123,
        ));
    final status = tester
        .getRect(find.widgetWithText(OutlinedButton, 'Hire Employee Status'));
    final operators =
        tester.getRect(find.widgetWithText(FilledButton, 'Operators'));
    final badge = tester.getRect(find.text('123'));
    expect(status.top, operators.top);
    expect(status.bottom, operators.bottom);
    expect(badge.right, lessThan(status.right));
    expect(badge.left, greaterThan(status.left));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'shop registration shows the category that will be saved and an accurate step',
      (tester) async {
    await _open(tester, const ListBusinessTypeScreen(),
        brightness: Brightness.dark);
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
            .onPressed,
        isNull);
    await _tap(tester, 'Shop');
    await _tap(tester, 'Continue');
    expect(find.text('Step 2 of 3'), findsOneWidget);
    await _tap(tester, '💍 Jewellery');
    expect(find.text('Shop · Jewellery'), findsOneWidget);
    expect(find.text('Step 3 of 3'), findsOneWidget);
    expect(find.text('Shop category'), findsNothing);
    expect(find.text('Submit Application').hitTestable(), findsOneWidget);
    await tester.ensureVisible(find.text('Upload registration or tax ID'));
    await tester.pumpAndSettle();
    expect(find.text('Upload registration or tax ID').hitTestable(),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'event service selection and contact controls fit a narrow large-text screen',
      (tester) async {
    await _open(tester, const ListBusinessTypeScreen());
    await _tap(tester, 'Service Business');
    await _tap(tester, 'Continue');
    expect(find.text('Step 2 of 2'), findsOneWidget);
    await _tap(tester, 'Photography');
    expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Photography'))
            .selected,
        isTrue);
    final map = find.text('Pin exact location on map');
    await tester.ensureVisible(map);
    await tester.pumpAndSettle();
    expect(map.hitTestable(), findsOneWidget);
    expect(find.byType(BackButton).hitTestable(), findsOneWidget);
    expect(find.text('Submit Application').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
