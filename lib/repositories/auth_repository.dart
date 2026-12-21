import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/config/app_config.dart';
import '../core/main_tab_provider.dart';
import '../core/navigator_key.dart';
import '../features/onboarding/welcome_screen.dart';
import '../services/app_data_cache.dart';
import '../services/auth_token_service.dart';
import '../services/location_service.dart';
import '../services/notification_service.dart';
import '../services/socket_service.dart';
import '../services/user_access.dart';
import '../shared/models/user.dart';
import '../features/worker/worker_instant_eligibility.dart';
import 'booking_repository.dart';
import 'cities_repository.dart';
import 'profile_repository.dart';
import 'worker_repository.dart';

/// OTP / refresh / admin-login are public. A leftover Bearer token must not
/// trigger silent refresh or a stack reset back to Welcome.
@visibleForTesting
bool isPublicAuthPath(String path) {
  final p = path.toLowerCase();
  return p.contains('auth/request-otp') ||
      p.contains('auth/verify-otp') ||
      p.contains('auth/refresh') ||
      p.contains('auth/admin-login');
}

/// True when the JWT is known missing (or teardown already started).
///
/// After Sign Out, [currentUserProvider] stays `AsyncData(null)`. Re-login
/// invalidates it, but the previous null can still be visible for a frame.
/// Treating that as logged-out bounces OTP back to "Continue with phone".
/// Use [shouldLeaveAppShell] for the real gate — JWT gone *or* profile 401.
@visibleForTesting
bool authSessionIsGone(AsyncValue<bool> auth,
    {bool sessionExitStarted = false}) {
  if (sessionExitStarted) return true;
  if (auth.isLoading || auth.isRefreshing) return false;
  return auth.asData?.value == false;
}

bool _isUnauthorized(Object? error) =>
    error is DioException && error.response?.statusCode == 401;

/// True when the logged-in shell must go to Welcome.
///
/// A missing JWT is sign-out. A settled null profile or 401 *while a token
/// is still marked present* is expiry — Profile used to paint
/// "Session Expired" in-tab and leave Home / Bookings / Messages usable.
///
/// Loading or refreshing profile must not count: after OTP we invalidate
/// [currentUserProvider] and the previous `AsyncData(null)` is still
/// visible with [AsyncValue.isRefreshing] until `/auth/profile` returns.
bool shouldLeaveAppShell(
  AsyncValue<bool> auth,
  AsyncValue<User?> user, {
  bool sessionExitStarted = false,
}) {
  if (authSessionIsGone(auth, sessionExitStarted: sessionExitStarted)) {
    return true;
  }
  if (auth.isLoading || auth.isRefreshing) return false;
  if (user.isLoading || user.isRefreshing) return false;
  if (auth.asData?.value != true) return false;
  if (user.hasError) return _isUnauthorized(user.error);
  return user.hasValue && user.value == null;
}

Completer<void>? _logoutGate;

// ── Dio provider ─────────────────────────────────────────────────────────────

