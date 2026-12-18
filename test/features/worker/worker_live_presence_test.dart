import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:gixbee/features/worker/worker_live_presence.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/booking_repository.dart';
import 'package:gixbee/repositories/booking_status_provider.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/location_service.dart';
import 'package:gixbee/services/socket_service.dart';
import 'package:gixbee/shared/models/user.dart';

class _Socket extends SocketService {
  final started = <String>[];
  final jobs = <String>[];
  final left = <String?>[];
  int stops = 0;

  @override
  void connect(String token) {}

  @override
  void startLocationStream(String userId, String jobId) => jobs.add(jobId);

  @override
  void leaveJobRoom([String? jobId]) => left.add(jobId);

  @override
  void joinUserRoom(String userId) {}

  @override
  void startLivePresenceStream(String userId) => started.add(userId);

  @override
  void stopLocationStream() {
    stops++;
  }
}

class _Location implements LocationService {
  final fixes = <Completer<Position?>>[];

  @override
  Future<Position?> getCurrentPosition({bool fallbackToLastKnown = false}) {
    final fix = Completer<Position?>();
    fixes.add(fix);
    return fix.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Workers extends WorkerRepository {
  _Workers() : super(Dio());

  final sent = <double>[];

  @override
  Future<void> updateMyLocation(
      {required double lat, required double lng}) async {
    sent.add(lat);
  }
}

class _Bookings extends BookingRepository {
  _Bookings() : super(Dio());

  int? failure;

  @override
  Future<Map<String, dynamic>> pollBookingStatus(String bookingId) async {
    if (failure != null) {
      final request = RequestOptions(path: '/bookings/$bookingId/status');
      throw DioException(
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: failure),
      );
    }
    return {'id': bookingId, 'status': 'ACCEPTED', 'operatorId': 'worker'};
  }
}

Position _position(double latitude) => Position(
      latitude: latitude,
      longitude: 76.9,
      timestamp: DateTime(2026),
      accuracy: 1,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

void main() {
  final worker = User(id: 'worker', phone: '+910000000000');

  for (final denied in [403, 404]) {
    testWidgets('only revoked access ($denied) drops job GPS on reassignment',
        (tester) async {
      final socket = _Socket();
      final bookings = _Bookings();
      final container = ProviderContainer(overrides: [
        socketServiceProvider.overrideWithValue(socket),
        locationServiceProvider.overrideWithValue(_Location()),
        bookingRepositoryProvider.overrideWithValue(bookings),
      ]);
      final status = bookingStatusProvider('job');
      container.listen(status, (_, __) {});
      final presence = container.read(workerLivePresenceProvider);
      presence.startJob(worker.id, 'job');
      await tester.pump();
      final nudge = container.read(bookingStatusNudgeProvider);
      bookings.failure = 500;
      nudge.poke('job');
      await tester.pump();
      expect(socket.left, isEmpty);
      expect(container.read(status).value?['status'], 'ACCEPTED');
      bookings.failure = denied;
      nudge.poke('job');
      await tester.pump();
      expect(socket.left, ['job']);
      expect(container.read(status).value?['accessRevoked'], true);
      // A later assignment can restore the view only after a successful poll.
      bookings.failure = null;
      nudge.poke('job');
      await tester.pump();
      expect(container.read(status).value?['status'], 'ACCEPTED');
      container.dispose();
    });
  }

  testWidgets(
      'job GPS takes priority, survives renewal and yields to live presence on completion',
      (tester) async {
    final socket = _Socket();
    final location = _Location();
    final updates = StreamController<Map<String, dynamic>>();
    final repository = _Workers();
    final container = ProviderContainer(overrides: [
      currentUserProvider.overrideWith((ref) async => worker),
      socketServiceProvider.overrideWithValue(socket),
      locationServiceProvider.overrideWithValue(location),
      workerRepositoryProvider.overrideWithValue(repository),
      bookingStatusProvider('job').overrideWith((ref) => updates.stream),
    ]);
    addTearDown(container.dispose);
    addTearDown(updates.close);
    final presence = container.read(workerLivePresenceProvider);
    await presence.start();
    await presence.joinJob('job');
    await presence.joinJob('job');
    socket.reconnectWithToken('renewed');
    expect(socket.stops, 0);
    expect(socket.jobs, ['job']);
    expect(location.fixes, hasLength(2));
    location.fixes.first.complete(_position(8));
    location.fixes.last.complete(_position(9));
    await tester.pump();
    expect(repository.sent, [9]);
    updates.add({'status': 'COMPLETED'});
    await tester.pump();
    expect(socket.left, ['job']);
    expect(socket.started, ['worker', 'worker']);
    presence.leaveJob('job');
    presence.stop();
    await tester.pump(const Duration(seconds: 40));
    expect(location.fixes, hasLength(3));
  });

  testWidgets('leaving the map invalidates a pending worker lookup',
      (tester) async {
    final account = Completer<User?>();
    final socket = _Socket();
    final container = ProviderContainer(overrides: [
      currentUserProvider.overrideWith((ref) => account.future),
      socketServiceProvider.overrideWithValue(socket),
    ]);
    addTearDown(container.dispose);
    final presence = container.read(workerLivePresenceProvider);
    final pending = presence.joinJob('job');
    presence.leaveJob('job');
    account.complete(worker);
    await pending;
    expect(socket.jobs, isEmpty);
  });

  for (final dispose in [false, true]) {
    testWidgets(
        'pending start is invalidated by ${dispose ? 'disposal' : 'stop'}',
        (tester) async {
      final account = Completer<User?>();
      final socket = _Socket();
      final location = _Location();
      final container = ProviderContainer(overrides: [
        currentUserProvider.overrideWith((ref) => account.future),
        socketServiceProvider.overrideWithValue(socket),
        locationServiceProvider.overrideWithValue(location),
      ]);
      addTearDown(container.dispose);
      final presence = container.read(workerLivePresenceProvider);
      final pending = presence.start();
      if (dispose) {
        container.invalidate(workerLivePresenceProvider);
      } else {
        presence.stop();
      }
      account.complete(worker);
      await pending;
      await tester.pump(const Duration(seconds: 31));
      expect(presence.isStarted, isFalse);
      expect(socket.started, isEmpty);
      expect(location.fixes, isEmpty);
    });
  }

  testWidgets('restart ignores the previous session’s in-flight GPS fix',
      (tester) async {
    final socket = _Socket();
    final location = _Location();
    final repository = _Workers();
    final container = ProviderContainer(overrides: [
      currentUserProvider.overrideWith((ref) async => worker),
      socketServiceProvider.overrideWithValue(socket),
      locationServiceProvider.overrideWithValue(location),
      workerRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);
    final presence = container.read(workerLivePresenceProvider);
    await presence.start();
    presence.stop();
    await Future.wait([presence.start(), presence.start()]);
    expect(socket.started, ['worker', 'worker']);
    expect(location.fixes, hasLength(2));
    location.fixes.first.complete(_position(8.5));
    location.fixes.last.complete(_position(9.5));
    await tester.pump();
    expect(repository.sent, [9.5]);
    presence.stop();
    await tester.pump(const Duration(seconds: 31));
    expect(location.fixes, hasLength(2));
  });
}
