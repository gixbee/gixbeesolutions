import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/shared/models/user.dart';

void main() {
  testWidgets('Refresh should reload booking changes missed while offline',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    var calls = 0, inbox = 0;
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.path == '/bookings/my') {
        calls++;
        h.resolve(
            Response<List<dynamic>>(requestOptions: o, statusCode: 200, data: [
          {
            'id': 'booking',
            'customerId': 'customer',
            'skill': 'Wiring',
            'createdAt': '2026-12-15T09:00:00Z',
            'acceptedAt': '2026-12-15T09:01:00Z',
            'status': calls == 1 ? 'REQUESTED' : 'ACCEPTED'
          }
        ]));
      } else if (o.path == '/notifications/inbox') {
        inbox++;
        h.resolve(Response<List<dynamic>>(
            requestOptions: o, statusCode: 200, data: []));
      } else {
        throw StateError(o.path);
      }
    }));
    final container = ProviderContainer(overrides: [
      currentUserProvider
          .overrideWith((_) => User(id: 'customer', phone: 'test')),
      dioProvider.overrideWith((_) => dio),
    ]);
    addTearDown(container.dispose);
    await container.read(currentUserProvider.future);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: NotificationsScreen())));
    await tester.pumpAndSettle();
    expect(find.text('New Booking Request'), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('New Booking Request'), findsNothing);
    expect(inbox, 2);
    expect(find.text('Booking Accepted'), findsOneWidget);
  });
}