final dioProvider = Provider<Dio>((ref) {
  final dio = Dio(BaseOptions(
    baseUrl: AppConfig.baseUrl,
    connectTimeout: const Duration(seconds: AppConfig.httpTimeoutSeconds),
    receiveTimeout: const Duration(seconds: AppConfig.httpTimeoutSeconds),
  ));

  final tokenService = ref.read(authTokenServiceProvider);

  Future<bool>? refreshing;
  int? refreshingSession;

  // A false result means invalid credentials or a replaced session. Transport
  // errors propagate to the caller so an offline profile read remains retryable.
  Future<bool> renew(int session, String previous) async {
    final refresh = await tokenService.getRefreshToken();
    if (refresh == null || session != tokenService.session) return false;

    try {
      final response = await dio.post(
        '/auth/refresh',
        data: {'refreshToken': refresh},
      );
      final data = response.data;
      final token = data is Map ? data['accessToken'] : null;
      if (token is! String || token.isEmpty) {
        throw DioException(
          requestOptions: response.requestOptions,
          response: response,
          message: 'Invalid session renewal response',
        );
      }
      if (!await tokenService.renewToken(session, previous, token)) {
        return false;
      }
      if (session != tokenService.session || !ref.mounted) return false;
      try {
        ref.read(socketServiceProvider).reconnectWithToken(token);
      } catch (_) {
        // Socket recovery is independent of a successful HTTP renewal.
      }
      return true;
    } on DioException catch (error) {
      if (error.response?.statusCode == 401 ||
          error.response?.statusCode == 403) {
        return false;
      }
      rethrow;
    }
  }

  Future<bool> refreshOnce(int session, String previous) {
    final active = refreshing;
    if (active != null && refreshingSession == session) return active;
    refreshingSession = session;
    return refreshing = renew(session, previous).whenComplete(() {
      if (refreshingSession == session) refreshing = null;
    });
  }

  bool publicPath(RequestOptions options) =>
      isPublicAuthPath(options.path) || isPublicAuthPath(options.uri.path);

  DioException stale(RequestOptions options) => DioException(
        requestOptions: options,
        type: DioExceptionType.cancel,
        message: 'Session changed',
      );

  dio.interceptors.add(InterceptorsWrapper(
    onRequest: (options, handler) async {
      if (publicPath(options)) {
        options.headers.remove('Authorization');
        return handler.next(options);
      }
      final session = options.extra['authSession'] ??= tokenService.session;
      final token = await tokenService.getToken();
      if (session != tokenService.session) {
        return handler.reject(stale(options));
      }
      if (token != null) options.headers['Authorization'] = 'Bearer $token';
      options.extra['authToken'] = token;
      return handler.next(options);
    },
    onResponse: (response, handler) {
      final options = response.requestOptions;
      if (!publicPath(options) &&
          options.extra['authSession'] != tokenService.session) {
        return handler.reject(stale(options));
      }
      return handler.next(response);
    },
    onError: (e, handler) async {
      final options = e.requestOptions;
      if (publicPath(options)) return handler.next(e);
      final session = options.extra['authSession'] as int?;
      if (session != tokenService.session || session == null) {
        return handler.reject(stale(options));
      }
      final data = e.response?.data;
      if (e.response?.statusCode == 403 &&
          data is Map &&
          data['code'] == 'ACCESS_RESTRICTED') {
        final scope = data['scope'];
        if (scope == 'account' || accessModules.containsKey(scope)) {
          final account = scope == 'account';
          e.response!.data = <String, dynamic>{
            'code': 'ACCESS_RESTRICTED',
            'scope': scope,
            'message': account
                ? 'Account suspended. Contact support for help.'
                : 'Access restricted. Contact support for help.',
          };
          if (ref.mounted) {
            ref.read(userAccessProvider.notifier).denied(scope as String);
          }
        }
        return handler.next(e);
      }
      if (e.response?.statusCode != 401 || options.extra['retried'] == true) {
        return handler.next(e);
      }

      final previous = options.extra['authToken'] as String?;
      final current = await tokenService.getToken();
      if (session != tokenService.session) {
        return handler.reject(stale(options));
      }
      if (previous == null || current == null) {
        if (current == null && ref.mounted) ref.invalidate(authStateProvider);
        return handler.next(e);
      }

      try {
        // A later 401 on the same session can immediately use the new token.
        if (previous == current && !await refreshOnce(session, previous)) {
          if (session != tokenService.session) {
            return handler.reject(stale(options));
          }
          if (ref.mounted) await forceLogoutToWelcome(ref);
          return handler.next(e);
        }
      } catch (error) {
        if (session != tokenService.session) {
          return handler.reject(stale(options));
        }
        return handler.reject(error is DioException
            ? error
            : DioException(requestOptions: options, error: error));
      }
      if (session != tokenService.session) {
        return handler.reject(stale(options));
      }

      // A replay error belongs to the original operation. In particular a
      // conflict or timeout must never clear valid, freshly renewed credentials.
      options.extra['retried'] = true;
      if (options.data is Stream) return handler.next(e);
      try {
        if (options.data is FormData) {
          options.data = (options.data as FormData).clone();
        }
        return handler.resolve(await dio.fetch(options));
      } catch (error) {
        return handler.reject(error is DioException
            ? error
            : DioException(requestOptions: options, error: error));
      }
    },
  ));

  return dio;
});

