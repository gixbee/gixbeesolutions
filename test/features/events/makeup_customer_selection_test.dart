import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/makeup_customer_model.dart';
import 'package:gixbee/features/events/makeup_customer_selection.dart';
import 'package:gixbee/repositories/cities_repository.dart';
import 'package:gixbee/repositories/events_repository.dart';

const _city =
    CityEntry(id: 'city', name: 'Kochi', state: 'Kerala', lat: 10, lng: 76);
final _today = makeupToday();
final _day = DateTime(_today.year, _today.month + 1, 8);
const _package = {
  'id': 'bridal',
  'name': 'Bridal glow',
  'kind': 'PACKAGE',
  'level': 'Premium',
  'packageCategory': 'wedding_related',
  'gender': 'female',
  'eventsCovered': ['bride_wedding', 'bride_reception'],
  'includedServiceIds': ['mk_hd_bridal'],
  'customServices': [
    {'categoryId': 'hair_styling', 'label': 'Jasmine braid'}
  ],
  'extraAddons': [
    {'label': 'Trial session', 'price': 250}
  ],
  'addonFlags': ['home_visit_travel_extra'],
  'price': 9000,
  'listPrice': 10000,
  'discountPct': 10,
  'gstTreatment': 'Additional',
};
const _cut = {
  'id': 'cut',
  'categoryId': 'ind_w_haircut',
  'name': 'Haircut or trim',
  'kind': 'ITEM',
  'audience': 'women',
  'price': 400,
  'listPrice': 500,
  'discountPct': 20,
  'gstTreatment': 'Included',
};
const _beard = {
  'id': 'beard',
  'categoryId': 'ind_m_beard',
  'name': 'Beard trim or shaping',
  'kind': 'ITEM',
  'audience': 'men',
  'price': 150,
  'gstTreatment': 'Not Applicable',
};

Map<String, dynamic> _studio(List<Map> items) => {
      'name': 'Rose Studio',
      'businessId': 'salon',
      'catalogue': {'items': items},
    };

Future<void> _tap(WidgetTester tester, String label) async {
  final finder = find.text(label).last;
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<List<RequestOptions>> _open(
  WidgetTester tester, {
  bool individual = false,
  bool failOnce = false,
  Size size = const Size(390, 860),
  double scale = 1,
}) async {
  final requests = <RequestOptions>[];
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (req, handler) {
    requests.add(req);
    if (failOnce) {
      failOnce = false;
      handler.reject(DioException(requestOptions: req));
      return;
    }
    handler.resolve(Response(
        requestOptions: req,
        data: req.method == 'POST'
            ? {'id': 'interest'}
            : req.queryParameters['day'].toString().endsWith('-09')
                ? []
                : [
                    _studio([
                      {..._cut, 'price': 500, 'discountPct': 0}
                    ]),
                  ]));
  }));
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      eventsRepositoryProvider.overrideWithValue(EventsRepository(dio))
    ],
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: MakeupCustomerSelectionScreen(
        studio: MakeupStudio(_studio([
          _package,
          {
            ..._package,
            'id': 'partial',
            'name': 'Wedding only',
            'eventsCovered': ['bride_wedding']
          },
          {
            ..._package,
            'id': 'beauty',
            'name': 'Salon special',
            'packageCategory': 'beauty_grooming',
            'eventsCovered': [],
            'level': 'Basic'
          },
          {..._cut, 'id': 'other', 'price': 500, 'discountPct': 0},
          _cut,
          _beard,
        ])),
        query: MakeupSearch(
            city: _city,
            day: _day,
            gender: 'female',
            individual: individual,
            category: individual ? '' : 'wedding_related',
            events: individual ? [] : ['bride_wedding', 'bride_reception'],
            serviceIds: individual ? ['ind_w_haircut'] : []),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return requests;
}

