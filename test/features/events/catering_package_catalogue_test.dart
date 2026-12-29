import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/catering_customer_flow_screen.dart';
import 'package:gixbee/features/events/catering_package_wizard_screen.dart';
import 'package:gixbee/features/events/event_service_catalogue_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import '../../service_subscription_fixture.dart';

void main() {
  final dishes = (jsonDecode(File('backend_rust/src/events/catering_menu.json')
          .readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();
  const custom = {
    'id': 'custom',
    'kind': 'ITEM',
    'category': 'g05',
    'name': 'House Curry',
    'diet': 'veg',
  };
  const lime = 'g01::juices::fresh-lime-juice';
  const chicken = 'g05::non-veg-curries::chicken-curry';

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label);
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
      'one owner curry still allows selection from all nine groups and one live preview',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/businesses/vendor/service-subscription') {
        return handler.resolve(Response(requestOptions: options,
            data: servicePlanFixture('FREE')));
      }
      expect(options.path, '/events/catalogues/vendor/CATERING');
      handler.resolve(Response(requestOptions: options, data: {
        'revision': 1,
        'packageDishes': dishes,
        'catalogue': {
          'items': [custom],
          'photos': <String>[]
        },
      }));
    }));
    await tester.pumpWidget(ProviderScope(
      overrides: [dioProvider.overrideWithValue(dio)],
      child: MaterialApp(
          home: EventServiceCatalogueScreen(
        business: Business(
            id: 'vendor',
            name: 'Catering',
            type: 'SERVICE',
            serviceType: 'CATERING',
            ownerId: 'owner',
            status: 'VERIFIED'),
        service: 'CATERING',
      )),
    ));
    await tester.pumpAndSettle();
    await tap(tester, 'Create Catering Package');
    await tap(tester, 'Next →');
    final name = find.byType(TextField).first;
    for (final value in ['yuh', ' basic ', 'yuh']) {
      await tester.enterText(name, value);
      await tester.pumpAndSettle();
      expect(find.textContaining('Customer preview:'), findsOneWidget);
      expect(
          find.text(value == 'yuh'
              ? 'Customer preview: Basic – yuh'
              : 'Customer preview: Basic'),
          findsOneWidget);
    }
    await tap(tester, 'Next →');
    for (final group in CateringMenuGroups.all.where((g) => g.id != 'other')) {
      final first = dishes.firstWhere((d) => d['category'] == group.id);
      await tap(tester, group.title);
      await tap(tester, first['name'] as String);
      await tap(tester, 'Apply (1)');
    }
    expect(find.text('9 Dishes'), findsOneWidget);
    final search = find.byType(TextField);
    await tester.enterText(search, 'House Curry');
    await tester.pumpAndSettle();
    expect(find.text('Welcome Drinks'), findsNothing);
    await tap(tester, 'Curries & Gravies');
    await tap(tester, 'House Curry');
    await tap(tester, 'Apply (1)');
    expect(find.text('10 Dishes'), findsOneWidget);
    await tester.enterText(search, 'missing dish');
    await tester.pumpAndSettle();
    expect(find.text('No matching dishes.'), findsOneWidget);
  });

  testWidgets(
      'edited package keeps shared selections, deduplicates dishes and drops meat on switching diet',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(440, 1150));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Map<String, dynamic>? saved;
    await tester.pumpWidget(ProviderScope(child: MaterialApp(
        home: CateringPackageWizardScreen(
      dishes: const [
        custom,
        {
          'id': 'lime',
          'kind': 'ITEM',
          'category': 'g01',
          'diet': 'veg',
          'name': 'Fresh Lime Juice'
        },
        {
          'id': 'draft',
          'kind': 'ITEM',
          'active': false,
          'name': 'Draft drink',
          'category': 'g01'
        },
      ],
      packageDishes: dishes,
      package: const {
        'name': 'Basic',
        'packageLevel': 'Basic',
        'diet': 'mixed',
        'dishIds': [lime, 'custom', chicken],
        'tiers': [
          {'minGuests': 1, 'maxGuests': 100, 'price': 400}
        ],
      },
      onSave: (value) async {
        saved = value;
        return false;
      },
    ))));
    await tap(tester, 'Next →');
    await tap(tester, 'Next →');
    expect(find.text('3 Dishes'), findsOneWidget);
    await tap(tester, 'Welcome Drinks');
    expect(find.text('32 available · 1 selected'), findsOneWidget);
    await tap(tester, 'Apply (1)');
    await tap(tester, '← Back');
    await tap(tester, '🟢 Vegetarian only');
    await tap(tester, 'Next →');
    expect(find.text('2 Dishes'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Chicken Curry');
    await tester.pumpAndSettle();
    expect(find.text('No matching dishes.'), findsOneWidget);
    await tap(tester, 'Next: Set Guest Count Pricing →');
    await tap(tester, 'Next →');
    expect(find.text('Basic – Basic'), findsNothing);
    await tap(tester, 'Save Package');
    expect(saved?['dishIds'], unorderedEquals([lime, 'custom']));
  });

  testWidgets('customers see both shared and individually priced dishes once',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(440, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: CateringCustomerItemDetailScreen(
      vendorName: 'Catering',
      item: const {
        'name': 'Basic',
        'kind': 'PACKAGE',
        'dishIds': [lime, 'custom'],
        'menuItems': ['Fresh Lime Juice', 'House Curry'],
        'tiers': [
          {'minGuests': 1, 'maxGuests': 100, 'price': 400}
        ],
      },
      allItems: const [custom],
      guests: 10,
      selected: false,
      selectedCount: 0,
      onToggle: () {},
      onPackageInterest: (_) {},
    )));
    await tap(tester, 'Welcome Drinks');
    await tap(tester, 'Curries & Gravies');
    expect(find.text('Fresh Lime Juice'), findsOneWidget);
    expect(find.text('House Curry'), findsOneWidget);
  });
}
