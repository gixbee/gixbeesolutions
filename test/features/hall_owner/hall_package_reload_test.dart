import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/hall_owner/hall_package_wizard_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/repositories/hall_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/models/service_subscription.dart';
import 'package:gixbee/shared/widgets/gx_text_field.dart';
import '../../service_subscription_fixture.dart';

class SavedHallRepository extends HallRepository {
  SavedHallRepository() : super(Dio());
  Map<String, dynamic>? saved;
  Map<String, dynamic>? metadata;
  bool fresh = false;

  @override
  Future<Map<String, dynamic>> getVenue(String businessId) async => {
        'commonParking': {'car': 45, 'bike': 70}
      };

  @override
  Future<Map<String, dynamic>> getHall(
          String businessId, String hallId) async =>
      {
        'name': 'Test Hall',
        'spaceType': 'indoor',
        'packageSaved': !fresh,
        'package': fresh
            ? null
            : saved ??
                {
                  'cancelPolicyNote': 'Keep this note',
                  'prices': {'extraAc': 2500, 'extraNoAc': 1000},
                  'events': ['wedding', 'conference'],
                  'slotOffers': [
                    {
                      'id': 'morning',
                      'enabled': true,
                      'hallFrom': '10:00',
                      'hallTo': '15:00',
                      'offerNoAc': false,
                      'offerAc': true,
                      'priceNoAc': 55000,
                      'priceAc': 75000,
                      'discountAcPct': 10,
                      'acUsage': 'partial',
                      'acHours': 2,
                      'acTiming': 'fixed',
                      'acFrom': '11:00',
                      'acTo': '13:00'
                    },
                  ]
                },
      };

  @override
  Future<Map<String, dynamic>> patchHall(
          String businessId, String hallId, Map<String, dynamic> data) async =>
      metadata = data;

  @override
  Future<Map<String, dynamic>> savePackage(
      String businessId, String hallId, Map<String, dynamic> package) async {
    saved = package;
    return {};
  }
}

