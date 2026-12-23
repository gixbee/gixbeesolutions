import 'package:gixbee/shared/widgets/gx_city_field.dart';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart' show Placemark;
import 'package:gixbee/features/booking/location_pin_screen.dart';
import 'package:gixbee/features/jobs/seeker_profile_wizard.dart';
import 'package:gixbee/features/profile/addresses/address_line.dart';
import 'package:gixbee/features/profile/addresses/address_place_picker.dart';
import 'package:gixbee/repositories/addresses_repository.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/repositories/matching_repository.dart';

class _Places extends MatchingRepository {
  _Places() : super(Dio());

  @override
  Future<List<Map<String, dynamic>>> searchHiringLocations(String query,
          {int offset = 0, CancelToken? cancelToken}) async =>
      [
        {
          'id': 'K',
          'name': 'Kochi',
          'stateName': 'Kerala',
          'kind': 'PLACE',
          'lat': 9.93,
          'lng': 76.26
        },
        {
          'id': 'missing',
          'name': 'Missing longitude',
          'kind': 'PLACE',
          'lat': 9.93
        },
        {'id': 'bad', 'name': 'Bad pin', 'kind': 'PLACE', 'lat': 0, 'lng': 0},
      ];
}

class _Cities extends CitiesRepository {
  _Cities() : super(Dio());
  final requests = <String, Completer<Map<String, dynamic>?>>{};
  @override
  Future<Map<String, dynamic>?> resolvePlace({
    required String locality,
    required String state,
    required double lat,
    required double lng,
  }) {
    expect(locality.contains(','), isFalse);
    return (requests[locality] = Completer<Map<String, dynamic>?>()).future;
  }
}