/// Clear tokens, invalidate auth providers, and replace the nav stack with
/// Welcome. Safe to call from interceptors and UI (idempotent).
Future<void> forceLogoutToWelcome(Ref ref) =>
    _forceLogoutToWelcome(ref.container);

Future<void> forceLogoutToWelcomeFromWidget(WidgetRef ref) =>
    _forceLogoutToWelcome(
      ref.container,
      navigator: rootNavigatorKey.currentState ??
          Navigator.maybeOf(ref.context, rootNavigator: true),
    );

Future<void> _forceLogoutToWelcome(
  ProviderContainer container, {
  NavigatorState? navigator,
}) async {
  final tokenService = container.read(authTokenServiceProvider);
  final socketService = container.read(socketServiceProvider);
  if (_logoutGate != null) {
    await _logoutGate!.future;
    return;
  }
  final gate = Completer<void>();
  _logoutGate = gate;
  try {
    try {
      socketService.disconnect();
    } catch (_) {}
    final session = tokenService.session;
    final access = await tokenService.getToken();
    final device = tokenService.registeredDevice;
    if (tokenService.session != session) return;
    await tokenService.deleteToken();
    AppDataCache.instance.clearAll();
    clearWorkerAvailabilitySessionState(container);
    container.invalidate(currentAddressProvider);
    container.invalidate(currentPlaceIdProvider);
    container.invalidate(selectedLocationProvider);
    container.invalidate(currentCityProvider);
    container.invalidate(myBookingsProvider);
    container.invalidate(userStatsProvider);
    container.invalidate(mainTabIndexProvider);
    container.invalidate(authStateProvider);
    container.invalidate(currentUserProvider);
    final signedOut = tokenService.session;
    if (access != null) await _releaseDevice(access, device);
    if (signedOut != tokenService.session) return;
    // A mounted shell must exit even if the token is already missing. A late
    // interceptor 401 without a token must leave Login / OTP alone.
    if (navigator == null && (access == null || access.isEmpty)) return;
    final nav = rootNavigatorKey.currentState ?? navigator;
    if (nav == null || !nav.mounted) return;
    nav.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const WelcomeScreen()),
      (route) => false,
    );
  } finally {
    if (!gate.isCompleted) gate.complete();
    if (identical(_logoutGate, gate)) _logoutGate = null;
  }
}

Future<void> _releaseDevice(String accessToken, String? device) async {
  // A dedicated client avoids recursion into the refresh/logout interceptor.
  // Revoke the Firebase registration too, including when the session expired.
  await NotificationService.releaseDevice(device, (token) async {
    const timeout = Duration(seconds: 2);
    final client = Dio(BaseOptions(
      baseUrl: AppConfig.baseUrl,
      connectTimeout: timeout,
      receiveTimeout: timeout,
      headers: {'Authorization': 'Bearer $accessToken'},
    ));
    try {
      await client.delete('/auth/fcm-token', data: {'fcmToken': token});
    } finally {
      client.close(force: true);
    }
  });
}

// ── Providers ─────────────────────────────────────────────────────────────────

final authRepositoryProvider = Provider((ref) => AuthRepository(
      ref.watch(dioProvider),
      ref.watch(authTokenServiceProvider),
    ));

/// Auth gate — FutureProvider gives a definitive initial value on cold start.
/// No stream race condition, no loading flicker.
final authStateProvider = FutureProvider<bool>((ref) async {
  return ref.watch(authTokenServiceProvider).hasToken();
});

