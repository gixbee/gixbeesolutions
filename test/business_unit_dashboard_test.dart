import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/business/list_business_type_screen.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/widgets/gx_empty.dart';
import 'package:gixbee/shared/widgets/gx_skeleton.dart';

Widget _host(FutureOr<List<Business>> Function() create,
        {Future<List<Map<String, dynamic>>> Function()? access}) =>
    ProviderScope(
      overrides: [
        myBusinessesProvider.overrideWith((ref) => create()),
        myOperatorAccessProvider.overrideWith((ref) async =>
            access == null ? <Map<String, dynamic>>[] : await access()),
        hasUnreadNotificationsProvider.overrideWith((ref) async => false),
      ],
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: const BusinessUnitDashboard(),
      ),
    );

Business _biz(String id, String name, String type, String status) => Business(
      id: id,
      name: name,
      type: type,
      hiringProfile: type == 'HIRING' ? const {'employerKind': 'DIRECT'} : null,
      ownerId: 'owner_1',
      status: status,
    );

void main() {
  group('BusinessUnitDashboard', () {
    testWidgets('loading → renders skeleton placeholders, not an empty state',
        (tester) async {
      // A future that never completes keeps the provider in AsyncLoading.
      final never = Completer<List<Business>>();
      await tester.pumpWidget(_host(() => never.future));
      await tester.pump(); // build (loading branch)
      await tester.pump(const Duration(milliseconds: 300)); // skeleton frame

      expect(find.byType(GxSkeleton), findsWidgets);
      // Neither empty nor error copy should show while loading.
      expect(find.text('No businesses yet'), findsNothing);
      expect(find.byType(GxEmptyState), findsNothing);
    });

    testWidgets('data → renders one card per business with its type label',
        (tester) async {
      await tester.pumpWidget(_host(() async => [
            _biz('bz_0001', 'Sharma Plumbing', 'HIRING', 'VERIFIED'),
            _biz('bz_0002', 'Grand Banquet Hall', 'RENTAL', 'VERIFIED'),
          ]));
      await tester.pump(); // loading
      await tester.pump(); // provider resolves → data branch
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Sharma Plumbing'), findsOneWidget);
      expect(find.text('Grand Banquet Hall'), findsOneWidget);
      expect(find.text('All'), findsOneWidget);
      expect(find.text('My Business'), findsOneWidget);
      expect(find.text('My Businesses (2)'), findsOneWidget);
      expect(find.byKey(const Key('business-tab-operator')), findsNothing);
      // Type-specific sub-labels.
      expect(find.text('For Hire'), findsOneWidget);
      expect(find.text('Rental Business'), findsOneWidget);
      expect(find.text('Hire Employee'), findsOneWidget);
      expect(find.text('Hire Employee Status'), findsOneWidget);
      expect(find.text('Operators'), findsOneWidget);
      expect(find.text('Dashboard'), findsOneWidget);
      expect(find.text('Requests'), findsOneWidget);
      expect(find.text('Manage'), findsOneWidget);
      // No empty state when there is data.
      expect(find.byType(GxEmptyState), findsNothing);
    });

    testWidgets(
        'verified agency business retains its record without hiring actions',
        (tester) async {
      await tester.pumpWidget(_host(() async => [
            Business(
              id: 'agency',
              name: 'Existing agency',
              type: 'HIRING',
              ownerId: 'owner_1',
              status: 'VERIFIED',
              hiringProfile: const {'employerKind': 'STAFFING'},
            ),
          ]));
      await tester.pumpAndSettle();
      expect(find.text('Existing agency'), findsOneWidget);
      expect(find.textContaining('only to direct employers'), findsOneWidget);
      expect(find.text('Hire Employee'), findsNothing);
      expect(find.text('Hire Employee Status'), findsNothing);
      expect(find.text('Operators'), findsNothing);
      expect(find.byTooltip('More actions for Existing agency'), findsNothing);
    });

    testWidgets('data → status chip reflects each business status',
        (tester) async {
      await tester.pumpWidget(_host(() async => [
            _biz('bz_0001', 'Sharma Plumbing', 'HIRING', 'VERIFIED'),
            _biz('bz_0002', 'Grand Banquet Hall', 'RENTAL', 'PENDING'),
          ]));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Verified'), findsOneWidget);
      expect(find.text('PENDING'), findsOneWidget);
      expect(find.textContaining('Your rental business is under review.'), findsOneWidget);
      expect(find.text('Dashboard'), findsNothing);
      expect(find.text('Requests'), findsNothing);
    });

    testWidgets('no activity opens the existing Add Business categories',
        (tester) async {
      await tester.pumpWidget(_host(() async => <Business>[]));
      await tester.pumpAndSettle();

      expect(find.byType(ListBusinessTypeScreen), findsOneWidget);
      expect(find.text('List My Business'), findsNothing);
      expect(find.text('Add Business'), findsOneWidget);
      for (final type in BusinessType.values) {
        expect(find.text(type.title), findsOneWidget);
      }
    });

    for (final primary in ['HALL', 'CATERING']) {
      testWidgets('mixed $primary listing keeps hall and catalogue actions',
          (tester) async {
        await tester.pumpWidget(_host(() => [
              Business(
                id: 'mixed',
                name: 'Town Hall',
                ownerId: 'owner_1',
                type: 'SERVICE',
                serviceType: primary,
                specialty: 'Wedding receptions',
                eventServices: const [
                  'CATERING',
                  'DECORATION',
                  'HALL',
                  'PHOTOGRAPHY',
                ],
                status: 'VERIFIED',
              ),
            ]));
        await tester.pumpAndSettle();
        expect(find.text('Wedding receptions'), findsOneWidget);
        expect(find.text('Calendar'), findsOneWidget);
        expect(find.text('Requests'), findsOneWidget);
        await tester.tap(find.byTooltip('More actions for Town Hall'));
        await tester.pumpAndSettle();
        for (final label in [
          'Menu & packages',
          'Photography catalogue',
          'Decoration catalogue',
          'Catering service areas',
          'Booking register',
          if (primary == 'HALL') ...[
            'Event quotes',
            'Service calendar'
          ] else ...[
            'Manage halls',
            'Hall calendar',
            'Hall enquiries'
          ],
        ]) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        expect(tester.takeException(), isNull);
      });
    }

    for (final status in ['PENDING', 'REJECTED', 'NEEDS_CHANGES', 'VERIFIED']) {
      testWidgets('catering management actions for $status', (tester) async {
        await tester.pumpWidget(_host(() => [
              Business(
                id: 'caterer',
                name: 'Test Caterer',
                ownerId: 'owner_1',
                type: 'SERVICE',
                serviceType:
                    status == 'NEEDS_CHANGES' ? 'PHOTOGRAPHY' : 'CATERING',
                eventServices: const ['CATERING'],
                status: status,
              ),
            ]));
        await tester.pumpAndSettle();

        expect(find.text('Test Caterer'), findsOneWidget);
        final actions = status == 'VERIFIED' ? findsOneWidget : findsNothing;
        expect(find.text('Calendar'), actions);
        expect(find.text('Requests'), actions);
        expect(find.text('Manage'), actions);
        expect(find.byTooltip('More actions for Test Caterer'), actions);
        expect(
            find.text('Contact support'),
            status == 'REJECTED' || status == 'NEEDS_CHANGES'
                ? findsOneWidget
                : findsNothing);
      });
    }

    testWidgets('error → shows the "Couldn\'t load" empty state',
        (tester) async {
      await tester.pumpWidget(
          _host(() => Future<List<Business>>.error(StateError('boom'))));
      await tester.pump(); // loading
      await tester.pump(); // provider resolves → error branch
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(GxEmptyState), findsOneWidget);
      expect(find.text('Couldn’t load your businesses'), findsOneWidget);
    });

    testWidgets('no owner listings waits for operator access before routing',
        (tester) async {
      final access = Completer<List<Map<String, dynamic>>>();
      await tester
          .pumpWidget(_host(() async => [], access: () => access.future));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(ListBusinessTypeScreen), findsNothing);

      access.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('Couldn’t load operator access'), findsOneWidget);
      expect(find.byType(ListBusinessTypeScreen), findsNothing);
    });
  });
}