void main() {
  final venue = Business(
      id: 'business',
      name: 'Venue',
      type: 'SERVICE',
      serviceType: 'HALL',
      ownerId: 'owner',
      status: 'VERIFIED');
  late SavedHallRepository repo;
  setUp(() => repo = SavedHallRepository());

  Future<void> tap(WidgetTester t, Finder target) async {
    if (target.hitTestable().evaluate().isEmpty) {
      await t.ensureVisible(target);
      await t.pumpAndSettle();
    }
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, String label) => tap(t, find.text(label));
  Future<void> enter(WidgetTester t, String label, String value) async {
    final field =
        find.byWidgetPredicate((w) => w is GxTextField && w.label == label);
    await t.ensureVisible(field);
    await t.enterText(field, value);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t,
      {HallPackageSection? section,
      String plan = 'FREE',
      double width = 390}) async {
    t.view.physicalSize = Size(width, 840);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(ProviderScope(
        overrides: [
          hallRepositoryProvider.overrideWithValue(repo),
          serviceSubscriptionProvider(venue.id).overrideWith((_) async =>
              ServiceSubscription.fromJson(servicePlanFixture(plan))),
          myBusinessesProvider.overrideWith((_) async => [venue]),
        ],
        child: MaterialApp(
            home: Builder(
                builder: (context) => Scaffold(
                        body: Center(
                      child: TextButton(
                          onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute<void>(
                                  builder: (_) => HallPackageWizardScreen(
                                      business: venue,
                                      hallId: 'hall',
                                      section: section))),
                          child: const Text('Open')),
                    ))))));
    await press(t, 'Open');
  }

  Future<void> review(WidgetTester t) async {
    for (var i = 0; i < 3; i++) {
      await press(t, 'Continue');
    }
    await press(t, 'Continue to review');
    expect(find.text('Shared parking · 45 cars · 70 bikes'), findsOneWidget);
  }

  testWidgets('saved discounts, fixed AC and notes survive setup and reload',
      (t) async {
    await open(t);
    await press(t, 'Continue');
    await press(t, 'Continue');
    expect(find.text('Edit Morning'), findsOneWidget);
    expect(find.text('₹67,500'), findsOneWidget);
    expect(find.textContaining('2 h AC · 11:00–13:00'), findsOneWidget);
    await press(t, 'Continue');
    expect(find.text('Upgrade to Starter'), findsOneWidget);
    expect(find.text('Min notice (days)'), findsNothing);
    await press(t, 'Continue to review');
    await press(t, 'Cancellation');
    expect(find.text('Keep this note'), findsOneWidget);
    await press(t, 'Update package');
    expect(repo.metadata, isNull);
    final slot = (repo.saved!['slotOffers'] as List).first as Map;
    expect(slot['offerNoAc'], false);
    expect(slot['discountAcPct'], 10);
    expect(slot['acHours'], 2);
    expect(slot['acFrom'], '11:00');
    expect(slot['acTo'], '13:00');
    expect(repo.saved!['cancelPolicyNote'], 'Keep this note');
    await t.pump(const Duration(seconds: 4));
    await press(t, 'Open');
    await press(t, 'Continue');
    await press(t, 'Continue');
    await press(t, 'Edit Morning');
    expect(find.text('Limited hours · Fixed schedule'), findsOneWidget);
    expect(find.text('AC starts'), findsOneWidget);
    expect(find.text('₹67,500'), findsOneWidget);
  });

  testWidgets('new hall can undo a review edit or commit a single section',
      (t) async {
    repo.fresh = true;
    await open(t);
    await review(t);
    expect(find.text('Step 5 of 5'), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('hall-edit-2')));
    await enter(t, 'Space name', 'Discarded');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await press(t, 'Discard');
    expect(find.text('Test Hall'), findsOneWidget);
    expect(repo.metadata, isNull);
    await tap(t, find.byKey(const ValueKey('hall-edit-2')));
    await enter(t, 'Space name', 'New Hall');
    await press(t, 'Done · review');
    expect(find.text('New Hall'), findsOneWidget);
    expect(repo.metadata, isNull);
    await press(t, 'Save hall package');
    expect(repo.metadata, {'name': 'New Hall', 'spaceType': 'indoor'});
    expect(repo.saved!['slotOffers'], hasLength(3));
  });

  testWidgets(
      'focused pricing validates, previews discounts and saves extra hours',
      (t) async {
    await open(t, section: HallPackageSection.pricing, width: 320);
    expect(find.textContaining('Step '), findsNothing);
    await press(t, 'Edit Morning');
    await enter(t, 'Discount (%)', '100');
    await press(t, 'Save changes');
    expect(repo.saved, isNull);
    expect(find.textContaining('must be between 0 and 99'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await enter(t, 'Discount (%)', '20');
    expect(find.text('₹60,000'), findsOneWidget);
    await press(t, 'Limited hours · Flexible');
    await enter(t, 'AC hours included', '2.5');
    expect(find.textContaining('2 h 30 min AC'), findsOneWidget);
    await press(t, 'Done');
    await press(t, 'Edit extra charges');
    await enter(t, 'With AC (₹/hr)', '3200');
    await press(t, 'Save changes');
    final first = repo.saved!['slotOffers'][0];
    expect(first['discountAcPct'], 20);
    expect(first['acHours'], 2.5);
    expect(first['acTiming'], 'flexible');
    expect(repo.saved!['prices'], {'extraAc': 3200, 'extraNoAc': 1000});
    expect(repo.saved!['events'], ['wedding', 'conference']);
    expect(repo.metadata, isNull);
  });

  testWidgets(
      'focused policy changes preview the discounted rent and preserve other sections',
      (t) async {
    await open(t, section: HallPackageSection.policies, plan: 'STARTER');
    expect(find.text('Min notice (days)'), findsOneWidget);
    await press(t, 'Percentage');
    await enter(t, 'Percentage of hall rent', '20');
    expect(find.text('₹13,500'), findsOneWidget);
    expect(find.text('₹54,000'), findsOneWidget);
    await press(t, 'Rescheduling');
    await press(t, 'Add a rule');
    await enter(t, 'Extra instructions (optional)', 'Check availability');
    await press(t, 'Save changes');
    expect(repo.saved!['payment']['advancePct'], 20);
    expect(repo.saved!['cancelRules'], hasLength(6));
    expect(repo.saved!['rescheduleRules'], hasLength(7));
    expect(repo.saved!['reschedulePolicyNote'], 'Check availability');
    expect(repo.saved!['cancelPolicyNote'], 'Keep this note');
    expect(repo.saved!['slotOffers'], hasLength(1));
    expect(repo.metadata, isNull);
  });

  testWidgets('single event edit does not modify slot data', (t) async {
    await open(t, section: HallPackageSection.events);
    await press(t, 'Wedding');
    await press(t, 'Save changes');
    expect(repo.saved!['events'], ['conference']);
    expect(repo.saved!['slotOffers'], hasLength(1));
    expect(repo.saved!['slotOffers'][0]['discountAcPct'], 10);
    expect(repo.metadata, isNull);
  });
}
