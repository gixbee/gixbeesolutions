import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/hall_owner/hall_enquiries_inbox_screen.dart';
import 'package:gixbee/features/hall_owner/hall_entry.dart';
import 'package:gixbee/features/hall_owner/hall_package_wizard_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import '../../service_subscription_fixture.dart';

final _business = Business(
    id: 'venue',
    name: 'Town Hall',
    type: 'SERVICE',
    serviceType: 'HALL',
    ownerId: 'owner',
    status: 'VERIFIED');
typedef _Data = Map<String, dynamic>;

_Data _hall(String id, String name, {bool saved = true}) => {
      'id': id,
      'name': name,
      'spaceType': 'indoor',
      'businessId': _business.id,
      'packageSaved': saved,
      'listingActive': true,
      'useHallName': true,
      if (saved) ...{
        'packageRevisionId': 'revision-$id',
        'package': {
          'events': ['wedding'],
          'facilities': ['Stage'],
          'capacity': {'seat': 450, 'dine': 200, 'rooms': 2},
          'slotOffers': [
            {
              'id': 'morning',
              'label': 'Morning',
              'enabled': true,
              'hallFrom': '09:00',
              'hallTo': '14:00',
              'offerAc': false,
              'offerNoAc': true,
              'priceNoAc': 50000
            },
          ],
        },
      },
    };

class _Server {
  _Server(this.halls, {bool ready = true})
      : venue = {
          'hallSetupComplete': ready,
          'plannedHallCount': halls.isEmpty ? 1 : halls.length,
          'timezone': 'Asia/Kolkata',
          'commonParking': {'car': 40, 'bike': 120},
        };
  final List<_Data> halls;
  final _Data venue;
  final writes = <RequestOptions>[];
  final requests = <_Data>[];
  final manual = <_Data>[];

  Object respond(RequestOptions request) {
    final path = request.path.replaceFirst('/businesses/venue/', '');
    if (request.method == 'GET') {
      return switch (path) {
        'venue' => venue,
        'halls' => halls,
        'hall-enquiries' => requests,
        'offline-bookings' => manual,
        'hall-activity' => [],
        'service-subscription' => servicePlanFixture('STARTER',
            usedPackages: halls
                .where((h) =>
                    h['packageSaved'] == true && h['listingActive'] == true)
                .length),
        _ when path.startsWith('halls/') =>
          halls.singleWhere((h) => path == 'halls/${h['id']}'),
        _ => fail('Unexpected GET ${request.path}'),
      };
    }
    writes.add(request);
    final data = Map<String, dynamic>.from(request.data as Map);
    if (request.method == 'PATCH' && path == 'venue') {
      return venue..addAll(data);
    }
    if (request.method == 'POST' && path == 'halls') {
      final created = _hall('new', data['name'] as String, saved: false)
        ..addAll(data);
      halls.add(created);
      return created;
    }
    if (request.method == 'PATCH' && path.startsWith('halls/')) {
      return halls.singleWhere((h) => path == 'halls/${h['id']}')..addAll(data);
    }
    fail('Unexpected ${request.method} ${request.path}');
  }

  Future<void> open(WidgetTester t, {Size size = const Size(420, 1060)}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      handler
          .resolve(Response(requestOptions: request, data: respond(request)));
    }));
    await t.pumpWidget(ProviderScope(overrides: [
      dioProvider.overrideWithValue(dio),
      myBusinessesProvider.overrideWith((_) async => [_business]),
    ], child: MaterialApp(home: HallEntry(business: _business))));
    await t.pumpAndSettle();
  }
}

