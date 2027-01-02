import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/booking/location_pin_screen.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/business/business_registration_tracking.dart';
import 'package:gixbee/features/business/hiring_business_details_screen.dart';
import 'package:gixbee/features/business/hiring_business_verification_screen.dart';
import 'package:gixbee/features/business/list_business_details_screen.dart';
import 'package:gixbee/features/business/list_business_type_screen.dart';
import 'package:gixbee/features/business/shop_category_icon.dart';
import 'package:gixbee/features/jobs/hiring_master_picker.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/features/profile/addresses/address_place_picker.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/models/user.dart';

import 'recording_journey_tracker.dart';

class _PinLookups extends CitiesRepository {
  _PinLookups() : super(Dio());

  final pending = <String, Completer<Map<String, dynamic>?>>{};
  @override
  Future<Map<String, dynamic>?> resolvePlace({
    required String locality,
    required String state,
    required double lat,
    required double lng,
  }) =>
      (pending[locality] = Completer<Map<String, dynamic>?>()).future;
}

class _RegistrationRepository extends BusinessRepository {
  _RegistrationRepository() : super(Dio());

  final submissions = <Business>[];
  final updates = <Map<String, dynamic>>[];
  late Map<String, dynamic> request;

  @override
  Future<Business> updateBusiness(String id, Map<String, dynamic> data) async {
    updates.add(data);
    return Business.fromJson({...data, 'id': id, 'type': 'SERVICE'});
  }

  @override
  Future<List<Business>> getBusinessDashboard() async => [...submissions];

  @override
  Future<Business> registerBusiness(Business business) async {
    request = business.toJson();
    final saved = Business.fromJson({
      ...request,
      'id': 'first-business',
      'ownerId': 'owner',
      'status': 'PENDING',
    });
    submissions.add(saved);
    return saved;
  }
}

Future<RecordingJourneyTracker> _open(WidgetTester tester, Widget screen,
    {Business? business,
    BusinessRepository? repository,
    CitiesRepository? cities,
    User? user,
    double scale = 2,
    double width = 320,
    Brightness brightness = Brightness.light}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 680);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final journey = RecordingJourneyTracker();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      journeyTrackerProvider.overrideWithValue(journey),
      currentUserProvider.overrideWith((ref) => user),
      hasUnreadNotificationsProvider.overrideWith((ref) async => false),
      myOperatorAccessProvider.overrideWith((ref) async => []),
      if (cities != null) citiesRepositoryProvider.overrideWithValue(cities),
      if (repository != null)
        businessRepositoryProvider.overrideWithValue(repository),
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
  return journey;
}

Future<void> _tap(WidgetTester tester, String label) async {
  final text = find.text(label);
  await tester.ensureVisible(text);
  await tester.pumpAndSettle();
  await tester.tap(text);
  await tester.pumpAndSettle();
}

Future<RecordingJourneyTracker> _openShopCategories(WidgetTester tester,
    {Brightness brightness = Brightness.light, double scale = 2}) async {
  final journey = await _open(tester, const ListBusinessTypeScreen(),
      brightness: brightness, scale: scale);
  final proceed = find.widgetWithText(FilledButton, 'Continue');
  expect(tester.widget<FilledButton>(proceed).onPressed, isNull);
  await _tap(tester, 'Shop');
  await _tap(tester, 'Continue');
  expect(find.text('Shop Category'), findsOneWidget);
  expect(find.text('Step 2 of 3'), findsOneWidget);
  return journey;
}

// Step 2 has its own display order. Keys are the IDs passed to registration.
const _shopChoices = {
  'Hospitals': 'Hospitals',
  'Dental': 'Dental Clinics',
  'Fitness': 'Fitness & Gym',
  'Labs': 'Diagnostic Clinics',
  'Opticals': 'Opticals',
  'Jewellery': 'Jewellery',
  'Textiles': 'Textiles & Boutiques',
  'Study Abroad': 'Study Abroad',
  'Tailoring': 'Tailoring',
  'Medical': 'Medical & Surgical',
  'Hardware': 'Hardware & Sanitary',
  'Furniture': 'Furniture',
  'Paint': 'Paint Shops',
  'Auto': 'Car & Bike Accessories',
};

