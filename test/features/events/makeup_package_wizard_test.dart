import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/makeup_package_catalog.dart';
import 'package:gixbee/features/events/makeup_package_draft.dart';
import 'package:gixbee/features/events/makeup_package_price.dart';
import 'package:gixbee/features/events/makeup_package_wizard_screen.dart';
import 'package:gixbee/shared/models/business.dart';

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).first;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String label, String text) async {
  final field = find.widgetWithText(TextFormField, label).first;
  await tester.ensureVisible(field);
  await tester.pumpAndSettle();
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

Future<void> _open(
    WidgetTester tester, Future<void> Function(Map<String, dynamic>) onSave,
    {Map<String, dynamic>? initial}) async {
  await tester.binding.setSurfaceSize(const Size(320, 480));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
      home: Builder(
    builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<bool>(
          builder: (_) => MakeupPackageWizardScreen(
            business: Business(
                id: 'salon',
                name: 'Studio',
                ownerId: 'owner',
                type: 'SERVICE',
                status: 'VERIFIED'),
            initial: initial,
            onSave: onSave,
          ),
        )),
        child: const Text('Open'),
      ),
    ),
  )));
  await _tap(tester, 'Open');
}

void main() {
  test('all twelve starter packages use only eligible services', () {
    for (final category in MakeupPackageCatalog.categories.keys) {
      for (final gender in MakeupPackageCatalog.events.keys) {
        final visible = MakeupPackageCatalog.visibleServices(category, gender);
        expect(visible.containsKey('makeup_draping'),
            category == 'wedding_related');
        expect(visible.containsKey('beard_shave'), gender == 'male');
        expect(visible.containsKey('hair_removal'), gender == 'female');
        final ids =
            visible.values.expand((group) => group).map((s) => s.id).toSet();
        for (final level in MakeupPackageCatalog.levels) {
          final draft = MakeupPackageDraft()
            ..changeCategory(category)
            ..changeGender(gender)
            ..changeLevel(level);
          expect(draft.current!.name, isNotEmpty);
          expect(draft.current!.included, isNotEmpty);
          expect(ids.containsAll(draft.current!.included), isTrue);
        }
      }
    }
  });

  test(
      'salon rates override defaults, switching category strips wedding-only items and events',
      () {
    final draft = MakeupPackageDraft(items: [
      {
        'kind': 'ITEM',
        'categoryId': 'ind_w_threading',
        'price': 1000,
        'active': false
      },
      {
        'kind': 'ITEM',
        'categoryId': 'ind_w_threading',
        'price': 250,
        'active': true
      },
    ])
      ..changeCategory('wedding_related')
      ..changeGender('female')
      ..changeLevel('Basic');
    draft.events.add('bride_wedding');
    final basic = draft.current!;
    basic.add('makeup_draping', 'Trial look');
    basic.add('makeup_draping', 'Eyelashes',
        serviceId: 'mk_lashes', amount: 700);
    basic.include('mk_lashes', true);
    expect(basic.extras, isEmpty);
    basic.add('makeup_draping', 'Special eye look', amount: 300);
    draft.changeLevel('Premium');
    expect(draft.current!.name, 'Airbrush Bridal Premium');
    draft.changeLevel('Basic');
    expect(draft.current, same(basic));
    draft.changeCategory('beauty_grooming');
    final entry = draft.toEntry(active: false);
    expect(entry['includedServiceIds'], ['hr_event_style_f', 'rm_threading']);
    expect(entry['singleServicesTotal'], 2500 + 250);
    expect(entry['eventsCovered'], isEmpty);
    expect(entry['customServices'], isEmpty);
    expect(entry['extraAddons'], isEmpty);
    draft.changeGender('male');
    expect(draft.current, isNull);
  });

  testWidgets(
      'validate all steps, retry and publish with separate extras and discounted price',
      (tester) async {
    final writes = <Map<String, dynamic>>[];
    await _open(tester, (entry) async {
      writes.add(entry);
      if (writes.length == 1) throw Exception('Please retry');
    });
    await _tap(tester, 'Next');
    expect(find.text('Select a package category.'), findsOneWidget);
    await _tap(tester, 'Wedding & Related');
    await _tap(tester, 'Next');
    await _tap(tester, 'Female');
    await _tap(tester, 'Basic');
    await _tap(tester, 'Next: Extra add-ons');
    expect(find.text('Select at least one event.'), findsOneWidget);
    await _tap(tester, 'Bride — Wedding');
    await _tap(tester, 'Bride — Engagement');
    await _tap(tester, 'Add custom service');
    await _enter(tester, 'Service name', 'Wedding touch-up');
    await _tap(tester, 'Add');
    await _tap(tester, 'Next: Extra add-ons');
    expect(find.text('Classic bridal makeup'), findsNothing);
    await _tap(tester, 'Long hair extra');
    await _tap(tester, 'Next: Package Price');
    expect(find.text('Enter one price for each extra add-on.'), findsOneWidget);
    await _enter(tester, 'Extra price (₹) *', '500');
    await _tap(tester, 'Next: Package Price');
    await _tap(tester, 'Preview');
    expect(find.text('Step 4 of 5'), findsOneWidget);
    await _enter(tester, 'Basic package amount (₹) *', '10001');
    await _tap(tester, 'Offer / discount for customers');
    await _enter(tester, 'Discount % (1–90)', '50');
    await _tap(tester, 'GST included in price');
    await _tap(tester, 'GST not applicable');
    await _tap(tester, 'Preview');
    expect(find.text('• Wedding touch-up'), findsOneWidget);
    expect(find.text(makeupMoney(5001)), findsOneWidget);
    await _tap(tester, 'Publish Package');
    await _tap(tester, 'Publish Package');
    expect(writes.first, equals(writes.last));
    expect(writes.last['eventsCovered'], ['bride_wedding', 'bride_engagement']);
    expect(writes.last['price'], 5001);
    expect(writes.last['listPrice'], 10001);
    expect(writes.last['gstTreatment'], 'Not Applicable');
    expect(writes.last['extraAddons'].single['price'], 500);
    expect(writes.last['active'], isTrue);
    await _tap(tester, 'View packages');
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets(
      'editing a beauty package preserves ID, extras and pricing while saving draft',
      (tester) async {
    final draft = MakeupPackageDraft()
      ..changeCategory('beauty_grooming')
      ..changeGender('male')
      ..changeLevel('Standard');
    draft.current!.price.listPrice = 3000;
    draft.current!.add('hair_styling', 'Hot towels', amount: 125);
    final original = draft.toEntry(active: false);
    late Map<String, dynamic> saved;
    await _open(tester, (entry) async => saved = entry, initial: original);
    expect(find.text('Events covered'), findsNothing);
    await _enter(tester, 'Package name', 'Skin and hair');
    await _tap(tester, 'Next: Extra add-ons');
    await _enter(tester, 'Extra price (₹) *', '160');
    await _tap(tester, 'Next: Package Price');
    await _tap(tester, 'Preview');
    await _tap(tester, 'Save as Draft');
    expect(saved['name'], 'Skin and hair');
    expect(saved['id'], original['id']);
    expect(saved['active'], isFalse);
    expect(saved['price'], 3000);
    expect(saved['extraAddons'].single['price'], 160);
    expect(original['extraAddons'].single['price'], 125);
    expect(find.text('Open'), findsOneWidget);
  });
}
