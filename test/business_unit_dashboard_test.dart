// Gixbee 2026 — composed-screen widget test (Pass 121).
//
// Continues the ProviderScope-override pattern established by
// `notifications_screen_test.dart` (Pass 117) and extended through
// MyBookings / WorkerList / MessagesList (Passes 118–120): drive a real
// screen purely through its public, overridable provider — no mock package
// (none is installed and none may be added), no Dio, no network.
//
// `BusinessUnitDashboard` (My Businesses, the accentBlue business hub reached
// from Profile) is driven entirely by the public `myBusinessesProvider`
// (a `FutureProvider.autoDispose<List<Business>>`, declared at the top of
// `business_unit_dashboard.dart`), which we replace with a plain
// `ProviderScope` override to exercise every async branch:
//   loading → GxSkeletons, data → per-business bento cards,
//   empty → GxEmptyState 'No businesses yet',
//   error → GxEmptyState "Couldn't load your businesses".
//
// The data-branch card (`_BusinessCard`) renders purely from the `Business`
// model — its `ref` is only used inside onTap callbacks (calendar / operators
// sheets), never on build — so no secondary provider override is needed and no
// network fires during layout. `_BizAction` / `_StatusChip` are plain
// StatelessWidgets.
//
// NOTE ON PUMPING: while the provider is loading, the screen shows
// `GxSkeleton`s, which drive a `..repeat()` controller and therefore never
// settle. `pumpAndSettle` would time out on the loading frame, so this suite
// pumps explicit, bounded frames instead — never `pumpAndSettle`.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/widgets/gx_empty.dart';
import 'package:gixbee/shared/widgets/gx_skeleton.dart';

/// Hosts the screen under a `ProviderScope` whose `myBusinessesProvider` is
/// replaced by [create]. A plain dark [ThemeData] is used (not `GixbeeTheme`)
/// so `Theme.of(context)` resolves without pulling in google_fonts' runtime
/// font fetch.
Widget _host(FutureOr<List<Business>> Function() create) => ProviderScope(
      overrides: [
        myBusinessesProvider.overrideWith((ref) => create()),
        hasUnreadNotificationsProvider.overrideWith((ref) async => false),
      ],
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: const BusinessUnitDashboard(),
      ),
    );

/// A minimal [Business] shaped like the backend `/businesses/mine` payload the
/// screen reads. Only `id`/`name`/`type`/`ownerId`/`status` are required;
/// `type == 'HIRING'` drives the "Hiring Unit" label + Post Job / Candidates
/// actions, anything else → "Service Unit" + Calendar / Operators.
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
            _biz('bz_0002', 'Grand Banquet Hall', 'RENTAL', 'PENDING'),
          ]));
      await tester.pump(); // loading
      await tester.pump(); // provider resolves → data branch
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Sharma Plumbing'), findsOneWidget);
      expect(find.text('Grand Banquet Hall'), findsOneWidget);
      // Type-specific sub-labels.
      expect(find.text('For Hire'), findsOneWidget);
      expect(find.text('Rental Business'), findsOneWidget);
      expect(find.text('Hire Employee'), findsOneWidget);
      expect(find.text('Hire Employee Status'), findsOneWidget);
      expect(find.text('Operators'), findsOneWidget);
      expect(find.text('Items'), findsOneWidget);
      expect(find.text('Requests'), findsOneWidget);
      expect(find.text('Manage'), findsOneWidget);
      // No empty state when there is data.
      expect(find.byType(GxEmptyState), findsNothing);
    });

    testWidgets('verified agency business retains its record without hiring actions',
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
    });

    testWidgets('empty list → shows the "No businesses yet" empty state',
        (tester) async {
      await tester.pumpWidget(_host(() async => <Business>[]));
      await tester.pump(); // loading
      await tester.pump(); // data branch (empty)
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(GxEmptyState), findsOneWidget);
      expect(find.text('No businesses yet'), findsOneWidget);
      // No business cards should be present.
      expect(find.text('Sharma Plumbing'), findsNothing);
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

    testWidgets('empty list → single add CTA (no duplicate FAB)',
        (tester) async {
      await tester.pumpWidget(_host(() async => <Business>[]));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('List My Business'), findsOneWidget);
      expect(find.text('Add Business'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
    });
  });
}
