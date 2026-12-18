import 'dart:async';
import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

import '../core/config/app_config.dart';
import 'auth_token_service.dart';

/// Only the production app scope installs networking. Screens embedded without
/// a tracker can still run the full registration flow.
final journeyTrackerProvider =
    Provider<JourneyTracker>((_) => const _NoTracking());

abstract interface class JourneyTracker {
  /// [selection] must be a catalogue ID or master label. Never pass form
  /// values, addresses, uploaded filenames, or an exception message here.
  void track(String module, String event,
      {String? selection, bool failed = false});
}

class _NoTracking implements JourneyTracker {
  const _NoTracking();

  @override
  void track(String module, String event,
      {String? selection, bool failed = false}) {}
}

JourneyTracker startJourneyTracking(Ref ref) {
  // Analytics errors, including 401 responses, must never invoke the app's
  // refresh/logout interceptor or delay the user's request.
  const timeout = Duration(seconds: 5);
  final tracker = JourneyReporter(
    ref.watch(authTokenServiceProvider),
    Dio(BaseOptions(
      baseUrl: AppConfig.baseUrl,
      connectTimeout: timeout,
      sendTimeout: timeout,
      receiveTimeout: timeout,
    )),
  );
  final lifecycle = AppLifecycleListener(onResume: tracker.resume);
  ref.onDispose(() {
    lifecycle.dispose();
    tracker.dispose();
  });
  return tracker;
}

typedef _Event = ({
  String module,
  String name,
  String? selection,
  bool failed,
  String id,
  String sessionId,
  DateTime at,
});

class JourneyReporter implements JourneyTracker {
  JourneyReporter(this._auth, this._client, {DateTime Function()? clock})
      : _now = clock ?? DateTime.now {
    _auth.addListener(_identityChanged);
    _signedIn = _auth.hasCachedToken;
  }

  static const _uuid = Uuid();
  static const _storage = FlutterSecureStorage();
  static const _guestKey = 'gixbee_journey_guest';
  static const _configAge = Duration(minutes: 1);
  static const _maxAge = Duration(hours: 24);
  static const _retrySeconds = [2, 5, 15, 60];
  static final _private = RegExp(r'[@<>\\\x00-\x1f\x7f-\x9f]|://|\d{10}');
  final AuthTokenService _auth;
  final Dio _client;
  final DateTime Function() _now;
  final _events = Queue<_Event>();
  final _journeys = <String, String>{};
  final _last = <String, _Event>{};
  final _enabled = <(String, String)>{};
  DateTime? _configAt;
  String _sessionId = _uuid.v4();
  String? _guest;
  bool _restoreGuest = true;
  bool _signedIn = false;
  bool _disposed = false;
  bool _claim = false;
  bool _paused = false;
  Timer? _retry;
  int _attempts = 0;
  Future<void>? _running;

