import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/booking/book_services_split_screen.dart';
import 'package:gixbee/features/booking/instant_help_screen.dart';
import 'package:gixbee/features/events/catering_package_wizard_screen.dart';
import 'package:gixbee/features/home/active_booking_card.dart';
import 'package:gixbee/features/home/home_screen.dart';
import 'package:gixbee/features/home/home_sections.dart';
import 'package:gixbee/features/jobs/pro_skill_provider.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/location_service.dart';
import 'package:gixbee/theme.dart';
import 'pro_trade_fixtures.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(320, 660),
  double scale = 1.6,
  bool dark = false,
  int offers = 0,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      activeBookingProvider.overrideWith((_) async => null),
      currentUserProvider.overrideWith((_) async => null),
      currentAddressProvider
          .overrideWith((_) => 'Kavumbhagom, Thiruvalla, Kerala'),
      proTradesProvider.overrideWith((_) async => kProTrades.take(4).toList()),
      nearbyCountsProvider
          .overrideWith((_) async => {'Electrician': 4, 'Plumber': 0}),
      selectedLocationProvider
          .overrideWith((_) => (lat: 10.1, lng: 76.3, address: 'Town')),
      dealsProvider.overrideWith((_) => AsyncData((
            incomplete: false,
            items: List.generate(
                offers,
                (i) => DealEntry(
                      id: '$i',
                      title: 'Weekend catering special $i',
                      code: 'REVIEW',
                      discount: '25% off for groups of 20 or more',
                      description:
                          'Save on group bookings with this seasonal offer.',
                      lat: 10.1,
                      lng: 76.3,
                    )),
          ))),
    ],
    child: MaterialApp(
      theme: ThemeData(
          brightness: dark ? Brightness.dark : Brightness.light,
          extensions: [dark ? GxColors.dark : GxColors.light]),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            disableAnimations: true, textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: home,
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Home has one Instant Help entry and scales with large text',
      (tester) async {
    await _pump(tester, const HomeScreen());
    expect(find.text('Browse Instant Help'), findsOneWidget);
    expect(find.text('Instant Help'), findsNothing);
    expect(find.byTooltip('Open profile'), findsOneWidget);
    await tester.tap(find.text('Browse Instant Help'));
    await tester.pumpAndSettle();
    expect(find.byType(InstantHelpScreen), findsOneWidget);
    expect(find.text('~4 live nearby'), findsOneWidget);
    expect(find.text('No live pros nearby'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home shortcuts scroll through every section on a compact phone',
      (tester) async {
    await _pump(tester, const HomeScreen(), dark: true, scale: 1, offers: 48);
    for (final label in [
      'Rentals',
      'Gixbee for Business',
      '1 of 48',
      'Event Packages',
      'Popular Events',
      'Explore job openings'
    ]) {
      await tester.scrollUntilVisible(find.text(label), 180,
          scrollable: find.byType(Scrollable).first);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'A single offer uses full width and details are readable on a short screen',
      (tester) async {
    await _pump(tester,
        const Scaffold(body: SingleChildScrollView(child: DealsStrip())),
        size: const Size(320, 460), offers: 1);
    final title = find.text('Weekend catering special 0');
    expect(tester.getSize(title).width, greaterThan(180));
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(find.text('Offer details'), findsOneWidget);
    await tester.ensureVisible(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Offer details'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final name in ['Baptism', 'Memorial']) {
    testWidgets('$name remains selected when opened from Popular Events',
        (tester) async {
      await _pump(tester, const Scaffold(body: PopularEventsStrip()));
      await tester.ensureVisible(find.text(name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      final selected = tester
          .widgetList<ChoiceChip>(find.byType(ChoiceChip))
          .where((chip) => chip.selected)
          .single;
      expect((selected.label as Text).data, name);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Plan an Event offers direct hall search and grouped services',
      (tester) async {
    await _pump(tester, const BookServicesSplitScreen(),
        size: const Size(428, 900), scale: 1);
    expect(find.text('Plan an Event'), findsOneWidget);
    expect(find.text('Bookings'), findsOneWidget);
    expect(find.text('Find a hall').hitTestable(), findsOneWidget);
    expect(find.text('Review my event'), findsNothing);
    expect(tester.getTopLeft(find.text('Catering')).dy,
        tester.getTopLeft(find.text('Photography')).dy);
    expect(tester.getTopLeft(find.text('Decoration')).dy,
        tester.getTopLeft(find.text('Makeup & Beauty')).dy);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Service previews and the planner stay reachable on small phones',
      (tester) async {
    await _pump(tester, const BookServicesSplitScreen(), dark: true);
    expect(find.byTooltip('Bookings'), findsOneWidget);
    Future<void> open(String label) async {
      await tester.scrollUntilVisible(find.text(label), 160,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    for (final name in [
      'Catering',
      'Photography',
      'Decoration',
      'Makeup & Beauty',
      'Event equipment',
      'Event transport'
    ]) {
      await open(name);
      await tester.scrollUntilVisible(find.text('Services planned'), 140,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Services planned'), findsOneWidget, reason: name);
      await tester.tap(find.text('Back to event services'));
      await tester.pumpAndSettle();
      expect(find.text('Plan an Event'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: name);
    }
    await open('Plan multiple services');
    expect(find.text('Review my event'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Catering shortcut preselects the service and guest controls stay usable',
      (tester) async {
    await _pump(tester, const Scaffold(body: EventPackagesStrip()), dark: true);
    await tester.ensureVisible(find.text('Catering'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Catering'));
    await tester.pumpAndSettle();
    expect(find.byType(BookServicesSplitScreen), findsOneWidget);
    expect(find.text('Review event · 1 service selected'), findsOneWidget);
    await tester.scrollUntilVisible(find.byTooltip('More guests'), 240,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More guests'));
    await tester.pumpAndSettle();
    expect(find.text('150'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Catering editor fits all five steps with large text and a dark theme',
      (tester) async {
    const id = '22222222-2222-4222-8222-222222222222';
    await _pump(
        tester,
        CateringPackageWizardScreen(
          package: const {
            'name': 'Banquet',
            'category': 'Wedding & Related Functions',
            'packageLevel': 'Basic',
            'diet': 'veg',
            'serveStyle': 'buffet',
            'dishIds': [id],
            'rateMode': 'tiered',
            'discountPct': 10,
            'baseTiers': [
              {'minGuests': 1, 'maxGuests': 25, 'price': 500}
            ],
            'tiers': [
              {'minGuests': 1, 'maxGuests': 25, 'price': 450}
            ],
          },
          dishes: const [
            {
              'id': id,
              'kind': 'ITEM',
              'name': 'Lime Juice',
              'diet': 'veg',
              'category': 'g01',
              'active': true
            }
          ],
          onSave: (_) async => true,
        ),
        dark: true);
    final category =
        tester.widget<Text>(find.text('Wedding & Related Functions'));
    expect(category.maxLines, isNull);
    for (int step = 1; step <= 5; step++) {
      expect(find.text('Step $step of 5'), findsOneWidget);
      if (step == 2) {
        expect(
            find.text('Customer preview: Basic – Banquet', skipOffstage: false),
            findsOneWidget);
      }
      if (step == 3) {
        expect(find.text('1 Dish'), findsOneWidget);
        await tester.ensureVisible(find.text('Welcome Drinks'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull, reason: 'Step $step');
      if (step == 5) break;
      await tester.tap(find.text('Next →'));
      await tester.pumpAndSettle();
    }
    expect(find.text('Save Package'), findsOneWidget);
  });
}
