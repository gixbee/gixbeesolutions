import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/activity/activity_navigation.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/hall_owner/hall_booking_settings_screen.dart';
import 'package:gixbee/features/hall_owner/hall_business_home_screen.dart';
import 'package:gixbee/features/hall_owner/hall_calendar_screen.dart';
import 'package:gixbee/features/hall_owner/hall_enquiries_inbox_screen.dart';
import 'package:gixbee/features/hall_owner/hall_entry.dart';
import 'package:gixbee/features/hall_owner/hall_manage_screen.dart';
import 'package:gixbee/features/hall_owner/hall_operators_screen.dart';
import 'package:gixbee/features/hall_owner/hall_package_wizard_screen.dart';
import 'package:gixbee/features/hall_owner/hall_photos_screen.dart';
import 'package:gixbee/features/hall_owner/hall_setup_screen.dart';
import 'package:gixbee/features/hall_owner/hall_venue_settings_screen.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import '../../service_subscription_fixture.dart';

const _reason = 'Correct the venue name to match your registration.';
const _pending = 'Business Verification Pending';
const _actions = ['Manage', 'Calendar', 'Requests'];

Map<String, dynamic> _listing(String status, {bool mixed = false}) => {
      'id': 'venue',
      'name': 'Town Hall',
      'ownerId': 'owner',
      'type': 'SERVICE',
      'serviceType': mixed ? 'PHOTOGRAPHY' : 'HALL',
      if (mixed) 'eventServices': ['PHOTOGRAPHY', 'HALL'],
      'address': 'Kollam, Kerala',
      'phone': '9876543210',
      'locationId': 'town',
      'pinLat': 8.9,
      'pinLng': 76.6,
      'documentUrl': '/documents/registration',
      'status': status,
      if (status == 'REJECTED' || status == 'NEEDS_CHANGES')
        'hiringProfile': {'reviewNote': _reason},
    };

/// Keep the owner's current listings separate from stale navigation arguments.
class _Api {
  _Api(this.business);

  Map<String, dynamic>? business;
  final requests = <RequestOptions>[];

  Future<ProviderContainer> open(WidgetTester tester,
      {Widget home = const BusinessUnitDashboard()}) async {
    await tester.binding.setSurfaceSize(const Size(390, 920));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      if (request.path == '/businesses/my' && request.method == 'GET') {
        return handler.resolve(Response(requestOptions: request, data: [
          if (business != null) business,
        ]));
      }
      if (request.path == '/businesses/my-operator-access' &&
          request.method == 'GET') {
        return handler.resolve(Response(requestOptions: request, data: []));
      }
      requests.add(request);
      if (request.path == '/businesses/venue' && request.method == 'PATCH') {
        business = _listing('PENDING')..['name'] = request.data['name'];
        return handler
            .resolve(Response(requestOptions: request, data: business));
      }
      if (request.method == 'GET') {
        final data = switch (request.path) {
          '/businesses/venue/service-subscription' =>
            servicePlanFixture('STARTER'),
          '/businesses/venue/venue' => {'hallSetupComplete': false},
          '/businesses/venue/halls' => [
              {'id': 'hall', 'name': 'Main hall', 'packageSaved': true}
            ],
          '/businesses/venue/halls/hall/calendar' => {
              'blocks': [],
              'reservations': []
            },
          '/businesses/venue/hall-enquiries' => [],
          '/businesses/venue/offline-bookings' => [],
          _ => null,
        };
        if (data != null) {
          return handler.resolve(Response(requestOptions: request, data: data));
        }
      }
      handler.reject(DioException(requestOptions: request));
    }));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        dioProvider.overrideWithValue(dio),
        currentUserProvider.overrideWith((ref) async => null),
        hasUnreadNotificationsProvider.overrideWith((ref) async => false),
      ],
      child: MaterialApp(home: home),
    ));
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)),
        listen: false);
  }
}

void _expectLocked() {
  for (final action in _actions) {
    expect(find.text(action), findsNothing);
  }
  expect(find.byTooltip('More actions for Town Hall'), findsNothing);
}

