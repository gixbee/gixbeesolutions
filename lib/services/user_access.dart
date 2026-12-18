import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../repositories/auth_repository.dart';
import 'auth_token_service.dart';
import 'socket_service.dart';

const accessModules = {
  'business': 'List My Business',
  'instant_help': 'Instant Help',
  'earn_hourly': 'Earn Hourly',
  'hire_service': 'Hire Service',
  'find_job': 'Find a Job',
};

class UserAccess {
  const UserAccess({
    this.restrictions = const {},
    this.checking = false,
    this.unavailable = false,
  });

  final Map<String, DateTime?> restrictions;
  final bool checking;
  final bool unavailable;

  bool get suspended => restrictions.containsKey('account');

  bool allows(String scope) =>
      !checking &&
      !unavailable &&
      !suspended &&
      !restrictions.containsKey(scope);

  factory UserAccess.fromJson(Map<String, dynamic> json) {
    final restrictions = <String, DateTime?>{};
    for (final row in json['restrictions'] as List) {
      final scope = row['scope'] as String;
      final expiresAt = row['expiresAt'] as String?;
      restrictions[scope] =
          expiresAt == null ? null : DateTime.parse(expiresAt).toUtc();
    }
    return UserAccess(restrictions: Map.unmodifiable(restrictions));
  }
}

final userAccessProvider = NotifierProvider<UserAccessController, UserAccess>(
    UserAccessController.new);

/// App-wide hooks stay mounted when a suspended session loses its main
/// navigator. A socket message is only a hint, never proof of restored access.
final accessLifecycleProvider = Provider<void>((ref) {
  final controller = ref.watch(userAccessProvider.notifier);
  final socket = ref.watch(socketServiceProvider);
  final tokens = ref.watch(authTokenServiceProvider);
  ref.listen(authStateProvider, (_, auth) {
    if (auth.asData?.value == true) controller.ensureSession();
  }, fireImmediately: true);
  final hints = socket.notifications.listen((event) {
    if (event['_event'] == 'access_changed') controller.refresh();
  });
  final connections = socket.connectionChanges.listen((connected) {
    if (connected) controller.refresh();
  });
  final lifecycle = AppLifecycleListener(onResume: controller.refresh);
  ref.listen(userAccessProvider, (previous, next) async {
    if (next.suspended || next.restrictions.containsKey('earn_hourly')) {
      socket.stopLocationStream();
    }
    if (next.suspended && previous?.suspended != true) {
      socket.leaveJobRoom();
      final session = tokens.session;
      final token = await tokens.getToken();
      if (ref.mounted &&
          tokens.session == session &&
          token != null &&
          ref.read(userAccessProvider).suspended &&
          socket.socket == null) {
        socket.connect(token);
      }
    } else if (previous?.suspended == true &&
        !next.suspended &&
        tokens.hasCachedToken) {
      ref.invalidate(authStateProvider);
      ref.invalidate(currentUserProvider);
    }
  });
  ref.onDispose(() {
    lifecycle.dispose();
    hints.cancel();
    connections.cancel();
  });
});

class UserAccessController extends Notifier<UserAccess> {
  late AuthTokenService _tokens;
  int? _session;
  int _revision = 0;
  Timer? _expiry;

  @override
  UserAccess build() {
    final tokens = _tokens = ref.watch(authTokenServiceProvider);
    tokens.addListener(_sessionChanged);
    ref.onDispose(() {
      _expiry?.cancel();
      tokens.removeListener(_sessionChanged);
    });
    if (tokens.hasCachedToken) {
      _session = tokens.session;
      scheduleMicrotask(refresh);
      return const UserAccess(checking: true);
    }
    return const UserAccess();
  }

  void ensureSession() {
    // A cold start reads the JWT from secure storage without a sign-in event.
    if (_tokens.hasCachedToken && _session != _tokens.session) {
      _sessionChanged();
    }
  }

  void _sessionChanged() {
    _revision++;
    _expiry?.cancel();
    _session = _tokens.session;
    state = UserAccess(checking: _tokens.hasCachedToken);
    if (_tokens.hasCachedToken) unawaited(refresh());
  }

  /// Apply a server refusal immediately. Reconcile the other scopes and any
  /// expiry separately, without replaying or automatically retrying the action.
  void denied(String scope) {
    if (state.restrictions.containsKey(scope)) return;
    _revision++;
    state = UserAccess(restrictions: {...state.restrictions, scope: null});
    unawaited(refresh());
  }

  Future<void> refresh() async {
    if (!ref.mounted || !_tokens.hasCachedToken) return;
    final session = _tokens.session;
    final revision = ++_revision;
    bool stale() =>
        !ref.mounted || _tokens.session != session || revision != _revision;

    if (state.unavailable) state = const UserAccess(checking: true);
    try {
      final response = await ref
          .read(dioProvider)
          .get<Map<String, dynamic>>('/users/me/access');
      if (stale()) return;
      final access = UserAccess.fromJson(response.data!);
      _expiry?.cancel();
      final now = DateTime.now().toUtc();
      final deadlines = access.restrictions.values
          .whereType<DateTime>()
          .where((date) => date.isAfter(now))
          .toList()
        ..sort();
      if (deadlines.isNotEmpty) {
        // Expiry is confirmed by the server, never by changing the device clock.
        _expiry = Timer(deadlines.first.difference(now), refresh);
      }
      state = access;
    } catch (_) {
      if (stale()) return;
      // No module may mount before the first authenticated check. Later
      // transport failures never remove a restriction that was already known.
      if (state.checking) state = const UserAccess(unavailable: true);
    }
  }
}