/// Currently logged-in user profile from the Gixbee backend.
final currentUserProvider = FutureProvider<User?>((ref) async {
  final hasToken = await ref.read(authTokenServiceProvider).hasToken();
  if (!hasToken) return null;
  // 401 is not swallowed as null — that painted Profile "Session Expired"
  // while the interceptor/shell still treated the JWT as a live session.
  return ref.read(authRepositoryProvider).getProfile();
});

// ── Repository ────────────────────────────────────────────────────────────────

class AuthRepository {
  final Dio _dio;
  final AuthTokenService _tokenService;

  AuthRepository(this._dio, this._tokenService);

  // ── Custom API OTP Flow ──────────────────────────────────────

  /// Requests an OTP from the Gixbee backend.
  /// Returns devOtp in DEBUG mode only — null in production.
  Future<String?> signInWithPhone(String phoneNumber) async {
    try {
      if (kDebugMode) {
        debugPrint('[AUTH] Requesting OTP for $phoneNumber');
        debugPrint('[AUTH] Base URL is: ${AppConfig.baseUrl}');
      }
      final response = await _dio.post(
        '/auth/request-otp',
        data: {'phone': phoneNumber},
      );

      // Dev/test: backend returns devOtp for local testing
      return response.data['devOtp'] as String?;
    } catch (e) {
      debugPrint('[AUTH] signInWithPhone failed: $e');
      rethrow;
    }
  }

  /// Verifies the OTP with the Gixbee backend and saves both JWT tokens.
  Future<void> verifyOtp({
    required String phoneNumber,
    required String token,
  }) async {
    try {
      final response = await _dio.post(
        '/auth/verify-otp',
        data: {'phone': phoneNumber, 'otp': token},
      );

      final accessToken = response.data['accessToken'] as String?;
      final refreshToken = response.data['refreshToken'] as String?;

      if (accessToken == null) {
        throw Exception('OTP verification failed — no accessToken returned');
      }
      await _tokenService.startSession(accessToken, refreshToken);
    } catch (e) {
      debugPrint('[AUTH] verifyOtp failed: $e');
      rethrow;
    }
  }

  /// Confirms an OTP for a business phone without swapping the session.
  Future<void> confirmOtp({
    required String phoneNumber,
    required String token,
  }) async {
    await _dio.post(
      '/auth/confirm-otp',
      data: {'phone': phoneNumber, 'otp': token},
    );
  }

  // ── Profile ───────────────────────────────────────────────────

  Future<User?> getProfile() async {
    try {
      final response = await _dio.get('/auth/profile');
      return User.fromJson(response.data as Map<String, dynamic>);
    } on DioException catch (e) {
      // Never swallow failures as a null user — that painted "Session Expired"
      // while the shell (bottom nav) stayed up. 401 → interceptor logout;
      // other errors stay as errors so the shell is not torn down.
      debugPrint('[AUTH] getProfile failed: $e');
      rethrow;
    } catch (e) {
      debugPrint('[AUTH] getProfile failed: $e');
      rethrow;
    }
  }

  Future<void> completeProfileSetup({
    required String name,
    required String dateOfBirth,
    required String gender,
    required String profileImageUrl,
  }) async {
    await _dio.post('/auth/profile/setup', data: {
      'name': name,
      'dateOfBirth': dateOfBirth,
      'gender': gender,
      'profileImageUrl': profileImageUrl,
      'confirmedMatchesDocument': true,
    });
  }

  // ── FCM Token ──────────────────────────────────────────────────

  Future<void> registerFcmToken(String fcmToken) async {
    try {
      final session = _tokenService.session;
      await _dio.patch('/auth/fcm-token', data: {'fcmToken': fcmToken});
      if (session == _tokenService.session) {
        _tokenService.registeredDevice = fcmToken;
      }
      debugPrint('[AUTH] FCM token registered');
    } catch (e) {
      debugPrint('[AUTH] FCM token registration failed: $e');
      // Non-fatal — rethrow so caller can retry
      rethrow;
    }
  }
}