Future<void> _reveal(WidgetTester t, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await t.scrollUntilVisible(finder, 220,
        scrollable: find.byType(Scrollable).first);
  }
  if (finder.hitTestable().evaluate().isEmpty) {
    await t.ensureVisible(finder);
    await t.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester t, Finder finder) async {
  await _reveal(t, finder);
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<void> _press(WidgetTester t, String text) =>
    _tap(t, find.text(text).first);

Future<void> _enter(WidgetTester t, String label, String value) async {
  final field = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label);
  await _reveal(t, field);
  await t.enterText(field, value);
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
      'dashboard links to the next booking by ID, including offline bookings',
      (t) async {
    final api = _Server([_hall('a', 'Auditorium'), _hall('b', 'Garden')]);
    final tomorrow = DateTime.now().toUtc().add(const Duration(days: 1));
    api.requests.addAll([
      {
        'id': 'pending',
        'status': 'PENDING',
        'requestedHallId': 'a',
        'startTime': tomorrow.toIso8601String()
      },
      {
        'id': 'later',
        'status': 'CUSTOMER_ACCEPTED',
        'assignedHallId': 'a',
        'startTime': tomorrow.add(const Duration(days: 1)).toIso8601String()
      },
    ]);
    api.manual.add({
      'id': 'next',
      'hallId': 'b',
      'hallName': 'Garden',
      'event': 'Reception',
      'status': 'CONFIRMED',
      'startTime': tomorrow.toIso8601String(),
      'endTime': tomorrow.add(const Duration(hours: 2)).toIso8601String(),
    });
    await api.open(t, size: const Size(320, 720));
    expect(find.text('Review'), findsOneWidget);
    await _press(t, 'Reception · Garden');
    final inbox = t.widget<HallEnquiriesInboxScreen>(
        find.byType(HallEnquiriesInboxScreen));
    expect(inbox.focusId, 'next');
    expect(find.text('Reception'), findsOneWidget);
    expect(t.takeException(), isNull);
    expect(api.writes, isEmpty);
  });

  testWidgets('editing shared parking leaves other venue settings unchanged',
      (t) async {
    final api = _Server([_hall('a', 'Hall A'), _hall('b', 'Hall B')]);
    await api.open(t);
    await _press(t, 'Business settings');
    await _press(t, 'Venue activity history');
    expect(find.text('No activity yet'), findsOneWidget);
    await _press(t, 'Shared parking');
    await _enter(t, 'Number of halls', '1');
    await _press(t, 'Save changes');
    expect(api.writes, isEmpty);
    await _enter(t, 'Number of halls', '2');
    await _enter(t, 'Car parking', '84');
    await _press(t, 'Save changes');
    expect(api.writes.single.data, {
      'plannedHallCount': 2,
      'commonParking': {'car': 84, 'bike': 120}
    });
    await t.pageBack();
    await t.pumpAndSettle();
    await _reveal(t, find.text('84 cars'));
    expect(find.text('84 cars'), findsOneWidget);
  });

  testWidgets('venue setup validates hall count and parking before saving',
      (t) async {
    final api = _Server([], ready: false);
    await api.open(t, size: const Size(320, 720));
    expect(find.text('Hall setup'), findsOneWidget);
    for (final invalid in ['0', '21']) {
      await _enter(t, 'Number of halls', invalid);
      await _press(t, 'Continue');
      expect(find.text('Save venue'), findsNothing);
    }
    await _enter(t, 'Number of halls', '2');
    await _press(t, 'Continue');
    await _enter(t, 'Car parking', '10001');
    await _press(t, 'Save venue');
    expect(api.writes, isEmpty);
    await _enter(t, 'Car parking', '75');
    await _enter(t, 'Bike parking', '100');
    await _press(t, 'Save venue');
    expect(api.writes.single.path, '/businesses/venue/venue');
    expect(api.venue['plannedHallCount'], 2);
    expect(api.venue['commonParking'], {'car': 75, 'bike': 100});
    expect(api.venue['hallSetupComplete'], true);
    expect(find.text('Hall dashboard'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('creating an outdoor hall enters its package wizard exactly once',
      (t) async {
    final api = _Server([_hall('a', 'Main Hall')]);
    await api.open(t);
    await _press(t, 'Add hall');
    expect(find.text('Add a hall'), findsOneWidget);
    await _enter(t, 'Hall name', 'Garden');
    await _press(t, 'Outdoor');
    await _press(t, 'Continue to setup');
    expect(api.writes.single.path, '/businesses/venue/halls');
    expect(api.writes.single.data, {
      'name': 'Garden',
      'spaceType': 'outdoor',
      'useHallName': true,
      'expandVenue': true
    });
    final wizard =
        t.widget<HallPackageWizardScreen>(find.byType(HallPackageWizardScreen));
    expect(wizard.hallId, 'new');
    expect(wizard.section, isNull);
    expect(find.text('Step 1 of 5'), findsOneWidget);
    await _press(t, 'Continue');
    expect(find.text('AC'), findsNothing);
  });

  testWidgets('multiple halls share one booking queue and parking settings',
      (t) async {
    final api = _Server([_hall('a', 'Main Hall'), _hall('b', 'Studio')]);
    await api.open(t, size: const Size(430, 1800));
    for (final title in [
      'Hall dashboard',
      'Bookings',
      'Your halls',
      'Main Hall',
      'Studio',
      'All halls calendar',
      'Shared parking',
      'Business settings'
    ]) {
      expect(find.text(title), findsWidgets, reason: title);
    }
    await _press(t, 'View bookings');
    final inbox = t.widget<HallEnquiriesInboxScreen>(
        find.byType(HallEnquiriesInboxScreen));
    expect(inbox.hallId, isNull);
    expect(inbox.business.id, 'venue');
    expect(api.writes, isEmpty);
  });

  testWidgets('draft management resumes setup without creating another hall',
      (t) async {
    final api = _Server([_hall('draft', 'Garden', saved: false)]);
    await api.open(t);
    await _press(t, 'Manage');
    await _press(t, 'Complete hall setup');
    expect(
        t
            .widget<HallPackageWizardScreen>(
                find.byType(HallPackageWizardScreen))
            .hallId,
        'draft');
    expect(find.text('Step 1 of 5'), findsOneWidget);
    expect(api.writes, isEmpty);
  });

  testWidgets('pausing a saved hall preserves quick management and its prices',
      (t) async {
    final api = _Server([_hall('a', 'Main Hall')]);
    await api.open(t);
    await _tap(t, find.byType(Switch).first);
    expect(api.writes.single.path, '/businesses/venue/halls/a');
    expect(api.writes.single.data, {'listingActive': false});
    await _press(t, 'Manage');
    expect(find.text('View customer listing'), findsWidgets);
    expect(find.text('Business settings'), findsWidgets);
    await _press(t, 'Pricing & packages');
    final wizard =
        t.widget<HallPackageWizardScreen>(find.byType(HallPackageWizardScreen));
    expect(wizard.section, HallPackageSection.pricing);
    expect(find.text('₹50,000'), findsOneWidget);
    expect(find.text('Save changes'), findsOneWidget);
    expect(api.writes, hasLength(1));
  });
}
