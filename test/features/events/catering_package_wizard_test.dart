import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/catering_package_wizard_screen.dart';
import 'package:gixbee/features/events/catering_text_field.dart';

void main() {
  const dishId = '22222222-2222-4222-8222-222222222222';
  const packageId = '33333333-3333-4333-8333-333333333333';

  test('catalogue character limits are independent of UTF-8 and UTF-16 size',
      () {
    expect(CateringTextField.validate('🍲' * 150, 'ക' * 3000), isNull);
    expect(CateringTextField.validate('🍲' * 151, ''), contains('150'));
    expect(CateringTextField.validate('Name', 'ക' * 3001), contains('3000'));
  });

  testWidgets('existing package survives Unicode edit, failed save and retry',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    var calls = 0;
    const name =
        'കേരളത്തിന്റെ പരമ്പരാഗത വിവാഹ സദ്യ വിഭവങ്ങൾ ഉൾപ്പെടുത്തിയ പ്രത്യേക കുടുംബ പാക്കേജ്';
    const message = 'Catalogue changed. Reload before saving again.';
    final attempts = <Map<String, dynamic>>[];
    final existing = <String, dynamic>{
      'id': packageId,
      'kind': 'PACKAGE',
      'name': 'Wedding Feast',
      'description': 'Traditional meal',
      'category': 'Wedding & Related Functions',
      'packageLevel': 'Basic',
      'diet': 'veg',
      'serveStyle': 'buffet',
      'dishIds': [dishId],
      'active': false,
      'rateMode': 'tiered',
      'discountPct': 10,
      'baseTiers': [
        {'minGuests': 1, 'maxGuests': 25, 'price': 500},
      ],
      'tiers': [
        {'minGuests': 1, 'maxGuests': 25, 'price': 450},
      ],
    };
    final dishes = <Map<String, dynamic>>[
      {
        'id': dishId,
        'kind': 'ITEM',
        'name': 'Welcome Drink',
        'diet': 'veg',
        'category': 'g01',
        'active': true,
      }
    ];

    await tester.pumpWidget(MaterialApp(
      home: Builder(
          builder: (context) => Scaffold(
                body: Center(
                    child: ElevatedButton(
                  onPressed: () => Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CateringPackageWizardScreen(
                          package: existing,
                          dishes: dishes,
                          onSave: (entry) async {
                            calls++;
                            attempts.add(entry);
                            if (calls == 1) {
                              final request =
                                  RequestOptions(path: '/events/catalogues');
                              throw DioException(
                                requestOptions: request,
                                response: Response(
                                  requestOptions: request,
                                  statusCode: 409,
                                  data: {'message': message},
                                ),
                              );
                            }
                            return true;
                          },
                        ),
                      )),
                  child: const Text('Open editor'),
                )),
              )),
    ));
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();

    // Category -> Name -> Selected menu -> Pricing -> Preview.
    await tester.tap(find.text('Next →'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, name);
    await tester.pumpAndSettle();
    expect(find.text('${name.runes.length}/150'), findsOneWidget);
    await tester.tap(find.text('Next →'));
    await tester.pumpAndSettle();
    expect(find.text('1 Dish'), findsOneWidget);
    await tester.tap(find.text('Next: Set Guest Count Pricing →'));
    await tester.pumpAndSettle();
    expect(find.text('10% off'), findsOneWidget);
    await tester.tap(find.text('Next →'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Publish Your Package'), findsOneWidget);

    await tester.tap(find.text('Save Package'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text(message), findsOneWidget);
    expect(attempts.single['name'], name);
    expect(find.text('Save Package'), findsOneWidget);
    expect(attempts.single['active'], false);
    expect(attempts.single['id'], packageId);
    expect(attempts.single['discountPct'], 10);
    expect((attempts.single['baseTiers'] as List)[0]['price'], 500);
    expect((attempts.single['tiers'] as List)[0]['price'], 450);
    expect(attempts.single['dishIds'], [dishId]);

    await tester.tap(find.text('Save Package'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('Open editor'), findsOneWidget);
    expect(find.text('Save Package'), findsNothing);
  });
}
