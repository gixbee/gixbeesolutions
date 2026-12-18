import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/auth_repository.dart';
import '../../repositories/booking_status_provider.dart';
import '../../repositories/worker_repository.dart';
import '../../services/location_service.dart';
import '../../services/socket_service.dart';
import '../../services/user_access.dart';

/// Keeps Redis GPS + socket live presence in sync when the worker is online
/// from the bottom-nav control or the Go Live screen.
final workerLivePresenceProvider = Provider<WorkerLivePresence>((ref) {
  final presence = WorkerLivePresence(ref, ref.read(socketServiceProvider));
  ref.listen(userAccessProvider.select((s) => s.allows('earn_hourly')),
      (_, allowed) {
    if (!allowed) presence.stop();
  });
  ref.onDispose(presence.dispose);
  return presence;
});

class WorkerLivePresence {
  WorkerLivePresence(this._ref, this._socket);

  final Ref _ref;
  final SocketService _socket;
  Timer? _locationHeartbeat;
  ProviderSubscription<AsyncValue<Map<String, dynamic>>>? _jobStatus;
  String? _availableUser;
  String? _jobId;
  String? _joining;
  bool _disposed = false;
  int _generation = 0;

  bool get isStarted => _availableUser != null;

  Future<void> start() async {
    if (isStarted || _disposed ||
        !_ref.read(userAccessProvider).allows('earn_hourly')) {
      return;
    }
    final generation = _generation;
    final user = await _ref.read(currentUserProvider.future);
    if (generation != _generation || isStarted || user == null) return;
    _availableUser = user.id;
    _socket.joinUserRoom(user.id);
    if (_jobId == null) _track(user.id);
  }

  Future<void> joinJob(String id) async {
    if (_disposed || _jobId == id) return;
    _joining = id;
    try {
      final user = await _ref.read(currentUserProvider.future);
      if (_joining == id && user != null) startJob(user.id, id);
    } catch (_) {
      // No worker session to track.
    } finally {
      if (_joining == id) _joining = null;
    }
  }

  /// A job temporarily owns GPS. The shared status stream also covers an
  /// acceptance from the incoming offer, before a map has been opened.
  void startJob(String userId, String bookingId) {
    if (_disposed || _jobId == bookingId ||
        !_ref.read(userAccessProvider).allows('earn_hourly')) {
      return;
    }
    if (_availableUser != null && _availableUser != userId) return;
    _joining = null;
    _jobStatus?.close();
    if (_jobId != null) _socket.leaveJobRoom(_jobId);
    _jobId = bookingId;
    _track(userId, jobId: bookingId);
    final status = bookingStatusProvider(bookingId);
    void check(AsyncValue<Map<String, dynamic>> data) {
      final state = data.value?['status'];
      if (const {'COMPLETED', 'CANCELLED', 'REJECTED', 'EXPIRED'}
          .contains(state)) {
        leaveJob(bookingId);
      }
    }

    _jobStatus = _ref.listen(status, (_, next) => check(next));
    check(_ref.read(status));
  }

  void leaveJob(String bookingId) {
    if (_joining == bookingId) _joining = null;
    if (_jobId != bookingId) return;
    _cancelTracking();
    final user = _availableUser;
    if (user != null && !_disposed) _track(user);
  }

  void _track(String userId, {String? jobId}) {
    final generation = ++_generation;
    _locationHeartbeat?.cancel();
    if (jobId == null) {
      _socket.startLivePresenceStream(userId);
    } else {
      _socket.startLocationStream(userId, jobId);
    }
    var reading = false;
    Future<void> pushLoc() async {
      if (generation != _generation || reading) return;
      reading = true;
      try {
        final pos =
            await _ref.read(locationServiceProvider).getCurrentPosition();
        if (generation != _generation || pos == null) return;
        _socket.updateLocation(userId, pos.latitude, pos.longitude,
            jobId: jobId);
        await _ref.read(workerRepositoryProvider).updateMyLocation(
              lat: pos.latitude,
              lng: pos.longitude,
            );
      } catch (_) {
        // A transient GPS or HTTP error can recover on the next heartbeat.
      } finally {
        reading = false;
      }
    }

    unawaited(pushLoc());
    _locationHeartbeat = Timer.periodic(
      Duration(seconds: jobId == null ? 30 : 15),
      (_) => unawaited(pushLoc()),
    );
  }

  void _cancelTracking() {
    _generation++;
    _jobStatus?.close();
    _jobStatus = null;
    _locationHeartbeat?.cancel();
    _locationHeartbeat = null;
    if (_jobId != null) _socket.leaveJobRoom(_jobId);
    _jobId = null;
    _socket.stopLocationStream();
  }

  void stop() {
    _joining = null;
    _availableUser = null;
    _cancelTracking();
  }

  void dispose() {
    _disposed = true;
    stop();
  }
}
