import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/operator_rental_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';

const _base = '/businesses/rental-1/operator-rentals';

Future<void> _open(WidgetTester tester, Dio dio) async {
  await tester.binding.setSurfaceSize(const Size(320, 720));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [dioProvider.overrideWithValue(dio)],
    child: const MaterialApp(
      home: OperatorRentalScreen(
        businessId: 'rental-1',
        businessName: 'Equipment rentals',
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'rental staff page stock, change only listing visibility and read open requests',
      (tester) async {
    final calls = <RequestOptions>[];
    final dio = Dio();
    var listed = true;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      calls.add(request);
      final inventory = request.queryParameters['view'] == 'items';
      final first = request.queryParameters['offset'] == 0;
      if (request.method == 'PATCH') {
        listed = request.data['isAvailable'] as bool;
        return handler.resolve(Response(
          requestOptions: request,
          data: {'id': 'chair', 'isAvailable': listed},
        ));
      }
      handler.resolve(Response(requestOptions: request, data: {
        'hasMore': inventory && first,
        'previousOffset': 0,
        'items': [
          if (inventory)
            {
              'id': first ? 'chair' : 'desk',
              'name': first ? 'Office chair' : 'Standing desk',
              'quantity': 4,
              'isAvailable': listed,
            }
          else
            {
              'name': 'Desk lamp',
              'quantity': 2,
              'status': 'PENDING_OWNER_CONFIRMATION',
              'fulfillment': 'DELIVERY',
              'startTime': '2027-01-01T09:00:00Z',
              'endTime': '2027-01-01T17:00:00Z',
            }
        ],
      }));
    }));
    await _open(tester, dio);
    expect(calls.single.queryParameters, {'view': 'items', 'offset': 0});
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(calls[1].method, 'PATCH');
    expect(calls[1].path, '$_base/chair/availability');
    expect(calls[1].data, {'isAvailable': false});
    expect(find.textContaining('Hidden'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(calls.last.queryParameters['offset'], 1);
    expect(find.text('Standing desk'), findsOneWidget);
    await tester.tap(find.text('Previous'));
    await tester.pumpAndSettle();
    expect(find.text('Office chair'), findsOneWidget);
    await tester.tap(find.text('Requests'));
    await tester.pumpAndSettle();
    expect(calls.last.queryParameters, {'view': 'requests', 'offset': 0});
    expect(
        calls
            .where((call) => call.method == 'GET')
            .every((call) => call.path == _base),
        isTrue);
    expect(find.text('Desk lamp'), findsOneWidget);
    expect(find.textContaining('Awaiting owner confirmation'), findsOneWidget);
    expect(find.textContaining('Delivery'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('Confirm'), findsNothing);
    expect(find.text('Reject'), findsNothing);
  });

  testWidgets('revoked access clears rental inventory when reloading',
      (tester) async {
    final dio = Dio();
    var revoked = false;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      if (revoked) {
        return handler.reject(DioException(
          requestOptions: request,
          type: DioExceptionType.badResponse,
          response: Response(
              requestOptions: request,
              statusCode: 403,
              data: {'message': 'Access revoked'}),
        ));
      }
      handler.resolve(Response(requestOptions: request, data: {
        'hasMore': false,
        'items': [
          {'id': 'lamp', 'name': 'Lamp', 'quantity': 1, 'isAvailable': true}
        ],
      }));
    }));
    await _open(tester, dio);
    expect(find.text('Lamp'), findsOneWidget);
    revoked = true;
    await tester.tap(find.byTooltip('Refresh rentals'));
    await tester.pumpAndSettle();
    expect(find.text('Access revoked'), findsOneWidget);
    expect(find.text('Lamp'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
  });
}
