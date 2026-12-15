import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/hire_employee_screen.dart';
import 'package:gixbee/features/jobs/hiring_catalog.dart';
import 'package:gixbee/features/jobs/hiring_master_picker.dart';
import 'package:gixbee/features/jobs/seeker_profile_wizard.dart';
import 'package:gixbee/providers/hiring_catalogue_provider.dart';
import 'package:gixbee/repositories/matching_repository.dart';

class _Positions extends MatchingRepository {
  _Positions(super.dio);

  @override
  Future<Map<String, dynamic>> hiringCreditBalance() async => {};

  @override
  Future<Map<String, dynamic>> hiringCatalogue() async => {
        'sectors': [
          {'id': 'electrical', 'label': 'Electrical'}
        ],
      };

  @override
  Future<Map<String, dynamic>> jobMatchingDetails() async => {'ready': true};

  @override
  Future<Map<String, dynamic>> hiringPosition(String id) async =>
      {'id': id, 'label': 'Electrical Engineer'};
}

void main() {
  testWidgets('hiring keeps sector and position choices readable at large text',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const sector = 'Electrical installation & maintenance';
    const position = 'Control & Automation Engineer';
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      handler.resolve(Response(requestOptions: options, data: {
        'items': [
          {'id': 'plc', 'label': position, 'subtitle': 'PLC'},
        ],
      }));
    }));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        matchingRepositoryProvider.overrideWithValue(_Positions(dio)),
        hiringCatalogProvider.overrideWith((_) async => HiringCatalog.fallback),
        hiringCatalogueSnapshotProvider.overrideWith((_) async => {
              'employmentTypes': [
                {'code': 'FT', 'label': 'Full time'}
              ],
              'sectors': [
                {'id': 'electrical', 'label': sector}
              ],
            }),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: const HireEmployeeScreen(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byTooltip('My requests'), findsOneWidget);
    await tester.ensureVisible(find.text('Full time'));
    await tester.tap(find.text('Full time'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(sector));
    expect(
        tester
            .renderObject<RenderParagraph>(find.text(sector))
            .didExceedMaxLines,
        isFalse);
    await tester.tap(find.text(sector));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    final item = find.text(position);
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<HiringPositionSearch>(find.byType(HiringPositionSearch))
            .selectedId,
        'plc');
  });

  testWidgets(
      'Find a Job shows the flat hiring catalogue in API order and pages past 100',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final rows = [
      {'id': 'cctv', 'label': 'CCTV/ELV Technician', 'subtitle': 'CCTV'},
      {
        'id': 'plc',
        'label': 'Control & Automation Engineer',
        'subtitle': 'PLC'
      },
      {
        'id': 'electrician',
        'label': 'Electrical Engineer',
        'subtitle': 'Design and projects'
      },
      for (var i = 4; i <= 101; i++) {'id': 'role-$i', 'label': 'Position $i'},
    ];
    final dio = Dio();
    final offsets = <int>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      expect(options.path, '/hiring/catalogue/positions');
      final params = options.queryParameters;
      expect(params['sectorId'], 'electrical');
      final offset = (params['offset'] ?? 0) as int;
      offsets.add(offset);
      final limit = params['limit'] as int;
      expect(limit, lessThanOrEqualTo(100));
      handler.resolve(Response(requestOptions: options, data: {
        'items': rows.skip(offset).take(limit).toList(),
      }));
    }));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        matchingRepositoryProvider.overrideWithValue(_Positions(dio))
      ],
      child: const MaterialApp(
          home: SeekerProfileWizard(existing: {
        'id': 'profile',
        'sectorId': 'electrical',
        'employmentType': 'FULL_TIME',
      })),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(HiringPositionSearch), findsOneWidget);
    expect(find.text('Browse job categories'), findsNothing);
    expect(find.text('CCTV'), findsOneWidget);
    expect(find.text('PLC'), findsOneWidget);
    expect(find.text('Design and projects'), findsOneWidget);
    expect(
        tester.getTopLeft(find.text('CCTV/ELV Technician')).dy,
        lessThan(
            tester.getTopLeft(find.text('Control & Automation Engineer')).dy));
    expect(find.text('Position 9'), findsNothing);
    for (var i = 0; i < 4; i++) {
      final more = find.text('Show more positions');
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
    }
    expect(offsets, [0, 8, 38, 68, 98]);
    expect(find.text('Position 101'), findsOneWidget);
    expect(find.text('Show more positions'), findsNothing);
    final role = find.text('Electrical Engineer');
    await tester.ensureVisible(role);
    await tester.pumpAndSettle();
    await tester.tap(role);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<HiringPositionSearch>(find.byType(HiringPositionSearch))
            .selectedId,
        'electrician');
  });

  testWidgets('clearing search and changing sectors discard late positions',
      (tester) async {
    final dio = Dio();
    final pending =
        <({RequestOptions options, RequestInterceptorHandler handler})>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      pending.add((options: options, handler: handler));
    }));
    final repo = _Positions(dio);
    Widget picker(String sector) => ProviderScope(
          overrides: [matchingRepositoryProvider.overrideWithValue(repo)],
          child: MaterialApp(
              home: Scaffold(
                  body: HiringPositionSearch(
            sectorId: sector,
            onPick: (_) {},
          ))),
        );
    Future<void> respond(int i, String label) async {
      final req = pending[i];
      req.handler.resolve(Response(requestOptions: req.options, data: {
        'items': [
          {'id': label, 'label': label}
        ],
      }));
      await tester.pump();
    }

    await tester.pumpWidget(picker('electrical'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'tech');
    await tester.pump(const Duration(milliseconds: 350));
    expect(pending[1].options.queryParameters['q'], 'tech');
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await respond(2, 'Electrician');
    await respond(1, 'Technician');
    await respond(0, 'Old position');
    await tester.pumpAndSettle();
    expect(find.text('Electrician'), findsOneWidget);
    expect(find.text('Technician'), findsNothing);
    expect(find.text('Old position'), findsNothing);
    await tester.enterText(find.byType(TextField), 'wiring');
    await tester.pumpWidget(picker('food'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(pending, hasLength(4));
    expect(pending.last.options.queryParameters['sectorId'], 'food');
    await respond(3, 'Chef');
    await tester.pumpAndSettle();
    expect(find.text('Chef'), findsOneWidget);
    expect(find.text('Electrician'), findsNothing);
  });
}
