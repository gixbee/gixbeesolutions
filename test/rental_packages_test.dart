import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gixbee/features/rentals/rental_item_detail_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/shared/models/user.dart';
import 'package:gixbee/repositories/rentals_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/rentals/rental_packages.dart';
import 'package:gixbee/features/rentals/rental_package_editor.dart';
import 'package:gixbee/features/rentals/rental_templates.dart';

void main() {
  test('catalogue filters business track and looks up equipment aliases', () {
    expect(searchRentalTemplates('dzire', track: 'equipment'), isEmpty);
    expect(searchRentalTemplates('dzire', track: 'vehicle').single.group,
        'sedans');
    expect(
        searchRentalTemplates('dg', track: 'equipment')
            .any((t) => t.group == 'power_generators'),
        isTrue);
    expect(
        searchRentalTemplates('', group: 'event_furniture_pandal'), isNotEmpty);
  });

  test('legacy listings preserve the hourly and daily rate engine', () {
    final item = {'hourlyRate': 30, 'dailyRate': 200};
    final draft = RentalPackageDraft(item);
    expect(draft.legacy, isTrue);
    expect(draft.terms, isEmpty);
    expect(RentalPackages.fromItem(item).summary, contains('₹200/day'));
  });

  test('equipment quotes respect minimum billing and partial blocks', () {
    final d = RentalPackageDraft(null)
      ..pick(searchRentalTemplates('generator').first);
    d.rates.addAll({
      'hourly': '100',
      'half_day': '340',
      'full_day': '600',
      'per_unit_per_day': '35'
    });
    d.values.addAll(
        {'minBillingMode': 'min_hours', 'minHours': '3', 'fullDayHours': '8'});
    expect(d.validate(2), isNull);
    final p = RentalPackages.fromItem({'rentalTerms': d.terms});
    expect(p.quote('hourly', const Duration(hours: 2)), 300);
    expect(p.quote('half_day', const Duration(hours: 5)), 680);
    expect(p.quote('full_day', const Duration(hours: 9)), 1200);
    expect(p.quote('per_unit_per_day', const Duration(hours: 25)), 70);
    d.values['minBillingMode'] = 'min_half_day';
    expect(
        RentalPackages.fromItem({'rentalTerms': d.terms})
            .quote('hourly', const Duration(hours: 1)),
        340);
    d.rates.remove('half_day');
    expect(d.validate(2), isNotNull);
  });

  test(
      'vehicle charges round trip through edit and self-drive requires confirmation',
      () {
    final d = RentalPackageDraft(null)
      ..pick(searchRentalTemplates('dzire').single);
    expect(d.validate(2), isNotNull);
    d.rates['4h_40km'] = '1200';
    d.values.addAll({'driverBatta': '200', 'nightHaltRate': '300'});
    final item = {'rentalTerms': d.terms};
    final p = RentalPackages.fromItem(item);
    expect(p.quote('4h_40km', const Duration(hours: 4), nightHalt: true), 1700);
    expect(RentalPackageDraft(item).terms, d.terms);
    d.values['rentalMode'] = 'self_drive';
    expect(d.validate(2), isNotNull);
    d.values['blackPlateConfirmed'] = 'true';
    expect(d.validate(2), isNull);
    expect(d.terms['driverBatta'], 0);
  });

  test('stock follows concurrent bookings, turnaround and override boundaries',
      () {
    final day = DateTime.utc(2026, 12, 30);
    DateTime at(int h) => day.add(Duration(hours: h));
    final item = {
      'quantity': 3,
      'bufferMinutes': 30,
      'bookedRanges': [
        {
          'start': at(8).toIso8601String(),
          'end': at(9).toIso8601String(),
          'quantity': 1
        },
        {
          'start': at(10).toIso8601String(),
          'end': at(11).toIso8601String(),
          'quantity': 2
        },
        {
          'start': at(12).toIso8601String(),
          'end': at(15).toIso8601String(),
          'quantity': 3,
          'isOverride': true
        },
      ]
    };
    expect(availableRentalUnits(item, at(8), at(11)), 1);
    expect(availableRentalUnits(item, at(11), at(12)), 1);
    expect(
        availableRentalUnits(
            item, at(11).add(const Duration(minutes: 30)), at(12)),
        3);
    expect(availableRentalUnits(item, at(13), at(15)), 0);
  });

  testWidgets('preview reflects package, stock and refundable deposit',
      (tester) async {
    final d = RentalPackageDraft(null)
      ..pick(searchRentalTemplates('', group: 'event_furniture_pandal').first);
    d.rates['per_unit_per_day'] = '35';
    final p = RentalPackages.fromItem({'rentalTerms': d.terms});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: RentalQuotePreview(
                package: p, stock: 2, deposit: 50, minimum: 1))));
    expect(find.text('Pickup total ₹85'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add).last);
    await tester.pump();
    expect(find.text('Pickup total ₹170'), findsOneWidget);
  });
  testWidgets('vehicle catalogue to package editor to customer booking',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final d = RentalPackageDraft(null);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
                builder: (ctx, update) => SingleChildScrollView(
                        child: Column(children: [
                      FilledButton(
                          onPressed: () async {
                            final model = await chooseRentalTemplate(ctx,
                                track: 'vehicle');
                            if (model != null) update(() => d.pick(model));
                          },
                          child: const Text('Find vehicle')),
                      if (d.vehicle)
                        RentalPackageFields(
                            draft: d, step: 2, refresh: () => update(() {})),
                    ]))))));
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Find vehicle');
    await tester.enterText(find.byType(TextField), 'dzire');
    await tester.pumpAndSettle();
    await tap('Maruti Suzuki Dzire / Tour S');
    await tap('Self-drive');
    expect(d.validate(2), isNotNull);
    Future<void> enter(String key, String amount) async {
      final input = find.descendant(
          of: find.byKey(ValueKey(key)), matching: find.byType(TextFormField));
      await tester.ensureVisible(input);
      await tester.enterText(input, amount);
      await tester.pumpAndSettle();
    }

    await enter('4h_40km', '1200');
    expect(d.validate(2), contains('black-plate'));
    await tap('With driver');
    await enter('driverBatta', '200');
    await enter('nightHaltRate', '300');
    expect(d.validate(2), isNull);

    final item = {
      'id': 'car',
      'name': 'Dzire',
      'rentalTerms': d.terms,
      'quantity': 2,
      'depositPerUnit': 50
    };
    final dio = Dio();
    RequestOptions? submitted;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (req, handler) {
      if (req.method == 'POST') {
        submitted = req;
        handler.resolve(Response(requestOptions: req, data: {
          'status': 'PENDING_OWNER_CONFIRMATION',
          'id': 'request-1',
          'code': 'GX-123',
          'startTime': req.data['startTime'],
          'endTime': req.data['endTime'],
          'totalPrice': '1750.00',
        }));
      } else {
        handler.resolve(Response(
            requestOptions: req, data: req.path == '/rentals/car' ? item : []));
      }
    }));
    await tester.pumpWidget(ProviderScope(overrides: [
      currentUserProvider.overrideWith(
          (_) async => User(id: 'customer', name: 'Test', phone: '9000001234')),
      rentalsRepositoryProvider.overrideWithValue(RentalsRepository(dio))
    ], child: const MaterialApp(home: RentalItemDetailScreen(itemId: 'car'))));
    await tester.pumpAndSettle();
    await tap('Check availability & request');
    expect(find.textContaining('•••• 1234'), findsOneWidget);
    await tap('Outstation');
    await tap('Night halt · ₹300 per vehicle');
    final datePicker = find.byKey(const ValueKey('rental-start'));
    await tester.ensureVisible(datePicker);
    await tester.tap(datePicker);
    await tester.pumpAndSettle();
    await tap('Confirm date');
    await tap('Confirm time');
    expect(find.text('₹1,750'), findsOneWidget);
    await tap('Request booking');
    expect(find.text('Request GX-123'), findsOneWidget);
    expect(find.text('Pending owner confirmation'), findsOneWidget);
    expect(find.text('Find more rentals'), findsOneWidget);
    expect(find.text('View my requests'), findsOneWidget);
    expect(submitted?.path, '/rentals/car/reserve');
    final body = submitted!.data as Map;
    expect(body['pricingMode'], '4h_40km');
    expect(body['nightHalt'], true);
    expect(body['tripType'], 'outstation');
    expect(
        DateTime.parse(body['endTime'])
            .difference(DateTime.parse(body['startTime'])),
        const Duration(hours: 4));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
