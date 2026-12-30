import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/rentals/rental_store_screen.dart';
import 'package:gixbee/repositories/rentals_repository.dart';
import 'package:gixbee/shared/widgets/shop_gallery.dart';

class _StoreCatalog extends RentalCatalogController {
  _StoreCatalog() : super('store');
  @override
  Future<RentalCatalog> build() async =>
      const RentalCatalog([], 1, hasMore: false);
}

void main() {
  for (final legacy in [true, false]) {
    testWidgets('rental store shows only published details (legacy $legacy)',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 520);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          rentalCatalogProvider('store').overrideWith(_StoreCatalog.new),
        ],
        child: MaterialApp(
          home: RentalStoreScreen(store: {
            'id': 'store',
            'name': 'Rental store',
            'location': 'Town',
            if (!legacy) ...{
              'openingHours': 'Monday to Saturday, 9 AM to 5 PM',
              'photos': ['/uploads/cover.jpg'],
            },
          }),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Town'), findsOneWidget);
      expect(find.text('No items listed yet'), findsOneWidget);
      expect(find.text('Monday to Saturday, 9 AM to 5 PM'),
          legacy ? findsNothing : findsOneWidget);
      expect(find.byType(ShopGallery), legacy ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