void main() {
  const kochi = PinnedLocation(
      lat: 9.93,
      lng: 76.26,
      address: 'Kochi',
      locality: 'Kochi',
      region: 'Kerala');
  const maramon = PinnedLocation(
      lat: 9.33,
      lng: 76.69,
      address: 'Maramon, Kerala',
      locality: 'Maramon',
      region: 'Keralam');
  const active =
      CityEntry(id: 'K', name: 'Kochi', state: 'Kerala', lat: 9.93, lng: 76.26);
  late _Cities repo;
  AddressPlace? value;
  setUp(() {
    repo = _Cities();
    value = null;
  });
  Widget build(PinnedLocation pin) => ProviderScope(
        overrides: [
          citiesRepositoryProvider.overrideWithValue(repo),
          matchingRepositoryProvider.overrideWithValue(_Places())
        ],
        child: MaterialApp(
            home: Scaffold(
                body: AddressPlacePicker(
          pin: pin,
          onChanged: (v) => value = v,
        ))),
      );
  testWidgets('a verified alias keeps the English town and catalogue ID',
      (tester) async {
    final pin = PinnedLocation.fromPlacemarks(
      lat: 9.44,
      lng: 76.54,
      preferEnglish: true,
      placemarks: const [
        Placemark(
          street: 'CGRW+872',
          subLocality: 'Perunna',
          subAdministrativeArea: 'Kottayam',
          administrativeArea: 'Keralam',
          postalCode: '686102',
        ),
        Placemark(locality: 'Changanassery, Kottayam, Kerala'),
      ],
    );
    expect(pin.address,
        'CGRW+872, Perunna, Changanassery, Kottayam, Kerala, 686102');
    await tester.pumpWidget(build(pin));
    repo.requests['Changanassery']!.complete({
      'id': 'town-a',
      'name': 'Changanācheri',
      'districtName': 'Kottayam',
      'stateName': 'Kerala',
    });
    await tester.pumpAndSettle();
    const label = 'Changanassery, Kottayam, Kerala';
    expect(find.text(label), findsOneWidget);
    expect(value, (id: 'town-a', label: label));
    expect(find.textContaining('Changanācheri'), findsNothing);

    await tester.pumpWidget(build(kochi));
    repo.requests['Kochi']!.complete({
      'id': 'town-b',
      'name': 'കൊച്ചി',
      'districtName': 'Ernakulam',
      'stateName': 'Kerala',
    });
    await tester.pumpAndSettle();
    expect(find.text(label), findsNothing);
    expect(value, (id: 'town-b', label: 'Kochi, Ernakulam, Kerala'));
  });

  testWidgets('use the verified English name when the pin has no English alias',
      (tester) async {
    const pin = PinnedLocation(
        lat: 9.93,
        lng: 76.26,
        address: 'Fort Kochi',
        locality: 'കൊച്ചി',
        region: 'Kerala');
    await tester.pumpWidget(build(pin));
    repo.requests['കൊച്ചി']!.complete({
      'id': 'K',
      'name': 'Kochi',
      'stateName': 'Kerala',
    });
    await tester.pumpAndSettle();
    expect(find.text('Kochi, Kerala'), findsOneWidget);
    expect(value?.id, 'K');
  });

  test('English pin lookup skips an untranslated result and keeps the pin', () {
    final pin = PinnedLocation.fromPlacemarks(
      lat: 9.93,
      lng: 76.26,
      preferEnglish: true,
      placemarks: const [
        Placemark(locality: 'കൊച്ചി', street: 'Market Road'),
        Placemark(locality: 'Kochi', administrativeArea: 'Kerala'),
      ],
    );
    expect((pin.lat, pin.lng), (9.93, 76.26));
    expect(pin.cityLabel, 'Kochi, Kerala');
    expect(pin.address, 'Market Road, Kochi, Kerala');
  });

  test('a full Android map address can supply a missing town for the same PIN',
      () {
    const address = 'PRCF+MMF, Pallimukku, Alamcode, Keralam 695102, India';
    PinnedLocation pin(String state, String postalCode, {String? locality}) =>
        PinnedLocation.fromPlacemarks(
          lat: 8.77,
          lng: 76.82,
          preferEnglish: true,
          placemarks: [
            Placemark(
              street: address,
              subLocality: 'Pallimukku',
              locality: locality,
              subAdministrativeArea: 'Chirayinkizh',
              administrativeArea: state,
              postalCode: postalCode,
            ),
          ],
        );
    final result = pin('Kerala', '695102');
    expect(result.cityLabel, 'Alamcode, Kerala');
    expect(result.address, address);
    expect(pin('Kerala', '695103').locality, isNull);
    expect(pin('Karnataka', '695102').locality, isNull);
    expect(pin('Kerala', '695102', locality: 'Structured town').locality,
        'Structured town');
  });

  test('use an intact English alias from the same postal area for lookup', () {
    final pin = PinnedLocation.fromPlacemarks(
      lat: 9.93,
      lng: 76.26,
      preferEnglish: true,
      placemarks: const [
        Placemark(locality: 'Kōchi', postalCode: '682001'),
        Placemark(locality: 'Another town', postalCode: '682002'),
        Placemark(
            locality: 'കൊച്ചി (Kochi)',
            administrativeArea: 'കേരളം / Kerala',
            postalCode: '682001'),
      ],
    );
    expect(pin.locality, 'Kochi');
    expect(pin.region, 'Kerala');
    expect(pin.cityLabel, 'Kochi, Kerala');
  });

  testWidgets(
      'an unlisted town has a readable fallback without inventing an ID',
      (tester) async {
    const pin = PinnedLocation(
        lat: 9.33,
        lng: 76.69,
        address: 'Main Street',
        locality: 'Māramo\u0304n',
        region: 'Keralam');
    await tester.pumpWidget(build(pin));
    repo.requests[pin.locality]!.complete(null);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use map locality · Maramon, Kerala'));
    await tester.pumpAndSettle();
    expect(value?.label, 'Maramon, Kerala');
    expect(value?.id, isNull);
  });

  testWidgets(
      'new pin clears prior label and offers explicit unlisted locality',
      (tester) async {
    await tester.pumpWidget(build(kochi));
    repo.requests['Kochi']!
        .complete({'id': 'A', 'name': 'Kochi', 'stateName': 'Kerala'});
    await tester.pumpAndSettle();
    expect(value?.id, 'A');
    expect(find.text('Kochi, Kerala'), findsOneWidget);
    await tester.pumpWidget(build(maramon));
    repo.requests['Maramon']!.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('Kochi, Kerala'), findsNothing);
    await tester.tap(find.textContaining('Use map locality'));
    await tester.pumpAndSettle();
    expect(value?.label, 'Maramon, Kerala');
    expect(value?.id, isNull);
  });
  testWidgets('late lookup cannot overwrite a newer pin after offline lookup',
      (tester) async {
    await tester.pumpWidget(build(kochi));
    await tester.pumpWidget(build(maramon));
    repo.requests['Maramon']!.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Use map locality'));
    repo.requests['Kochi']!.complete({'id': 'K', 'name': 'Kochi'});
    await tester.pumpAndSettle();
    expect(value?.label, 'Maramon, Kerala');
  });
  testWidgets('editing during pin lookup invalidates late result',
      (tester) async {
    await tester.pumpWidget(build(kochi));
    await tester.enterText(find.byType(TextField), 'T');
    repo.requests['Kochi']!.complete({'id': 'K', 'name': 'Kochi'});
    await tester.pump();
    expect(value, isNull);
    expect(find.text('T'), findsOneWidget);
  });
  testWidgets(
      'manual town far from pin needs confirmation and invalid pins stay hidden',
      (tester) async {
    await tester.pumpWidget(build(maramon));
    repo.requests['Maramon']!.complete(null);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Koch');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('Bad pin'), findsNothing);
    expect(find.text('Missing longitude'), findsNothing);
    await tester.tap(find.text('Kochi'));
    await tester.pumpAndSettle();
    expect(find.textContaining('over 15 km'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(value, isNull);
    await tester.tap(find.text('Kochi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(value?.id, 'K');
    await tester.enterText(find.byType(TextField), 'K');
    await tester.pumpAndSettle();
    expect(value, isNull);
  });
  testWidgets(
      'partial text invalidates event city and stays unselected on blur',
      (tester) async {
    final c = TextEditingController(text: active.displayName);
    addTearDown(c.dispose);
    CityEntry? selected = active;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: GxCityField(
      cities: const [active],
      controller: c,
      label: 'City',
      onSelected: (v) => selected = v,
    ))));
    await tester.enterText(find.byType(TextField), 'Koc');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(selected, isNull);
  });
  test('business and saved address retain place, pin and optional service city',
      () {
    final b = Business.fromJson({
      'id': 'B',
      'type': 'SERVICE',
      'name': 'Example',
      'location': 'Maramon',
      'locationId': 'P',
      'pinLat': 9.33,
      'pinLng': 76.69
    });
    expect(b.toJson(), containsPair('locationId', 'P'));
    expect(b.toJson(), containsPair('pinLat', 9.33));
    expect(b.toJson().containsKey('cityId'), isFalse);
    final a = SavedAddress.fromJson(
        {'locationId': 'P', 'cityId': 'K', 'lat': '9.33', 'lng': 76.69});
    expect(a.hasPin, isTrue);
    expect(a.locationId, 'P');
    expect(activeCityById([active], a.cityId), active);
    expect(activeCityById([], a.cityId), isNull);
    expect(SavedAddress.fromJson({'lat': 0, 'lng': 0}).hasPin, isFalse);
    expect(SavedAddress.fromJson({'lat': 91, 'lng': 76}).hasPin, isFalse);
  });
  test('remote profile does not need a pin to be complete', () {
    final profile = <String, dynamic>{
      'preferredRoles': ['Painter'],
      'employmentTypes': ['FULL_TIME'],
      'preferredWorkMode': 'REMOTE'
    };
    expect(jobProfileNeedsWizard(profile), isFalse);
    profile['preferredWorkMode'] = 'HYBRID';
    expect(jobProfileNeedsWizard(profile), isTrue);
  });
  test('address components are included only once', () {
    expect(
        composeAddressLine(
            house: '12',
            area: 'Kochi, Kerala, 682001',
            city: 'Kochi, Kerala',
            pincode: '682001'),
        '12, Kochi, Kerala, 682001');
  });
}