void main() {
  testWidgets('approval enables all three actions and revocation closes setup',
      (tester) async {
    final api = _Api(_listing('PENDING'));
    final container = await api.open(tester);
    expect(find.text(_pending), findsOneWidget);
    expect(
        find.textContaining('Manage, Calendar and Requests'), findsOneWidget);
    _expectLocked();
    expect(api.requests, isEmpty);

    api.business = _listing('VERIFIED');
    container.invalidate(myBusinessesProvider);
    await tester.pumpAndSettle();
    for (final action in _actions) {
      expect(find.text(action).hitTestable(), findsOneWidget);
    }
    await tester.tap(find.text('Manage'));
    await tester.pumpAndSettle();
    expect(find.text('Number of halls'), findsOneWidget);
    expect(api.requests.single.path, '/businesses/venue/venue');

    api.business = _listing('PENDING');
    container.invalidate(myBusinessesProvider);
    await tester.pumpAndSettle();
    expect(find.text('Number of halls'), findsNothing);
    expect(find.text(_pending), findsOneWidget);
  });

  testWidgets(
      'pending secondary hall cannot be opened through the overflow menu',
      (tester) async {
    final api = _Api(_listing('PENDING', mixed: true));
    await api.open(tester);
    expect(find.text(_pending), findsOneWidget);
    _expectLocked();
    expect(api.requests, isEmpty);
  });

  testWidgets(
      'a verified Starter owner can access the hall calendar and enquiries',
      (tester) async {
    final api = _Api(_listing('VERIFIED'));
    await api.open(tester);
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Booking settings'), findsOneWidget);
    expect(api.requests.map((r) => r.path),
        contains('/businesses/venue/halls/hall/calendar'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Requests'));
    await tester.pumpAndSettle();
    expect(find.text('All bookings'), findsOneWidget);
    expect(
        api.requests.map((r) => r.path),
        containsAll([
          '/businesses/venue/hall-enquiries',
          '/businesses/venue/offline-bookings',
        ]));
  });

  for (final status in ['REJECTED', 'NEEDS_CHANGES']) {
    testWidgets('$status shows the reason and resubmits registration only',
        (tester) async {
      final api = _Api(_listing(status));
      await api.open(tester);
      _expectLocked();
      expect(
          find.text(status == 'REJECTED'
              ? 'Business Verification Rejected'
              : 'Business Verification Needs Changes'),
          findsOneWidget);
      expect(find.text(_reason), findsOneWidget);
      await tester.tap(find.text('Update & Resubmit'));
      await tester.pumpAndSettle();
      expect(find.text(_reason), findsOneWidget);
      expect(find.text('Town Hall'), findsOneWidget);
      expect(find.text('Kollam, Kerala'), findsOneWidget);
      expect(find.text('9876543210'), findsOneWidget);
      await tester.enterText(
          find.byType(TextField).first, 'Town Convention Hall');
      await tester.tap(find.text('Resubmit verification'));
      await tester.pumpAndSettle();
      final patch = api.requests.single;
      expect(patch.method, 'PATCH');
      expect(patch.path, '/businesses/venue');
      expect(patch.data, containsPair('resubmitVerification', true));
      expect(patch.data, containsPair('name', 'Town Convention Hall'));
      for (final key in [
        'status',
        'ownerId',
        'serviceType',
        'eventServices',
        'documentUrl',
        'cityId',
        'locationId',
        'pinLat',
        'pinLng'
      ]) {
        expect(patch.data, isNot(contains(key)));
      }
      expect(find.text('Town Convention Hall'), findsOneWidget);
      expect(find.text(_pending), findsOneWidget);
      _expectLocked();
    });
  }

  for (final status in ['PENDING', 'REJECTED']) {
    testWidgets('a saved quote checks $status before loading the plan',
        (tester) async {
      final api = _Api(_listing(status));
      await api.open(tester,
          home: Scaffold(
            body: Consumer(
                builder: (context, ref, _) => TextButton(
                      onPressed: () => openActivityDetail(context, ref, {
                        'detail': {
                          'kind': 'event_quote',
                          'id': 'quote',
                          'extra': {'planId': 'plan', 'businessId': 'venue'},
                        },
                      }),
                      child: const Text('Saved quote'),
                    )),
          ));
      await tester.tap(find.text('Saved quote'));
      await tester.pumpAndSettle();
      expect(
          find.text(status == 'REJECTED'
              ? 'Business Verification Rejected'
              : _pending),
          findsOneWidget);
      expect(api.requests, isEmpty);
    });
  }

  final stale = Business.fromJson(_listing('VERIFIED'));
  for (final screen in [
    HallEntry(business: stale),
    HallSetupScreen(business: stale),
    HallBusinessHomeScreen(business: stale),
    HallManageScreen(business: stale, hallId: 'hall'),
    HallCalendarScreen(business: stale, hallId: 'hall'),
    HallEnquiriesInboxScreen(business: stale),
    HallBookingSettingsScreen(business: stale, hallId: 'hall'),
    HallOperatorsScreen(business: stale, hallId: 'hall'),
    HallPackageWizardScreen(business: stale, hallId: 'hall'),
    HallPhotosScreen(business: stale, hallId: 'hall'),
    HallVenueSettingsScreen(business: stale),
  ]) {
    testWidgets('${screen.runtimeType} checks approval before using hall APIs',
        (tester) async {
      final api = _Api(_listing('PENDING'));
      await api.open(tester, home: screen);
      expect(find.text(_pending), findsOneWidget);
      expect(api.requests, isEmpty);
    });
  }

  for (final entry in [
    null,
    _listing('VERIFIED')..['id'] = 'other',
    _listing('VERIFIED')..['serviceType'] = 'PHOTOGRAPHY',
  ]) {
    testWidgets(
        'setup denied for owner listing ${entry?['id']} / ${entry?['serviceType']}',
        (tester) async {
      final api = _Api(entry);
      await api.open(tester, home: HallSetupScreen(business: stale));
      expect(find.text('Hall access unavailable'), findsOneWidget);
      expect(find.text('Number of halls'), findsNothing);
      expect(find.text('Update & Resubmit'), findsNothing);
      expect(api.requests, isEmpty);
    });
  }
}
