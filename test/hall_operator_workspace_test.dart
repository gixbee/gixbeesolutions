import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/hall_owner/hall_operator_workspace.dart';
import 'package:gixbee/features/hall_owner/hall_operators_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import 'service_subscription_fixture.dart';

const _hall = '/businesses/venue/halls/first';

Future<void> _open(WidgetTester tester, Object Function(RequestOptions) respond,
    {HallOperatorsScreen? ownerScreen,
    Map<String, dynamic> assignment = const {}}) async {
  await tester.binding.setSurfaceSize(const Size(390, 1250));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    if (request.path == '/businesses/venue/service-subscription') {
      return handler.resolve(Response(
          requestOptions: request,
          data: servicePlanFixture('STARTER')..remove('expiresAt')));
    }
    if (request.path == '/businesses/my-operator-access') {
      return handler.resolve(Response(requestOptions: request, data: [
        {
          'businessId': 'venue',
          'hallId': 'first',
          'hallName': 'Main hall',
          'businessName': 'Venue',
          'role': 'HALL_OPERATOR',
          'status': 'ACTIVE',
          'verified': true,
          ...assignment,
        }
      ]));
    }
    final data = respond(request);
    if (data == 403) {
      handler.reject(DioException.badResponse(
        statusCode: 403,
        requestOptions: request,
        response: Response(
          requestOptions: request,
          statusCode: 403,
          data: {'message': 'Access revoked'},
        ),
      ));
    } else {
      handler.resolve(Response(requestOptions: request, data: data));
    }
  }));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(dio),
      if (ownerScreen != null)
        myBusinessesProvider
            .overrideWith((ref) async => [ownerScreen.business]),
    ],
    child: MaterialApp(
      home: ownerScreen ??
          const HallOperatorWorkspace(
            businessId: 'venue',
            businessName: 'Venue',
            hallId: 'first',
            hallName: 'Main hall',
          ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  for (final assignment in [
    {'verified': false},
    {'hallId': 'other'},
    {'status': 'REMOVED'},
  ]) {
    testWidgets('direct operator access denied for $assignment',
        (tester) async {
      final requests = <String>[];
      await _open(tester, (request) {
        requests.add(request.path);
        return 403;
      }, assignment: assignment);
      expect(find.text('Hall access unavailable'), findsOneWidget);
      expect(requests, isEmpty);
    });
  }

  testWidgets('owner adds and removes an operator for a single hall',
      (tester) async {
    var assigned = false;
    String? searched;
    await _open(tester, (request) {
      if (request.path == '/admin-user-list/search') {
        searched = request.queryParameters['q'] as String?;
        return [
          {'id': 'owner', 'name': 'Alex Owner'},
          {'id': 'staff', 'name': 'Alex Staff'},
        ];
      }
      if (request.method == 'DELETE') {
        expect(request.path, '$_hall/operators/staff');
        assigned = false;
        return {'ok': true};
      }
      expect(request.path, '$_hall/operators');
      if (request.method == 'POST') {
        expect(request.data, {'userId': 'staff'});
        assigned = true;
        return {'ok': true};
      }
      return [
        if (assigned) {'userId': 'staff', 'name': 'Alex Staff'}
      ];
    },
        ownerScreen: HallOperatorsScreen(
          business: Business(
              id: 'venue',
              name: 'Venue',
              type: 'SERVICE',
              serviceType: 'HALL',
              ownerId: 'owner',
              status: 'VERIFIED'),
          hallId: 'first',
        ));
    expect(find.text('Current operators'), findsOneWidget);
    expect(find.text('Add operator'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Alex');
    await tester.pumpAndSettle();
    expect(searched, 'Alex');
    expect(find.text('Alex Owner'), findsNothing);
    expect(find.text('Alex Staff'), findsOneWidget);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(assigned, isTrue);
    expect(find.text('Alex Staff'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove hall operator'));
    await tester.pumpAndSettle();
    expect(assigned, isFalse);
    expect(find.text('Alex Staff'), findsNothing);
  });

  testWidgets(
      'hall staff can only release hall-specific blocks and lose access on revocation',
      (tester) async {
    var revoked = false;
    final writes = <String>[];
    await _open(tester, (request) {
      if (request.method == 'POST') {
        writes.add(request.path);
        return {'released': true};
      }
      expect(request.path, '$_hall/calendar');
      if (revoked) return 403;
      return {
        'blocks': [
          {'id': 'all', 'hallId': null, 'reason': 'Maintenance'},
          if (writes.isEmpty)
            {'id': 'one', 'hallId': 'first', 'reason': 'Offline'},
        ],
        'reservations': [],
      };
    });

    expect(find.text('Main hall'), findsOneWidget);
    expect(find.byTooltip('Booking settings'), findsNothing);
    expect(find.byTooltip('Venue block managed by the owner'), findsOneWidget);
    expect(find.text('Release'), findsOneWidget);
    await tester.ensureVisible(find.text('Release'));
    await tester.tap(find.text('Release'));
    await tester.pumpAndSettle();
    expect(writes, ['/businesses/venue/blocks/one/release']);
    expect(find.text('Release'), findsNothing);

    revoked = true;
    await tester.tap(find.byTooltip('Refresh calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Assigned booking requests'), findsNothing);
    expect(find.text('Block a date range'), findsNothing);
  });

  testWidgets(
      'hall operator requests are scoped, read only and cleared when revoked',
      (tester) async {
    var revoked = false;
    await _open(tester, (request) {
      expect(request.method, 'GET');
      if (request.path == '$_hall/calendar') return {'blocks': []};
      if (request.path == '/businesses/venue/offline-bookings') {
        expect(request.queryParameters['hallId'], 'first');
        return [];
      }
      expect(request.path, '$_hall/enquiries');
      if (revoked) return 403;
      return [
        for (final hall in ['first', 'second'])
          {
            'id': 'request-$hall',
            'eventPlanId': 'plan-$hall',
            'businessId': 'venue',
            'assignedHallId': hall,
            'eventType': 'Event $hall',
            'startTime': '2027-02-15T10:00:00Z',
            'status': 'ASSIGNED',
          },
      ];
    });
    await tester.tap(find.text('Assigned booking requests'));
    await tester.pumpAndSettle();
    expect(find.text('Event first'), findsOneWidget);
    expect(find.text('Event second'), findsNothing);
    expect(find.text('View quote'), findsNothing);
    expect(find.text('Reassign hall'), findsNothing);
    expect(find.text('Accept Request'), findsNothing);

    revoked = true;
    await tester.tap(find.byTooltip('Refresh requests'));
    await tester.pumpAndSettle();
    expect(find.text('Event first'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