Iterable<String> _shopRowIds(WidgetTester tester) => tester
    .widgetList<ShopCategoryIcon>(find.byType(ShopCategoryIcon))
    .map((icon) => icon.category);

Future<void> _tapShopRow(WidgetTester tester, String id,
    {required bool leading}) async {
  final row = tester.getRect(find.widgetWithText(InkWell, _shopChoices[id]!));
  // Both edges must be tappable, including the space outside the label.
  final edge = leading ? row.centerLeft : row.centerRight;
  await tester.tapAt(edge.translate(leading ? 8 : -8, 0));
  await tester.pumpAndSettle();
  final details = tester.widget<ListBusinessDetailsScreen>(
      find.byType(ListBusinessDetailsScreen));
  expect(details.type, BusinessType.shop);
  expect(details.shopCategory, id);
}

void main() {
  for (final track in RentalTrack.values) {
    testWidgets('rental ${track.name} registration accepts matching proof only',
        (tester) async {
      await _open(tester, const ListBusinessTypeScreen(), scale: 1);
      await _tap(tester, 'Rental Business');
      await _tap(tester, 'Continue');
      expect(find.text('Choose rental track'), findsOneWidget);
      await _tap(tester, track.label);
      await _tap(tester, 'Continue');
      expect(find.text('Brief Description *'), findsOneWidget);
      expect(find.text('Documents (optional)'), findsNothing);
      for (final option in RentalTrack.values) {
        for (final proof in option.documents) {
          expect(find.text(proof),
              option == track ? findsOneWidget : findsNothing);
        }
      }
      await _tap(tester, track.documents.last);
      expect(
          tester
              .widget<ChoiceChip>(
                  find.widgetWithText(ChoiceChip, track.documents.last))
              .selected,
          isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  const alamcode = PinnedLocation(
    lat: 8.77,
    lng: 76.82,
    address: 'PRCF+MMF, Pallimukku, Alamcode, Kerala, 695102',
    locality: 'Alamcode',
    region: 'Keralam',
  );
  const oldPin = PinnedLocation(
    lat: 9.59,
    lng: 76.52,
    address: 'Kottayam, Kerala',
    locality: 'Kottayam',
    region: 'Kerala',
  );
  AddressPlacePicker picker(WidgetTester tester) =>
      tester.widget<AddressPlacePicker>(find.byType(AddressPlacePicker));

  testWidgets(
      'headquarters replaces a manual town and ignores late pin results',
      (tester) async {
    final repo = _RegistrationRepository();
    final cities = _PinLookups();
    await _open(
      tester,
      const ListBusinessDetailsScreen(
          type: BusinessType.service, serviceCategory: ServiceCategory.hall),
      scale: 1,
      repository: repo,
      cities: cities,
    );
    await tester.enterText(find.byType(TextField).first, 'Town Hall');
    await tester.enterText(
        find.byWidgetPredicate(
            (w) => w is TextField && w.keyboardType == TextInputType.phone),
        '9876543210');
    final search =
        tester.widget<HiringLocationSearch>(find.byType(HiringLocationSearch));
    search.onPick(const HiringLocationPick(
      id: 'manual',
      name: 'Kottayam',
      districtName: 'Pathanamthitta',
      stateName: 'Kerala',
      needsConfirmation: false,
    ));
    await tester.pump();
    expect(find.text('Kottayam, Pathanamthitta, Kerala'), findsOneWidget);
    picker(tester).onPin!(oldPin);
    await tester.pump();
    picker(tester).onPin!(alamcode);
    await tester.pump();
    expect(find.byType(HiringLocationSearch), findsNothing);
    expect(find.textContaining('Kottayam'), findsNothing);
    expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, alamcode.address))
            .readOnly,
        isTrue);
    await tester.tap(find.text('Submit Application'));
    await tester.pump();
    expect(repo.submissions, isEmpty);
    cities.pending['Alamcode']!.complete({
      'id': 'alamcode',
      'name': 'Alamcode',
      'districtName': 'Thiruvananthapuram',
      'stateName': 'Kerala',
    });
    await tester.pump();
    cities.pending['Kottayam']!.complete({'id': 'old', 'name': 'Kottayam'});
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Alamcode, Thiruvananthapuram, Kerala'), findsOneWidget);
    expect(find.textContaining('Kottayam'), findsNothing);
    await tester.tap(find.text('Submit Application'));
    await tester.pump();
    final saved = repo.request;
    expect(saved['locationId'], 'alamcode');
    expect(saved['pinLocality'], 'Alamcode');
    expect(saved['pinState'], 'Keralam');
    expect(saved['address'], alamcode.address);
    expect(saved['pinLat'], alamcode.lat);
    expect(saved['pinLng'], alamcode.lng);
  });

  testWidgets(
      'resubmission retries a failed pin and clears the old town ID for an unlisted locality',
      (tester) async {
    final repo = _RegistrationRepository();
    final cities = _PinLookups();
    final business = Business(
      id: 'hall',
      name: 'Town Hall',
      type: 'SERVICE',
      ownerId: 'owner',
      status: 'NEEDS_CHANGES',
      phone: '9876543210',
      locationId: 'old',
      address: oldPin.address,
      pinLat: oldPin.lat,
      pinLng: oldPin.lng,
    );
    await _open(
        tester,
        ListBusinessDetailsScreen(
            type: BusinessType.service, existing: business),
        scale: 1,
        repository: repo,
        cities: cities);
    await _tap(tester, 'Change town or map pin');
    picker(tester).onPin!(alamcode);
    await tester.pump();
    cities.pending['Alamcode']!.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Kottayam'), findsNothing);
    await _tap(tester, 'Resubmit verification');
    expect(repo.updates, isEmpty);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    final retry = find.text('Could not verify this town. Retry');
    await tester.ensureVisible(retry);
    await tester.pumpAndSettle();
    await tester.tap(retry);
    await tester.pump();
    cities.pending['Alamcode']!.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('Alamcode, Kerala'), findsOneWidget);
    await tester.tap(find.text('Resubmit verification'));
    await tester.pump();
    final patch = repo.updates.single;
    expect(patch, containsPair('locationId', null));
    expect(patch['address'], alamcode.address);
    expect(patch['pinLat'], alamcode.lat);
    expect(patch['pinLng'], alamcode.lng);
  });

  testWidgets('hiring sends only the current pinned town to verification',
      (tester) async {
    final cities = _PinLookups();
    await _open(
      tester,
      const HiringBusinessDetailsScreen(
          employerKind: HiringEmployerKind.direct),
      scale: 1,
      user: User(id: 'owner', phone: '9876543210'),
      cities: cities,
    );
    await tester.enterText(find.byType(TextField).first, 'Hiring Company');
    await _tap(tester, 'Healthcare');
    picker(tester).onChanged((id: 'old', label: 'Kottayam'));
    picker(tester).onPin!(
        const PinnedLocation(lat: 8.77, lng: 76.82, address: 'PRCF+MMF'));
    await tester.pumpAndSettle();
    expect(
        find.text('Adjust the map pin to identify the town.'), findsOneWidget);
    expect(find.byType(HiringLocationSearch), findsNothing);
    await _tap(tester, 'Continue to Verification');
    expect(find.byType(HiringBusinessVerificationScreen), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    picker(tester).onPin!(alamcode);
    await tester.pump();
    cities.pending['Alamcode']!.complete({
      'id': 'alamcode',
      'name': 'Alamcode',
      'districtName': 'Thiruvananthapuram',
      'stateName': 'Kerala',
    });
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue to Verification');
    final draft = tester
        .widget<HiringBusinessVerificationScreen>(
            find.byType(HiringBusinessVerificationScreen))
        .draft;
    expect(draft.address, alamcode.address);
    expect(draft.city, 'Alamcode, Thiruvananthapuram, Kerala');
    expect(draft.locationId, 'alamcode');
    expect((draft.lat, draft.lng), (alamcode.lat, alamcode.lng));
    expect(
        (draft.pinLabel, draft.pinState), (alamcode.locality, alamcode.region));
  });

  testWidgets('first registration tracks validation and returns to the list',
      (tester) async {
    final repository = _RegistrationRepository();
    final journey = await _open(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                    builder: (_) => const BusinessUnitDashboard())),
            child: const Text('Gixbee for Business'),
          ),
        ),
      ),
      scale: 1,
      repository: repository,
    );
    await _tap(tester, 'Gixbee for Business');
    expect(find.byType(ListBusinessTypeScreen), findsOneWidget);
    await _tap(tester, 'Service Business');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Photography');
    await _tap(tester, 'Continue');
    expect(journey.calls.map((e) => e.event), [
      'entered',
      'category_selected',
      'category_selected',
      'details_viewed',
    ]);
    await tester.enterText(find.byType(TextField).first, 'Private');
    await tester.enterText(find.byType(TextField).first, 'Private name');
    await _tap(tester, 'Submit Application');
    expect(repository.submissions, isEmpty);
    final warning = find.text('Choose a town or confirm the map locality');
    expect(warning, findsOneWidget);
    // The validation toast temporarily covers the bottom action.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(warning, findsNothing);
    expect(journey.calls.every((e) => e.module == 'business' && !e.failed),
        isTrue);
    expect(journey.calls.map((e) => e.event), [
      'entered',
      'category_selected',
      'category_selected',
      'details_viewed',
      'details_started',
    ]);
    expect(journey.calls.map((e) => e.selection).whereType<String>(),
        ['SERVICE', 'PHOTOGRAPHY']);

    Finder field(String label) => find.descendant(
          of: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.label == label),
          matching: find.byType(TextField),
        );
    await tester.enterText(field('Business Phone Number *'), '9876543210');
    await tester.enterText(field('Headquarters / Main Address *'), 'Main St');
    tester
        .widget<AddressPlacePicker>(find.byType(AddressPlacePicker))
        .onChanged((id: 'town', label: 'Kochi'));
    await tester.pumpAndSettle();
    // The submit spinner keeps animating underneath the confirmation sheet.
    await tester.tap(find.text('Submit Application'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final payload = repository.submissions.single.toJson();
    expect(payload['name'], 'Private name');
    expect(payload['address'], 'Main St, Kochi');
    expect(payload['locationId'], 'town');
    expect(payload['serviceType'], 'PHOTOGRAPHY');
    expect(payload['eventServices'], ['PHOTOGRAPHY']);
    expect(journey.calls.skip(5).map((e) => e.event),
        ['details_submitted', 'verification_submitted']);
    await tester.tap(find.text('View my businesses'));
    await tester.pumpAndSettle();
    expect(find.byType(BusinessUnitDashboard), findsOneWidget);
    expect(find.text('Private name'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Gixbee for Business'), findsOneWidget);
  });

  test('business upload and submission report errors without exposing content',
      () async {
    final log = RecordingJourneyTracker();
    final journey = BusinessRegistrationTracking(log);
    await expectLater(journey.upload(() async => throw StateError('private')),
        throwsStateError);
    expect(await journey.upload(() async => '/private-document'),
        '/private-document');
    await expectLater(journey.submit(() async => throw StateError('private')),
        throwsStateError);
    expect(await journey.submit(() async => 'private-id'), 'private-id');
    expect(log.calls.every((e) => e.selection == null), isTrue);
    expect(log.calls.map((e) => (e.event, e.failed)), [
      ('upload_started', false),
      ('documents_uploaded', true),
      ('upload_started', false),
      ('documents_uploaded', false),
      ('verification_submitted', true),
      ('verification_submitted', false),
    ]);
  });

  testWidgets(
      'large text keeps the review state and address readable on narrow phones',
      (tester) async {
    const address = 'A long street name in Pathanamthitta, Kerala';
    await _open(tester, const BusinessUnitDashboard(),
        business: Business(
          id: 'review',
          name: 'Acme',
          address: address,
          ownerId: 'owner',
          type: 'HIRING',
          hiringProfile: const {'employerKind': 'DIRECT'},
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
          name: 'Acme',
          ownerId: 'owner',
          type: 'HIRING',
          hiringProfile: const {'employerKind': 'DIRECT'},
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
    final journey =
        await _openShopCategories(tester, brightness: Brightness.dark);
    await tester.enterText(find.byType(TextField), 'jew');
    await tester.pumpAndSettle();
    await _tapShopRow(tester, 'Jewellery', leading: false);
    expect(journey.calls.map((e) => e.selection).whereType<String>(),
        ['SHOP', 'Jewellery']);
    expect(find.text('Shop · Jewellery'), findsOneWidget);
    expect(find.text('Step 3 of 3'), findsOneWidget);
    expect(find.text('Shop Category'), findsNothing);
    expect(find.text('Submit Application').hitTestable(), findsOneWidget);
    await tester.ensureVisible(find.text('Upload registration or tax ID'));
    await tester.pumpAndSettle();
    expect(find.text('Upload registration or tax ID').hitTestable(),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every shop row keeps its order and opens its own details',
      (tester) async {
    final journey = await _openShopCategories(tester, scale: 1);
    final ids = _shopChoices.keys;
    // Show the complete list so the order check includes off-screen rows.
    tester.view.physicalSize = Size(390, 230 + 80.0 * ids.length);
    await tester.pumpAndSettle();
    expect(_shopRowIds(tester), ids);
    for (final (index, id) in ids.indexed) {
      await _tapShopRow(tester, id, leading: index.isEven);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(journey.calls.map((e) => e.selection).whereType<String>(),
        ['SHOP', ...ids]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'shop search filters all display names and recovers from no matches',
      (tester) async {
    await _openShopCategories(tester, scale: 1);
    final search = find.byType(TextField);
    expect(find.text('Search categories'), findsOneWidget);
    Future<void> filter(String query, List<String> expected) async {
      await tester.enterText(search, query);
      await tester.pumpAndSettle();
      expect(_shopRowIds(tester), expected, reason: query);
    }

    for (final choice in _shopChoices.entries) {
      await filter(choice.value.toUpperCase(), [choice.key]);
    }
    await filter('no such shop', []);
    expect(find.text('No matching categories.'), findsOneWidget);
    await filter('  CLiNiCs  ', ['Dental', 'Labs']);
    expect(find.text('No matching categories.'), findsNothing);
    await _tapShopRow(tester, 'Labs', leading: false);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Diagnostic Clinics'), findsOneWidget);
    expect(find.text('Hospitals'), findsNothing);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(find.text('Search categories'), findsOneWidget);
    expect(find.text('Hospitals').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'large text on a narrow phone keeps the final shop row and back usable',
      (tester) async {
    await _openShopCategories(tester);
    final id = _shopChoices.keys.last;
    final last = find.text(_shopChoices[id]!);
    expect(last.hitTestable(), findsNothing);
    await tester.scrollUntilVisible(last, 220,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    expect(find.text('Shop Category').hitTestable(), findsOneWidget);
    expect(find.byType(TextField).hitTestable(), findsNothing);
    await _tapShopRow(tester, id, leading: true);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Add Business'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'registering a shop validates the phone, saves hours and returns to searchable owner cards',
      (tester) async {
    final repository = _RegistrationRepository();
    await _open(tester, const BusinessUnitDashboard(),
        repository: repository, scale: 1, width: 390);
    await _tap(tester, 'Shop');
    await _tap(tester, 'Continue');
    await tester.enterText(find.byType(TextField), 'hosp');
    await tester.pumpAndSettle();
    expect(find.text('Jewellery'), findsNothing);
    await _tapShopRow(tester, 'Hospitals', leading: true);
    expect(find.text('Shop · Hospitals'), findsOneWidget);

    Future<void> fill(String label, String value) async {
      final field = find.descendant(
          of: find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.label == label),
          matching: find.byType(TextField));
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }

    await fill('Business / Company Name *', 'Valley Medical Centre');
    await fill('Headquarters / Main Address *', 'Market Street');
    await fill('Opening hours (optional)', ' Mon–Sat 9 AM – 6 PM ');
    await fill('Business Phone Number *', '1234567890');
    tester
        .widget<AddressPlacePicker>(find.byType(AddressPlacePicker))
        .onChanged((id: 'town', label: 'Kochi'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Submit Application');
    expect(repository.submissions, isEmpty);
    expect(find.text('Enter a valid 10-digit Indian mobile number.'),
        findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await fill('Business Phone Number *', '+91 98765 43210');
    await _tap(tester, 'Submit Application');
    expect(repository.submissions.single.openingHours, 'Mon–Sat 9 AM – 6 PM');
    expect(repository.request['hiringProfile'], {'shopCategory': 'Hospitals'});
    expect(repository.request['address'], 'Market Street, Kochi');
    expect(repository.request['locationId'], 'town');
    expect(repository.request['phone'], '+919876543210');
    expect(find.text('My Businesses (1)'), findsOneWidget);
    expect(find.text('Pending verification'), findsOneWidget);
    expect(find.text('Application submitted · awaiting verification.'),
        findsOneWidget);
    for (final action in [
      'Plans',
      'Operators',
      'Dashboard',
      'Deleted businesses'
    ]) {
      expect(find.text(action), findsOneWidget);
    }
    await tester.pump(const Duration(seconds: 4));
    final search = find.byType(TextField);
    await tester.enterText(search, 'Jewellery');
    await tester.pumpAndSettle();
    expect(find.text('No matching businesses.'), findsOneWidget);
    expect(find.text('Valley Medical Centre'), findsNothing);
    await tester.enterText(search, 'hospitals');
    await tester.pumpAndSettle();
    expect(find.text('Valley Medical Centre'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller?.text, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'service details follow each choice when going back and reselecting',
      (tester) async {
    const categories = {
      'Hall': 'HALL',
      'Catering': 'CATERING',
      'Photography': 'PHOTOGRAPHY',
      'Decoration': 'DECORATION',
      'Makeup & Beauty Service': 'MAKEUP',
    };
    final journey = await _open(tester, const ListBusinessTypeScreen(),
        width: 390, scale: 1);
    await _tap(tester, 'Service Business');
    await _tap(tester, 'Continue');
    final proceed = find.widgetWithText(FilledButton, 'Continue');
    expect(tester.widget<FilledButton>(proceed).onPressed, isNull);
    expect(ServiceCategory.values.map((c) => c.label), categories.keys);
    for (final entry in categories.entries) {
      await _tap(tester, entry.key);
      await _tap(tester, 'Continue');
      expect(find.text('Service Business – ${entry.key}'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(
          find.textContaining(RegExp('Service category', caseSensitive: false)),
          findsNothing);
      final heading = find.text('Business Information');
      final name = find.text('Business / Company Name *');
      final input = find.byType(TextField).first;
      expect(tester.getBottomLeft(heading).dy,
          lessThanOrEqualTo(tester.getTopLeft(name).dy));
      expect(tester.getBottomLeft(name).dy,
          lessThanOrEqualTo(tester.getTopLeft(input).dy));
      final details = tester.widget<ListBusinessDetailsScreen>(
          find.byType(ListBusinessDetailsScreen));
      expect(details.serviceCategory?.id, entry.value);
      expect(details.serviceCategory?.serviceType,
          entry.value == 'MAKEUP' ? null : entry.value);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(proceed).onPressed, isNotNull);
    }
    expect(journey.calls.map((e) => e.selection).whereType<String>(),
        ['SERVICE', ...categories.values]);
  });

  testWidgets(
      'event service selection and contact controls fit a narrow large-text screen',
      (tester) async {
    await _open(tester, const ListBusinessTypeScreen());
    await _tap(tester, 'Service Business');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Makeup & Beauty Service');
    await _tap(tester, 'Continue');
    expect(find.text('Step 2 of 2'), findsOneWidget);
    expect(find.text('Service Business – Makeup & Beauty Service'),
        findsOneWidget);
    final map = find.text('Pin exact location on map');
    await tester.ensureVisible(map);
    await tester.pumpAndSettle();
    expect(map.hitTestable(), findsOneWidget);
    expect(find.byType(BackButton).hitTestable(), findsOneWidget);
    expect(find.text('Submit Application').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
