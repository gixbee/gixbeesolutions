import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/operator_destinations.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';

const _service = <String, dynamic>{
  'businessId': 'venue',
  'businessName': 'Test venue',
  'businessType': 'SERVICE',
  'role': 'OPERATOR',
  'status': 'ACTIVE',
  'verified': true,
  'canManageSchedule': true,
};

Map<String, dynamic> _hall(String id) => {
      ..._service,
      'role': 'HALL_OPERATOR',
      'hallId': id,
      'hallName': 'Hall $id',
    };

Future<List<String>> _open(
    WidgetTester tester, List<Map<String, dynamic>> grants,
    {required bool bookings}) async {
  final paths = <String>[];
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    paths.add(request.path);
    final Object data = switch (request.path) {
      '/businesses/venue/operator-schedule' => {
          'canManageSchedule': true,
          'bookings': [
            {
              'title': 'Reception',
              'startAt': '2027-06-10T11:00:00Z',
              'endAt': '2027-06-10T12:00:00Z',
            }
          ],
          'offlineDays': [],
          'releasableDays': [],
        },
      '/businesses/venue/halls/b/calendar' => {'blocks': []},
      '/businesses/venue/halls/b/enquiries' => [],
      _ => throw StateError('Unexpected path ${request.path}'),
    };
    handler.resolve(Response(requestOptions: request, data: data));
  }));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(dio),
      myOperatorAccessProvider.overrideWith((ref) async => [...grants]),
    ],
    child: MaterialApp(home: operatorDestination(grants, bookings: bookings)!),
  ));
  await tester.pumpAndSettle();
  return paths;
}

void main() {
  test(
      'only verified, active schedule or assigned hall grants allow navigation',
      () {
    final grants = [
      {..._service, 'status': 'INVITED'},
      {..._service, 'status': 'REMOVED'},
      {..._service, 'verified': false},
      {..._service, 'canManageSchedule': false, 'canRedeem': true},
      {..._service, 'role': 'HALL_OPERATOR'},
    ];
    for (final bookings in [false, true]) {
      expect(operatorDestination(grants, bookings: bookings), isNull);
    }
  });

  testWidgets('Bookings goes directly to the list and omits calendar controls',
      (tester) async {
    final requests = await _open(tester, [_service], bookings: true);
    expect(requests, ['/businesses/venue/operator-schedule']);
    expect(find.text('Gixbee bookings'), findsOneWidget);
    expect(find.text('Reception'), findsOneWidget);
    expect(find.text('Block a day'), findsNothing);
  });

  testWidgets(
      'Calendar drops edit controls on a role change and closes on revocation',
      (tester) async {
    final grants = [_service];
    await _open(tester, grants, bookings: false);
    final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
        listen: false);
    expect(find.text('Block a day'), findsOneWidget);
    grants[0] = {
      ..._service,
      'role': 'TRAINER',
      'canManageSchedule': false,
      'canViewSchedule': true,
    };
    container.invalidate(myOperatorAccessProvider);
    await tester.pumpAndSettle();
    expect(find.text('Block a day'), findsNothing);
    expect(find.text('View only'), findsOneWidget);
    grants.clear();
    container.invalidate(myOperatorAccessProvider);
    await tester.pumpAndSettle();
    expect(find.text('Operator access unavailable'), findsOneWidget);
    expect(find.text('Reception'), findsNothing);
  });

  for (final bookings in [false, true]) {
    final endpoint = bookings ? 'enquiries' : 'calendar';
    testWidgets('multiple halls use only the chosen hall’s $endpoint',
        (tester) async {
      final requests = await _open(
          tester,
          [
            _hall('a'),
            _hall('a'),
            _hall('b'),
            {..._hall('c'), 'status': 'REMOVED'},
          ],
          bookings: bookings);
      expect(requests, isEmpty);
      expect(find.text('Hall a'), findsOneWidget);
      expect(find.text('Hall c'), findsNothing);
      await tester.tap(find.text('Hall b'));
      await tester.pumpAndSettle();
      expect(requests, ['/businesses/venue/halls/b/$endpoint']);
      expect(find.text(bookings ? 'Hall booking requests' : 'Hall calendar'),
          findsOneWidget);
      expect(find.byTooltip('Booking settings'), findsNothing);
      expect(find.text('Accept Request'), findsNothing);
    });
  }
}
