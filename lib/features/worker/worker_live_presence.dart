import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../repositories/auth_repository.dart';
import '../../repositories/worker_repository.dart';
import '../../services/location_service.dart';
import '../../services/socket_service.dart';

/// Keeps Redis GPS + socket live presence in sync when the worker is online
/// from the bottom-nav control or the Go Live screen.
final workerLivePresenceProvider = Provider<WorkerLivePresence>((ref) {
  final presence = WorkerLivePresence(ref, ref.read(socketServiceProvider));
  ref.onDispose(presence.dispose);
  return presence;
});

class WorkerLivePresence {
  WorkerLivePresence(this._ref, this._socket);

  final Ref _ref;
  final SocketService _socket;
  Timer? _locationHeartbeat;
  bool _started = false;
  bool _disposed = false;
  int _generation = 0;

  bool get isStarted => _started;

  Future<void> start() async {
    if (_started || _disposed) return;
    final generation = _generation;
    final user = await _ref.read(currentUserProvider.future);
    // Going offline or disposing while the profile loads invalidates this start.
    if (generation != _generation || _started || user == null) return;
    _started = true;

    _socket.joinUserRoom(user.id);
    _socket.startLivePresenceStream(user.id);

    Future<void> pushLoc() async {
      if (generation != _generation) return;
      try {
        final pos =
            await _ref.read(locationServiceProvider).getCurrentPosition();
        if (generation != _generation || pos == null) return;
        await _ref.read(workerRepositoryProvider).updateMyLocation(
              lat: pos.latitude,
              lng: pos.longitude,
            );
      } catch (_) {}
    }

    unawaited(pushLoc());
    _locationHeartbeat = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(pushLoc()),
    );
  }

  void stop() {
    _generation++;
    _started = false;
    _locationHeartbeat?.cancel();
    _locationHeartbeat = null;
    _socket.stopLocationStream();
  }

  void dispose() {
    _disposed = true;
    stop();
  }
}
