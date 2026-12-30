import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/list_business_type_screen.dart';
import 'package:gixbee/features/business/rental_business_tools.dart';
import 'package:gixbee/shared/models/business.dart';

Business _business(String specialty,
        {String type = 'RENTAL', String status = 'VERIFIED'}) =>
    Business.fromJson({
      'id': 'rental-1',
      'name': 'Rentals',
      'type': type,
      'specialty': specialty,
      'status': status,
      'rentalProfile': {
        'serviceAreaIds': ['d1', 's1'],
        'photos': ['/uploads/cover.jpg'],
        'documentType': 'GST / Trade Licence',
      },
    });

void main() {
  test('rental tracks and evidence stay scoped to the rental business', () {
    for (final track in RentalTrack.values) {
      expect(_business(track.name).rentalTrack, track.name);
      expect(_business(track.name, type: 'SHOP').rentalTrack, isNull);
      expect(_business(track.name, type: 'SHOP').toJson(),
          isNot(contains('rentalProfile')));
    }
    expect(_business('Mixed catalogue').rentalTrack, isNull);
    expect(
        RentalTrack.vehicle.documents, contains('Commercial RC & Insurance'));
    expect(RentalTrack.equipment.documents,
        isNot(contains('Commercial RC & Insurance')));
    final saved = _business('equipment');
    expect(saved.rentalPhotos, ['/uploads/cover.jpg']);
    expect(saved.rentalAreaIds, {'d1', 's1'});
    expect(
        saved.toJson()['rentalProfile']['documentType'], 'GST / Trade Licence');
  });

  testWidgets('only verified rentals have owner management tools',
      (tester) async {
    Future<void> open(Business row) => tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                  child: RentalBusinessTools(business: row)),
            ),
          ),
        ));
    await open(_business('equipment', status: 'PENDING'));
    expect(find.text('Operators'), findsNothing);
    await open(_business('equipment', type: 'SHOP'));
    expect(find.text('Operators'), findsNothing);
    await open(_business('vehicle'));
    for (final title in [
      'Operators',
      'Service Areas',
      'Photos & Gallery',
      'Business Profile',
      'Deleted Business'
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });
}
