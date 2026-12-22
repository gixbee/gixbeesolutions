import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/events/decoration_catalog.dart';
import 'package:gixbee/features/events/decoration_hub.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';

Business _shop(String status) => Business(
      id: 'decor',
      ownerId: 'owner',
      type: 'SERVICE',
      serviceType: 'DECORATION',
      name: 'Petals',
      status: status,
    );

Widget _host(Dio dio, String status) => ProviderScope(overrides: [
      dioProvider.overrideWithValue(dio),
      myBusinessesProvider.overrideWith((ref) => [_shop(status)]),
      myOperatorAccessProvider.overrideWith((ref) async => []),
      hasUnreadNotificationsProvider.overrideWith((ref) async => false),
    ], child: const MaterialApp(home: BusinessUnitDashboard()));

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test('service master and function-specific components stay distinct', () {
    final serviceIds = DecorationCatalog.services.map((item) => item.id);
    expect(
        serviceIds, ['w06', 'o01', 'w01', 'w03', 'o03', 'w04', 'w11', 'w08']);
    Iterable<String> ids(String community, [String occasion = '']) =>
        DecorationCatalog.modulesFor(
          packageCategory: community.isEmpty ? 'other' : 'wedding',
          community: community,
          otherFunctionType: occasion,
        ).map((m) => m.id);
    expect(ids('Hindu'), containsAll(['h01', 'w05']));
    expect(ids('Christian'), contains('c05'));
    expect(ids('Christian'), isNot(contains('w05')));
    expect(ids('Muslim'), contains('m01'));
    expect(ids('Muslim'), isNot(contains('h01')));
    expect(ids('', 'birthday'), containsAll(['o01', 'o03']));
    expect(ids('', 'baptism'), isNot(contains('o03')));
    expect(ids('', 'corporate'), contains('o05'));
    expect(ids('', 'corporate'), isNot(contains('o01')));
  });

  testWidgets('pending business cannot use decoration management',
      (tester) async {
    await tester.pumpWidget(_host(Dio(), 'PENDING'));
    await tester.pumpAndSettle();
    expect(find.text('Manage'), findsNothing);
    expect(
        find.textContaining('after your business is verified'), findsOneWidget);
  });

  testWidgets(
      'manage opens catalogue and saves only the confirmed deletion with coverage and revision',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(375, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio();
    final writes = <Map>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/cities') {
        return handler.resolve(Response(requestOptions: options, data: []));
      }
      if (options.path != '/events/catalogues/decor/DECORATION') {
        return handler.reject(DioException(requestOptions: options));
      }
      if (options.method == 'PUT') writes.add(options.data as Map);
      final catalogue = writes.isEmpty
          ? {
              'items': [
                {
                  'id': '1',
                  'kind': 'ITEM',
                  'name': 'Flowers',
                  'price': 200,
                  'active': true
                },
                {
                  'id': '2',
                  'kind': 'PACKAGE',
                  'name': 'Garden wedding',
                  'price': 2000,
                  'active': true,
                  'level': 'Basic',
                  'packageCategory': 'wedding',
                  'community': 'Hindu'
                },
              ],
              'photos': [],
              'serviceCityIds': ['city'],
              'serviceAreaIds': ['area'],
            }
          : writes.last['catalogue'];
      return handler.resolve(Response(
          requestOptions: options,
          data: {'revision': 7 + writes.length, 'catalogue': catalogue}));
    }));
    await tester.pumpWidget(_host(dio, 'VERIFIED'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Manage');
    expect(find.text('Decoration dashboard'), findsOneWidget);
    await _tap(tester, 'Packages & Services');
    expect(find.text('Garden wedding'), findsOneWidget);
    await _tap(tester, 'Premium');
    expect(find.text('Garden wedding'), findsNothing);
    await _tap(tester, 'Premium');
    await _tap(tester, 'Delete');
    await _tap(tester, 'Cancel');
    expect(writes, isEmpty);
    await _tap(tester, 'Delete');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(writes.single['revision'], 7);
    final saved = writes.single['catalogue'] as Map;
    expect(saved['serviceCityIds'], ['city']);
    expect(saved['serviceAreaIds'], ['area']);
    expect((saved['items'] as List).single['id'], '1');
    await tester.scrollUntilVisible(find.text('No packages yet'), -250,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('No packages yet'), findsOneWidget);
    await _tap(tester, 'Individual Services (1)');
    expect(find.text('Flowers'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow listing filters keep the original index when editing',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    int? selected;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListView(padding: const EdgeInsets.all(16), children: [
      DecorationHub(
          items: const [
            {'kind': 'PACKAGE', 'name': 'Old'},
            {
              'kind': 'PACKAGE',
              'name': 'New',
              'active': false,
              'price': 23000,
              'category': 'Wedding & Related Functions',
              'packageCategory': 'wedding',
              'level': 'Premium'
            },
          ],
          onEdit: (index) => selected = index,
          onDelete: (_) {},
          onCreate: (_) {}),
    ]))));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Draft'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Edit');
    expect(selected, 1);
    expect(tester.takeException(), isNull);
  });
}
