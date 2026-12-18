import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/booking/arrival_otp_screen.dart';
import 'package:gixbee/features/booking/waiting_for_worker_screen.dart';
import 'package:gixbee/repositories/booking_repository.dart';
import 'package:gixbee/repositories/booking_status_provider.dart';
import 'package:gixbee/services/alert_sound_service.dart';
import 'package:gixbee/services/socket_service.dart';
import 'package:gixbee/shared/models/worker.dart';

class _Bookings extends BookingRepository {
  _Bookings() : super(Dio());

  @override
  Future<Map<String, dynamic>?> getBookingById(String id) async => null;
}

class _Alerts extends Fake implements AlertSoundService {
  int accepted = 0;

  @override
  Future<void> playJobAccepted() async => accepted++;
}

void main() {
  late StreamController<Map<String, dynamic>> updates;
  late _Alerts alerts;

  Future<void> open(WidgetTester tester, Widget screen) async {
    await tester.binding.setSurfaceSize(const Size(420, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    updates = StreamController<Map<String, dynamic>>();
    addTearDown(updates.close);
    alerts = _Alerts();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        alertSoundServiceProvider.overrideWithValue(alerts),
        socketServiceProvider.overrideWithValue(SocketService()),
        bookingRepositoryProvider.overrideWithValue(_Bookings()),
        bookingStatusProvider('job').overrideWith((ref) => updates.stream),
      ],
      child: MaterialApp(home: screen),
    ));
  }

  Future<void> assign(WidgetTester tester, String id, String pin) async {
    updates.add({
      'status': 'ACCEPTED',
      'operatorId': id,
      'operatorName': 'Worker $id',
      'arrivalOtp': pin,
    });
    await tester.pump();
    await tester.pump();
  }

  testWidgets('an open confirmation follows the latest worker only once',
      (tester) async {
    await open(
      tester,
      WaitingForWorkerScreen(
        bookingId: 'job',
        skill: 'Plumbing',
        worker: Worker.forBooking(id: '1', name: 'Worker 1', title: 'Plumbing'),
      ),
    );
    await assign(tester, '1', '1111');
    expect(find.text('Worker 1'), findsOneWidget);
    await assign(tester, '2', '2222');
    await assign(tester, '2', '2222');
    expect(find.text('Worker 1'), findsNothing);
    expect(find.text('Worker 2'), findsOneWidget);
    expect(alerts.accepted, 2);
  });

  testWidgets('a visible arrival PIN is replaced and hidden on reassignment',
      (tester) async {
    await open(
      tester,
      const ArrivalOtpScreen(
        bookingId: 'job',
        workerName: 'Worker 1',
        arrivalOtp: '1111',
      ),
    );
    await tester.tap(find.text('TAP TO REVEAL'));
    await tester.pump();
    expect(find.text('1111'), findsOneWidget);
    await assign(tester, '2', '2222');
    expect(find.textContaining('Worker 2'), findsOneWidget);
    expect(find.text('1111'), findsNothing);
    expect(find.text('2222'), findsNothing);
    await tester.tap(find.text('TAP TO REVEAL'));
    await tester.pump();
    expect(find.text('2222'), findsOneWidget);
  });
}