  static String get _device {
    if (kIsWeb) return 'browser';
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return 'desktop';
    }
    final view = PlatformDispatcher.instance.views.firstOrNull;
    if (view == null) return 'mobile';
    return view.physicalSize.shortestSide / view.devicePixelRatio >= 600
        ? 'tablet'
        : 'phone';
  }

  @override
  void track(String module, String event,
      {String? selection, bool failed = false}) {
    if (_disposed) return;
    if (_auth.hasCachedToken) _signedIn = true;
    final now = _now().toUtc();
    if (_fresh(now) && !_enabled.contains((module, event))) return;
    final value = selection?.trim();
    final safe = value != null &&
            value.isNotEmpty &&
            value.runes.length <= 100 &&
            (!_private.hasMatch(value) || Uuid.isValidUUID(fromString: value))
        ? value
        : null;
    final previous = _last[module];
    if (previous != null &&
        previous.name == event &&
        previous.selection == safe &&
        previous.failed == failed &&
        now.difference(previous.at) < const Duration(seconds: 2)) {
      return;
    }

    final entry = (
      module: module,
      name: event,
      selection: safe,
      failed: failed,
      id: _uuid.v4(),
      sessionId: _sessionId,
      at: now,
    );
    _last[module] = entry;
    // Bound memory even on a long offline session. Keep the in-flight item
    // and the latest actions, especially submissions and outcomes.
    if (_events.length >= 100) _events.remove(_events.elementAt(1));
    _events.add(entry);
    _paused = false;
    if (_retry == null) _start();
  }

  void resume() {
    _configAt = null;
    _paused = false;
    _retry?.cancel();
    _retry = null;
    _start();
  }

  void _identityChanged() {
    final login = _auth.hasCachedToken;
    if (!login || _signedIn) {
      _events.clear();
      _journeys.clear();
      _last.clear();
      _sessionId = _uuid.v4();
      _guest = null;
      _restoreGuest = false;
      unawaited(_forgetGuest());
    }
    _signedIn = login;
    _claim = login && (_guest != null || _restoreGuest);
    _attempts = 0;
    resume();
  }

  Future<void> _forgetGuest() async {
    try {
      await _storage.delete(key: _guestKey);
    } catch (_) {
      // Storage being unavailable must not interfere with sign-out.
    }
  }

  Future<void> _loadGuest() async {
    if (!_restoreGuest) return;
    String? raw;
    try {
      raw = await _storage.read(key: _guestKey);
    } catch (_) {
      // An unavailable keychain must not suppress signed-in activity.
      return;
    }
    if (!_restoreGuest || _disposed) return;
    _restoreGuest = false;
    final parts = raw?.split('|');
    if (parts == null || parts.length != 2) return;
    final date = DateTime.tryParse(parts.first);
    if (date != null &&
        _now().difference(date) < _maxAge &&
        Uuid.isValidUUID(fromString: parts.last)) {
      _guest = parts.last;
    } else {
      await _forgetGuest();
    }
  }

  bool _fresh(DateTime at) =>
      _configAt != null && at.difference(_configAt!) < _configAge;

  Future<void> _loadConfig() async {
    final config = (await _client.get<Map>('/journeys/config')).data;
    _enabled.clear();
    if (config?['enabled'] == true) {
      for (final module in config!['modules'] as List) {
        if (module['enabled'] != true) continue;
        for (final event in module['events'] as List) {
          if (event['enabled'] == true) {
            _enabled.add((module['key'] as String, event['key'] as String));
          }
        }
      }
    }
    _configAt = _now().toUtc();
  }

  void _start() {
    if (_disposed || _running != null || (!_claim && _events.isEmpty)) return;
    _running = _drain().whenComplete(() {
      _running = null;
      if (!_paused && _retry == null) _start();
    });
  }

  @visibleForTesting
  Future<void> get idle async {
    while (_running != null) {
      await _running;
    }
  }

  Future<void> _drain() async {
    String? conflict;
    while (!_disposed && (_claim || _events.isNotEmpty)) {
      final session = _auth.session;
      bool changed() => _disposed || session != _auth.session;
      try {
        while (_events.isNotEmpty &&
            _now().difference(_events.first.at) >= _maxAge) {
          _events.removeFirst();
        }
        if (_events.isEmpty && !_claim) return;
        if (!_fresh(_now().toUtc())) await _loadConfig();
        if (changed()) continue;
        if (_enabled.isEmpty) {
          _events.clear();
          _journeys.clear();
          _last.clear();
          _claim = false;
          _guest = null;
          _restoreGuest = false;
          await _forgetGuest();
          return;
        }
        final token = await _auth.getToken();
        if (changed()) continue;
        _signedIn = token != null;
        await _loadGuest();
        if (changed()) continue;
        final options = Options(
          headers: {if (token != null) 'Authorization': 'Bearer $token'},
          validateStatus: (status) =>
              status != null &&
              status < 500 &&
              !const {401, 408, 429}.contains(status),
        );
        if (token != null && _guest != null) {
          await _client.post('/journeys/claim',
              data: {'anonymousKey': _guest}, options: options);
          if (changed()) continue;
          _guest = null;
          await _forgetGuest();
          if (changed()) continue;
        }
        _claim = false;
        if (_events.isEmpty) return;
        final entry = _events.first;
        if (!_enabled.contains((entry.module, entry.name))) {
          _events.removeFirst();
          continue;
        }
        if (token == null && _guest == null) {
          final key = _uuid.v4();
          await _storage.write(
              key: _guestKey,
              value: '${_now().toUtc().toIso8601String()}|$key');
          if (changed()) continue;
          _guest = key;
        }
        final response = await _client.post(
          token == null ? '/journeys/anonymous' : '/journeys/events',
          options: options,
          data: {
            'module': entry.module,
            'event': entry.name,
            'failed': entry.failed,
            'eventId': entry.id,
            'sessionId': entry.sessionId,
            'journeyId': _journeys.putIfAbsent(entry.module, _uuid.v4),
            'occurredAt': entry.at.toIso8601String(),
            'platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
            'device': _device,
            if (entry.selection != null) 'selection': entry.selection,
            if (token == null) 'anonymousKey': _guest,
          },
        );
        if (changed()) continue;
        if (response.statusCode == 409) {
          // A claimed guest ID or old owner may no longer be eligible.
          // Retry with a fresh journey once, keeping the same event ID.
          _journeys.remove(entry.module);
          if (entry.id != conflict) {
            conflict = entry.id;
            continue;
          }
        }
        final body = response.data;
        if (body is Map && body['status'] == 'COMPLETED') {
          _journeys.remove(entry.module);
        } else if (body is Map && body['journeyId'] is String) {
          _journeys[entry.module] = body['journeyId'] as String;
        }
        _events.removeFirst();
        _attempts = 0;
      } catch (_) {
        if (changed()) continue;
        if (_attempts < _retrySeconds.length) {
          _retry = Timer(Duration(seconds: _retrySeconds[_attempts++]), () {
            _retry = null;
            _start();
          });
        } else {
          // Stop timers after the bounded backoff. A subsequent action or
          // resume can retry this in-memory queue with the original event IDs.
          _paused = true;
          _attempts = 0;
        }
        return;
      }
    }
  }

  void dispose() {
    _disposed = true;
    _auth.removeListener(_identityChanged);
    _retry?.cancel();
    _client.close(force: true);
    _events.clear();
  }
}
