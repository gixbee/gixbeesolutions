import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/features/business/deleted_businesses_screen.dart';
import 'package:gixbee/features/events/event_service_catalogue_screen.dart';
import 'package:gixbee/features/events/event_service_browser.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/features/events/makeup_dashboard.dart';
import 'package:gixbee/features/events/makeup_hub.dart';
import 'package:gixbee/features/events/makeup_requests.dart';
import 'package:gixbee/features/events/makeup_service_wizard.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/repositories/events_repository.dart';
import 'package:gixbee/shared/models/business.dart';

Business _studio([String status = 'VERIFIED']) => Business(
    id: 'studio',
    name: 'Glow Beauty',
    type: 'SERVICE',
    status: status,
    ownerId: 'owner',
    eventServices: const ['MAKEUP'],
    address: 'Alamcode, Kerala');

const _url = '/events/catalogues/studio/MAKEUP';
const _requests = '/events/vendor/makeup/studio/requests';
const _service = <String, dynamic>{
  'kind': 'ITEM',
  'id': 'svc',
  'name': 'Haircut or trim',
  'audience': 'women',
  'categoryId': 'ind_w_haircut',
  'category': 'Haircut or trim',
  'makeupVersion': 1,
  'listPrice': 500,
  'price': 450,
  'discountPct': 10,
  'gstTreatment': 'Included',
  'active': false,
  'priceUnit': 'Per Person',
  'addon': false,
  'setupIncluded': 'Extra',
  'transport': 'Included',
  'photos': ['/uploads/1.jpg', '/uploads/2.jpg', '/uploads/3.jpg'],
};
const _package = <String, dynamic>{
  'id': 'pkg',
  'kind': 'PACKAGE',
  'level': 'Standard',
  'gender': 'female',
  'category': 'Wedding & Related',
  'packageCategory': 'wedding_related',
  'eventsCovered': ['bride_wedding'],
  'name': 'Bridal bundle',
  'price': 3500,
};
const _catalogue = <String, dynamic>{
  'items': [_package, _service],
  'photos': <String>[],
  'serviceAreaIds': ['district'],
};
const _response = <String, dynamic>{'revision': 4, 'catalogue': _catalogue};