void main() {
  testWidgets(
      'package filters, inclusions, pricing and custom interest use published items',
      (tester) async {
    final requests = await _open(tester);
    expect(find.text('Wedding only'), findsNothing);
    await _tap(tester, 'Basic');
    expect(find.text('Bridal glow'), findsNothing);
    await _tap(tester, 'Beauty & Grooming');
    expect(find.text('Salon special'), findsOneWidget);
    await _tap(tester, 'All');
    await tester.tap(find.text('Wedding & Related').first);
    await tester.pumpAndSettle();
    await _tap(tester, 'Bridal glow');
    for (final label in [
      '₹10,000',
      '₹9,000',
      '−10%',
      'GST additional (as applicable)',
      'Included in package (2)',
      '• HD bridal makeup',
      '• Jasmine braid',
      'Optional add-ons (1)',
      '• Trial session — ₹250',
      '• Venue travel charges extra'
    ]) {
      await tester.scrollUntilVisible(find.text(label), 220,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await _tap(tester, 'Customise Requirement');
    await _tap(tester, 'Send Interest');
    expect(requests, isEmpty);
    expect(find.text('Type your custom requirements'), findsWidgets);
    await tester.enterText(
        find.byType(TextFormField), '  Add a trial session  ');
    await _tap(tester, 'Send Interest');
    expect(requests.single.path, '/events');
    final payload = requests.single.data;
    expect(payload['targetBusinessId'], 'salon');
    expect(payload['services'], ['MAKEUP']);
    expect(payload['cityId'], 'city');
    expect(payload['location'], _city.displayName);
    expect(payload['notes'], '');
    expect(payload['serviceRequest'], {
      'day': _day.toIso8601String().substring(0, 10),
      'itemIds': ['bridal'],
      'expectedEstimate': 9000,
      'customization': {'requirements': 'Add a trial session'},
    });
    expect(find.text('View Interest Details'), findsOneWidget);
    expect(find.text('View My Interests'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
  });

  testWidgets(
      'direct package interest retries with the same request key and no custom note',
      (tester) async {
    final requests = await _open(tester, failOnce: true);
    await _tap(tester, 'Bridal glow');
    await _tap(tester, 'Initiate Interest');
    expect(find.byType(TextFormField), findsNothing);
    await _tap(tester, 'Send Interest');
    expect(requests, hasLength(1));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await _tap(tester, 'Send Interest');
    expect(requests, hasLength(2));
    expect(requests.first.data, requests.last.data);
    expect(requests.first.data['clientRequestId'], isNotEmpty);
    expect(
        requests.last.data['serviceRequest'], isNot(contains('customization')));
    expect(find.text('Interest sent. The studio will contact you on Gixbee.'),
        findsOneWidget);
  });

  testWidgets(
      'service choices persist across tabs and audiences with one rate per category',
      (tester) async {
    final requests = await _open(tester, individual: true);
    expect(find.text('1 selected · ₹400'), findsOneWidget);
    await tester.tap(find.byTooltip('Add Haircut or trim'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected · ₹500'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove Haircut or trim'));
    await tester.pumpAndSettle();
    expect(find.text('Continue'), findsNothing);
    await tester.tap(find.byTooltip('Add Haircut or trim').last);
    await tester.pumpAndSettle();
    await _tap(tester, 'Packages');
    await _tap(tester, 'Individual Services · 1 selected');
    await _tap(tester, 'Men');
    await _tap(tester, 'Beard trim or shaping');
    expect(find.text('Customise Requirement'), findsNothing);
    await _tap(tester, 'Add and send interest');
    expect(find.text('₹550'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('2 selected · ₹550'), findsOneWidget);
    await _tap(tester, 'Continue');
    await tester.enterText(find.byType(TextFormField), 'At the venue');
    await _tap(tester, 'Send Interest');
    expect(requests.single.data['serviceRequest']['itemIds'], ['cut', 'beard']);
    expect(requests.single.data['serviceRequest']['expectedEstimate'], 550);
    expect(requests.single.data['notes'], 'At the venue');
  });

  testWidgets(
      'changing date retains the previous date on unavailability and refreshes the total',
      (tester) async {
    final requests = await _open(tester, individual: true);
    for (final day in [9, 10]) {
      await _tap(tester, 'Change date');
      await _tap(tester, '$day');
      await _tap(tester, 'Confirm date');
      expect(requests.last.queryParameters['vendorId'], 'salon');
      expect(requests.last.queryParameters['day'],
          _day.copyWith(day: day).toIso8601String().substring(0, 10));
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      if (day == 9) {
        expect(find.text(makeupDate(_day)), findsOneWidget);
        expect(find.text('1 selected · ₹400'), findsOneWidget);
      }
    }
    expect(find.text(makeupDate(_day.copyWith(day: 10))), findsOneWidget);
    expect(find.text('1 selected · ₹500'), findsOneWidget);
    await _tap(tester, 'Continue');
    await _tap(tester, 'Send Interest');
    expect(requests.last.data['serviceRequest']['expectedEstimate'], 500);
    expect(requests.last.data['serviceRequest']['day'],
        requests[1].queryParameters['day']);
  });

  testWidgets('menu, service and review remain usable on a small phone',
      (tester) async {
    final requests = await _open(tester,
        individual: true, size: const Size(320, 480), scale: 1.3);
    expect(tester.takeException(), isNull);
    expect(find.text('Continue').hitTestable(), findsOneWidget);
    await _tap(tester, 'Continue');
    expect(tester.takeException(), isNull);
    await _tap(tester, 'Send Interest');
    expect(requests.single.data['serviceRequest']['itemIds'], ['cut']);
    expect(tester.takeException(), isNull);
  });
}
