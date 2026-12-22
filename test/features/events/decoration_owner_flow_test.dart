import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/decoration_entry_screen.dart';
import 'package:gixbee/features/events/decoration_price_math.dart';

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String label, String text) async {
  final field = find.widgetWithText(TextFormField, label);
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester,
  Future<bool> Function(Map<String, dynamic>) onSave, {
  bool package = true,
  Map<String, dynamic>? item,
  double width = 390,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 790));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
    home: Builder(
        builder: (context) => Scaffold(
                body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<Map<String, dynamic>>(
                  builder: (_) => DecorationEntryScreen(
                      createPackage: package, item: item, onSave: onSave),
                )),
                child: const Text('Open editor'),
              ),
            ))),
  )));
  await _tap(tester, 'Open editor');
}

void main() {
  test('decoration list price and offer use integer half-up rounding', () {
    expect(DecorationPriceMath.offerPrice(101, 50), 51);
    expect(DecorationPriceMath.offerPrice(20000, 10), 18000);
    expect(DecorationPriceMath.offerPrice(1000, 0), 1000);
    expect(DecorationPriceMath.isValid(1, 90), isTrue);
    expect(DecorationPriceMath.isValid(0, 10), isFalse);
    expect(DecorationPriceMath.isValid(101, 91), isFalse);
    expect(() => DecorationPriceMath.offerPrice(101, -1), throwsRangeError);
  });

  testWidgets('publish a package after retry, keeping extras outside the price',
      (tester) async {
    final submissions = <Map<String, dynamic>>[];
    await _open(tester, (entry) async {
      submissions.add(entry);
      return submissions.length > 1;
    });
    await _tap(tester, 'Next');
    await _tap(tester, 'Christian');
    await _enter(tester, 'Package name *', 'Wedding Stage');
    await _tap(tester, 'Next');
    expect(find.text('Church Decoration'), findsOneWidget);
    expect(find.text('Stage / Mandapam'), findsNothing);
    await _tap(tester, 'Next: Set pricing');
    expect(find.text('Add at least one decoration item.'), findsOneWidget);
    await _tap(tester, 'Church Decoration');
    await _tap(tester, 'Altar Floral Decoration');
    await _tap(tester, 'Add item');
    await _tap(tester, 'Add Custom Item');
    await _enter(tester, 'Item name *', 'Flower arch');
    await _enter(tester, 'Location / placement', 'Entrance');
    await _tap(tester, 'Extra add-on');
    await _enter(tester, 'Extra price (₹) *', '3500');
    await _tap(tester, 'Add item');
    await _tap(tester, 'Next: Set pricing');
    await _enter(tester, 'Package amount (₹) *', '20000');
    await _tap(tester, 'Discount for customers');
    await _enter(tester, 'Discount % (1–90)', '10');
    await _tap(tester, 'GST additional (as applicable)');
    await _tap(tester, 'Preview');
    expect(find.text('Optional extras'), findsOneWidget);
    await _tap(tester, 'Publish Package');
    expect(find.textContaining('Could not save'), findsOneWidget);
    await _tap(tester, 'Publish Package');
    expect(submissions.length, 2);
    expect(submissions.first, submissions.last);
    final saved = submissions.last;
    expect(saved['kind'], 'PACKAGE');
    expect(saved['active'], true);
    expect(saved['addon'], false);
    expect(saved['level'], 'Standard');
    expect(saved['price'], 18000);
    expect(saved['listPrice'], 20000);
    expect(saved['discountPct'], 10);
    expect(saved['name'], 'Wedding Stage');
    expect(saved['community'], 'Christian');
    expect(saved['gstTreatment'], 'Additional');
    expect(saved['components'][0]['extra'], false);
    expect(saved['components'][1]['extraPrice'], 3500);
    expect(saved['components'][1]['placement'], 'Entrance');
    await _tap(tester, 'View packages');
    expect(find.text('Open editor'), findsOneWidget);
  });

  testWidgets('other functions scope the catalogue and require an occasion',
      (tester) async {
    await _open(tester, (_) async => false, width: 320);
    await _tap(tester, 'Other Functions');
    await _tap(tester, 'Next');
    expect(find.text('Christian'), findsNothing);
    await _enter(tester, 'Package name *', 'Baptism stage');
    await _tap(tester, 'Next');
    expect(find.text('Select a function type.'), findsOneWidget);
    await _tap(tester, 'Baptism / Christening');
    await _tap(tester, 'Next');
    expect(find.text('Baptism & Christening'), findsOneWidget);
    expect(find.text('Stage / Mandapam'), findsNothing);
    expect(find.text('Birthday & Celebration'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new standalone services require three uploaded samples',
      (tester) async {
    await _open(tester, (_) async => false, package: false);
    await _tap(tester, 'Stage & Backdrop');
    await _tap(tester, 'Next');
    await _enter(tester, 'Amount (₹) *', '3000');
    await _tap(tester, 'Next: Preview');
    expect(find.text('Add all 3 service photos.'), findsOneWidget);
  });

  testWidgets('changing audience asks before removing existing package items',
      (tester) async {
    final original = <String, dynamic>{
      'decorationVersion': 1,
      'kind': 'PACKAGE',
      'name': 'Naming day',
      'packageCategory': 'other',
      'otherFunctionType': 'baptism',
      'community': '',
      'components': [
        {
          'name': 'Baptism Altar / Font Florals',
          'category': 'Baptism & Christening',
          'quantity': 1,
          'unit': 'Per Event',
          'extra': false,
        }
      ]
    };
    await _open(tester, (_) async => false, item: original);
    await _tap(tester, 'Wedding & Related Functions');
    await _tap(tester, 'Next');
    await _tap(tester, 'Next');
    expect(find.text('Select a community.'), findsOneWidget);
    await _tap(tester, 'Christian');
    await _tap(tester, 'Next');
    await _tap(tester, 'Go back');
    await _tap(tester, 'Next');
    await _tap(tester, 'Remove items');
    expect(find.text('Include in Package (0)'), findsOneWidget);
    expect(original['components'], hasLength(1));
  });

  testWidgets('editing a service restores pricing, photos and charge terms',
      (tester) async {
    Map<String, dynamic>? saved;
    final original = <String, dynamic>{
      'id': '123e4567-e89b-42d3-a456-426614174001',
      'decorationVersion': 1,
      'kind': 'ITEM',
      'categoryId': 'w06',
      'listPrice': 3000,
      'discountPct': 10,
      'price': 2700,
      'gstTreatment': 'Included',
      'priceUnit': 'Per Set',
      'setup': 'Extra',
      'transport': 'Not applicable',
      'photos': [for (var i = 1; i <= 3; i++) 'https://example.test/$i.jpg'],
    };
    await _open(tester, (entry) async {
      saved = entry;
      return true;
    }, item: original);
    await _tap(tester, 'Next');
    await _tap(tester, 'Next: Preview');
    await _tap(tester, 'Next: Publish');
    await _tap(tester, 'Save as Draft');
    for (final key in original.keys) {
      expect(saved![key], original[key], reason: key);
    }
    expect(saved!['active'], false);
    expect(saved!['name'], 'Car Decoration');
  });

  testWidgets('reopening a package draft preserves components and extra terms',
      (tester) async {
    Map<String, dynamic>? saved;
    final original = <String, dynamic>{
      'id': '123e4567-e89b-42d3-a456-426614174002',
      'decorationVersion': 1,
      'kind': 'PACKAGE',
      'name': 'Reception',
      'description': 'A flower-filled reception',
      'packageCategory': 'wedding',
      'community': 'Others',
      'otherCommunity': 'Interfaith',
      'level': 'Premium',
      'listPrice': 5000,
      'discountPct': 10,
      'price': 4500,
      'gstTreatment': 'Not Applicable',
      'active': false,
      'photos': <String>[],
      'components': [
        {
          'name': 'Flower arch',
          'category': 'Floral Decoration',
          'quantity': 2,
          'unit': 'Per Item',
          'extra': true,
          'extraPrice': 700,
          'description': 'Jasmine and roses',
          'placement': 'Entrance',
        }
      ]
    };
    await _open(tester, (entry) async {
      saved = entry;
      return true;
    }, item: original);
    await _tap(tester, 'Next');
    await _tap(tester, 'Next');
    await _tap(tester, 'Extra Add-ons (1)');
    await _tap(tester, 'Edit');
    await _tap(tester, 'Save item');
    await _tap(tester, 'Next: Set pricing');
    await _tap(tester, 'Preview');
    await _tap(tester, 'Save as Draft');
    for (final key in original.keys) {
      expect(saved![key], original[key], reason: key);
    }
  });

  testWidgets('legacy add-on can be saved as draft without losing its id',
      (tester) async {
    Map<String, dynamic>? saved;
    final original = <String, dynamic>{
      'id': '123e4567-e89b-42d3-a456-426614174001',
      'name': 'Flower arch',
      'kind': 'ITEM',
      'price': 2500,
      'listPrice': 2500,
      'discountPct': 0,
      'active': true,
      'addon': true,
    };
    await _open(tester, (entry) async {
      saved = entry;
      return true;
    }, item: original);
    await _tap(tester, 'Save as draft');
    expect(saved!['id'], original['id']);
    expect(saved!['kind'], 'ITEM');
    expect(saved!['addon'], true);
    expect(saved!['active'], false);
    expect(saved!.containsKey('decorationVersion'), false);
  });
}