Future<void> _show(
    WidgetTester tester, Widget screen, Object Function(RequestOptions) handler,
    {Business? business}) async {
  await tester.binding.setSurfaceSize(const Size(320, 480));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final dio = Dio();
  const city = CityEntry(
      id: 'tvm',
      name: 'Thiruvananthapuram',
      state: 'Kerala',
      lat: 8.5,
      lng: 76.9);
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, interceptor) {
    interceptor
        .resolve(Response(requestOptions: options, data: handler(options)));
  }));
  await tester.pumpWidget(ProviderScope(overrides: [
    myBusinessesProvider.overrideWith((_) async => [business ?? _studio()]),
    myOperatorAccessProvider.overrideWith((_) async => []),
    currentCityProvider.overrideWith((_) => city),
    citiesProvider.overrideWith((_) async => [city]),
    hasUnreadNotificationsProvider.overrideWith((_) async => false),
    eventsRepositoryProvider.overrideWithValue(EventsRepository(dio)),
    businessRepositoryProvider.overrideWithValue(BusinessRepository(dio)),
  ], child: MaterialApp(home: screen)));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'published makeup is discoverable by day and sends the chosen estimate to the request',
      (tester) async {
    final day = DateTime.now().add(const Duration(days: 5));
    final date = day.toIso8601String().split('T').first;
    final sent = <Map>[];
    final searches = <Map>[];
    await _show(
        tester,
        EventServiceBrowser(
            service: 'MAKEUP',
            eventType: 'Wedding',
            date: day,
            guests: 25), (o) {
      if (o.path == '/events' && o.method == 'POST') {
        sent.add(o.data as Map);
        return {'id': 'sent'};
      }
      expect(o.path, '/events/catalogues');
      searches.add(o.queryParameters);
      return [
        {'name': 'Glow Beauty', 'businessId': 'studio', 'catalogue': _catalogue}
      ];
    });
    expect(searches, isEmpty);
    await _tap(tester, 'Wedding & Related');
    await _tap(tester, 'Women');
    await _tap(tester, 'Bride — Wedding');
    await _tap(tester, 'Search Beauty Salons & Makeover Studios');
    expect(searches.single, {
      'day': date,
      'serviceType': 'MAKEUP',
      'cityId': 'tvm',
      'gender': 'female',
      'choice': 'PACKAGE',
      'packageCategory': 'wedding_related',
      'events': 'bride_wedding',
      'maxPrice': 150000,
      'limit': 21,
      'offset': 0,
    });
    await _tap(tester, 'Glow Beauty');
    expect(find.text('Haircut or trim'), findsNothing);
    await _tap(tester, 'View Packages');
    await tester.scrollUntilVisible(find.text('Bridal bundle'), 150,
        scrollable: find.byType(Scrollable).first);
    await _tap(tester, 'Bridal bundle');
    await _tap(tester, 'Initiate Interest');
    await _tap(tester, 'Send Interest');
    expect(find.text('View My Interests'), findsOneWidget);
    expect(sent.single['targetBusinessId'], 'studio');
    expect(sent.single['eventType'], 'Wedding');
    expect(sent.single['guestCount'], 25);
    expect(sent.single['cityId'], 'tvm');
    expect(sent.single['services'], ['MAKEUP']);
    expect(sent.single['clientRequestId'], isNotEmpty);
    expect(sent.single['serviceRequest'], {
      'day': date,
      'itemIds': ['pkg'],
      'expectedEstimate': 3500
    });
  });
  testWidgets('Manage on a verified makeup listing opens its own dashboard',
      (tester) async {
    await _show(
        tester,
        const BusinessUnitDashboard(),
        (o) => switch (o.path) {
              _url => {
                  'revision': 0,
                  'catalogue': {'items': [], 'photos': []}
                },
              _requests || '/businesses/deleted' => [],
              _ => throw StateError(o.path)
            });
    expect(find.text('Makeup & Beauty Service'), findsOneWidget);
    await _tap(tester, 'Manage');
    expect(find.byType(MakeupDashboard), findsOneWidget);
    await _tap(tester, 'Business profile');
    expect(find.text('Registered state'), findsNothing);
    expect(find.text('Glow Beauty'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Delete business'), 160,
        scrollable: find.byType(Scrollable).first);
    await _tap(tester, 'Delete business');
    await _tap(tester, 'Cancel');
    expect(find.text('Delete business?'), findsNothing);
  });
  testWidgets(
      'pending owners cannot reach catalogue, calendar or management APIs',
      (tester) async {
    final pending = _studio('PENDING');
    final calls = <String>[];
    await _show(tester, MakeupDashboard(business: pending), (options) {
      calls.add(options.path);
      return [];
    }, business: pending);
    expect(find.textContaining('verified Makeup'), findsOneWidget);
    expect(find.text('Calendar'), findsNothing);
    expect(calls, isEmpty);
  });
  testWidgets(
      'registered event service with no legacy subtype opens all actions and area summary',
      (tester) async {
    await _show(
        tester,
        MakeupDashboard(business: _studio()),
        (o) => switch (o.path) {
              _url => _response,
              '/hiring/locations/geography' => {
                  'states': [],
                  'districts': [
                    {
                      'id': 'district',
                      'name': 'Thiruvananthapuram',
                      'stateName': 'Kerala'
                    }
                  ]
                },
              _requests => [
                  {'id': 'plan'}
                ],
              '/businesses/deleted' => [],
              _ => throw StateError(o.path)
            });
    expect(find.text('Thiruvananthapuram'), findsOneWidget);
    for (final action in [
      'Packages & Services',
      'Calendar',
      'Photos & Gallery',
      'Booking Requests',
      'Operators',
      'Service plans',
      'Deleted business'
    ]) {
      expect(find.text(action), findsOneWidget);
    }
    await _tap(tester, 'Packages & Services');
    expect(find.text('Bridal bundle'), findsOneWidget);
    await _tap(tester, 'Basic');
    expect(find.text('Bridal bundle'), findsNothing);
    await _tap(tester, 'Clear filters');
    expect(find.text('Bridal bundle'), findsOneWidget);
  });
  testWidgets(
      'edit and publish a draft without losing packages, revisions, photos or service areas',
      (tester) async {
    final writes = <Map>[];
    await _show(tester, MakeupHub(business: _studio()), (o) {
      expect(o.path, _url);
      if (o.method == 'GET') return _response;
      writes.add(o.data as Map);
      return {'revision': 5, 'catalogue': o.data['catalogue']};
    });
    await _tap(tester, 'Individual Services');
    await _tap(tester, 'Edit');
    expect(find.text('500'), findsOneWidget);
    await _tap(tester, 'Preview');
    expect(find.text('Customer preview'), findsOneWidget);
    expect(find.text('₹450'), findsOneWidget);
    await _tap(tester, 'Continue');
    await _tap(tester, 'Publish service');
    expect(writes.single['revision'], 4);
    final saved = writes.single['catalogue'];
    expect(saved['serviceAreaIds'], ['district']);
    expect(saved['items'].first, _package);
    expect(
        saved['items'].last, {..._service, 'description': '', 'active': true});
    expect(find.text('Published'), findsOneWidget);
  });
  testWidgets(
      'change audience and service, apply suggested price, require three photos',
      (tester) async {
    await _show(
        tester,
        MakeupServiceWizard(
            onSave: (_) async => fail('incomplete service submitted')),
        (o) => throw StateError(o.path));
    await _tap(tester, 'Men');
    await tester.enterText(find.byType(TextField), 'beard trim');
    await tester.pumpAndSettle();
    await _tap(tester, 'Beard trim or shaping');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Preview');
    expect(find.textContaining('three sample photos'), findsOneWidget);
    expect(find.text('Service details'), findsOneWidget);
  });
  testWidgets('gallery-only save does not replace the owner’s booking defaults',
      (tester) async {
    Map? submitted;
    await _show(
        tester,
        EventServiceCatalogueScreen(
            business: _studio(), service: 'MAKEUP', galleryOnly: true), (o) {
      if (o.method == 'PUT') submitted = o.data;
      return _response;
    });
    await _tap(tester, 'Save catalogue');
    expect(submitted, _response);
  });
  testWidgets('operator must confirm decline and cannot enter owner quotes',
      (tester) async {
    final pending = <Map<String, dynamic>>[
      {
        'id': 'abc',
        'eventType': 'Wedding',
        'location': 'Kerala',
        'serviceRequest': {
          'kind': 'MAKEUP',
          'day': '2027-02-01',
          'customization': {'requirements': 'Bring a hair accessory'}
        },
      }
    ];
    await _show(tester, MakeupRequests(business: _studio(), isOperator: true),
        (o) {
      if (o.path == _requests) return pending;
      expect(o.path, '$_requests/abc/decline');
      expect(o.method, 'POST');
      pending.clear();
      return {'status': 'DECLINED'};
    });
    expect(find.text('Quotes and bookings'), findsNothing);
    expect(find.text('1 Feb 2027'), findsOneWidget);
    expect(find.text('Requirements: Bring a hair accessory'), findsOneWidget);
    await _tap(tester, 'Decline');
    expect(find.textContaining('on 1 Feb 2027?'), findsOneWidget);
    await _tap(tester, 'Cancel');
    expect(pending, hasLength(1));
    await _tap(tester, 'Decline');
    await _tap(tester, 'Decline');
    expect(find.text('No pending booking requests.'), findsOneWidget);
  });
  testWidgets(
      'recovery uses a real archived listing and refreshes after restore',
      (tester) async {
    var archived = true;
    await _show(tester, const DeletedBusinessesScreen(), (o) {
      if (o.path == '/businesses/deleted') {
        return [
          if (archived)
            {
              'id': 'studio',
              'name': 'Glow Beauty',
              'remainingDays': 9,
              'deletedAt': '2026-12-01T00:00:00Z'
            }
        ];
      }
      expect(o.path, '/businesses/studio/restore');
      expect(o.method, 'POST');
      archived = false;
      return {};
    });
    expect(find.text('9 days left to restore'), findsOneWidget);
    await _tap(tester, 'Restore');
    expect(find.text('No deleted businesses'), findsOneWidget);
  });
}
