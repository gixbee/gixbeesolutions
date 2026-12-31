import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'debug_log_service.dart';

final notificationServiceProvider = Provider((ref) => NotificationService(ref));

const applicationNotificationTypes = {
  'board_application',
  'hiring_progress',
  'hiring_status',
};
const hiringLaunchTypes = {
  'hiring_offer',
  'board_invite',
  ...applicationNotificationTypes,
};

/// Inbox records and pushes share the same candidate target. Legacy live
/// progress messages call the application ID interestId. An employer's
/// application alert must never be treated as their own application.
({String? id})? candidateApplicationTarget(Map data) {
  final type = data['type'];
  if (!applicationNotificationTypes.contains(type) ||
      data['audience'] == 'employer') {
    return null;
  }
  final id = data['applicationId'] ??
      (type == 'hiring_progress' ? data['interestId'] : null);
  final target = id is String && id.trim().isNotEmpty ? id.trim() : null;
  // hiring_status is candidate-only. A legacy alert may have outlived
  // its payload. In that case open All without selecting an unrelated row.
  if (data['audience'] == 'candidate' || type == 'hiring_status') {
    return (id: target,);
  }
  // Older board/status inbox rows have only the candidate's applicationId.
  if (data['applicationId'] != null && target != null) return (id: target,);
  return null;
}

/// Top-level background message handler.
/// Registered in main() ONLY — not in initialize() to avoid double registration.
@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage message) async {
  debugPrint('[FCM] Background message: ${message.messageId}');
  // Firebase is already initialized by main() before this is called.
  // No heavy work here — just log. UI updates happen in onMessageOpenedApp.
}

class NotificationService {
  final Ref _ref;
  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  NotificationService(this._ref);

  // Guard against calling initialize() more than once.
  // Can happen if both otp_screen and main_wrapper call it.
  bool _initialized = false;
  bool _checkedLaunch = false;
  void Function(Map<String, String>)? _tapHandler;

  /// A failed or offline unregister must never hold the user in the app.
  /// Token rotation and the server's atomic transfer on next login provide
  /// independent recovery paths if one of the requests fails.
  static Future<void> releaseDevice(
      String? registered, Future<void> Function(String) detach) async {
    Future<void> attempt(Future<void> Function() task) async {
      try {
        await task().timeout(const Duration(seconds: 3));
      } catch (_) {
        debugPrint('[FCM] Device sign-out step unavailable');
      }
    }

    var token = registered;
    if (token == null) {
      await attempt(() async {
        token = await FirebaseMessaging.instance
            .getToken()
            .timeout(const Duration(seconds: 1));
      });
    }
    final current = token;
    await Future.wait([
      attempt(() => FlutterLocalNotificationsPlugin().cancelAll()),
      if (current != null) attempt(() => detach(current)),
      attempt(() => FirebaseMessaging.instance.deleteToken()),
    ]);
  }

  // ── User alert preferences (Settings → Notifications) ────────────────
  // Android 8+ makes sound/vibration CHANNEL-level and immutable after the
  // channel is created — per-notification flags are ignored. So we create
  // four channels up-front and route each alert to the one matching the
  // prefs. Applies to app-shown banners (foreground FCM + poll alerts);
  // system-rendered notifications when the app is killed follow the phone's
  // own settings for the payload's channel.
  static const _storage = FlutterSecureStorage();
  static const _kSound = 'notif_sound_enabled';
  static const _kVibration = 'notif_vibration_enabled';

  bool soundEnabled = true;
  bool vibrationEnabled = true;

  Future<void> setSoundEnabled(bool on) async {
    soundEnabled = on;
    try {
      await _storage.write(key: _kSound, value: on ? '1' : '0');
    } catch (_) {}
  }

  Future<void> setVibrationEnabled(bool on) async {
    vibrationEnabled = on;
    try {
      await _storage.write(key: _kVibration, value: on ? '1' : '0');
    } catch (_) {}
  }

  Future<void> _loadAlertPrefs() async {
    try {
      soundEnabled = (await _storage.read(key: _kSound)) != '0';
      vibrationEnabled = (await _storage.read(key: _kVibration)) != '0';
    } catch (_) {
      // Defaults (on/on) if storage is unavailable.
    }
  }

  /// The channel matching the current sound/vibration prefs.
  String get _activeChannelId => soundEnabled
      ? (vibrationEnabled
          ? 'gixbee_high_importance_v2'
          : 'gixbee_alerts_novibe_v2')
      : (vibrationEnabled
          ? 'gixbee_alerts_vibe_only_v2'
          : 'gixbee_alerts_silent_v2');

  static const List<AndroidNotificationChannel> _channels = [
    // Default: sound + vibration, with the custom Gixbee chime
    // (android/app/src/main/res/raw/gixbee_alert.wav). IDs carry a _v2
    // suffix because Android channels are IMMUTABLE after creation — the
    // old default-tone channels can't gain the chime, so new IDs replace
    // them (v1 channels are deleted at init). The backend FCM payload MUST
    // target gixbee_high_importance_v2 for background delivery.
    AndroidNotificationChannel(
      'gixbee_high_importance_v2',
      'Gixbee Job Alerts',
      description: 'Booking requests and job notifications',
      importance: Importance.max,
      playSound: true,
      sound: RawResourceAndroidNotificationSound('gixbee_alert'),
      enableVibration: true,
    ),
    AndroidNotificationChannel(
      'gixbee_alerts_novibe_v2',
      'Gixbee Job Alerts (no vibration)',
      description: 'Booking requests and job notifications — sound only',
      importance: Importance.max,
      playSound: true,
      sound: RawResourceAndroidNotificationSound('gixbee_alert'),
      enableVibration: false,
    ),
    AndroidNotificationChannel(
      'gixbee_alerts_vibe_only_v2',
      'Gixbee Job Alerts (vibration only)',
      description: 'Booking requests and job notifications — no sound',
      importance: Importance.max,
      playSound: false,
      enableVibration: true,
    ),
    AndroidNotificationChannel(
      'gixbee_alerts_silent_v2',
      'Gixbee Job Alerts (silent)',
      description: 'Booking requests and job notifications — silent',
      importance: Importance.max,
      playSound: false,
      enableVibration: false,
    ),
  ];

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'gixbee_high_importance',
    'Gixbee Job Alerts',
    description: 'Booking requests and job notifications',
    importance: Importance.max,
    playSound: true,
  );

  /// Initialize FCM listeners, Android channel, local notifications plugin.
  /// Called ONCE from main_wrapper._initNotifications() after login.
  /// DO NOT call from otp_screen — it runs before MainWrapper mounts.
  Future<void> initialize({
    void Function(Map<String, String> payload)? onLocalNotificationTap,
  }) async {
    _tapHandler = onLocalNotificationTap;
    if (_initialized) {
      debugPrint('[FCM] Already initialized — skipping');
      return;
    }
    _initialized = true;

    // NOTE: onBackgroundMessage is registered in main() before runApp()
    // so we do NOT register it here — doing so would register it twice.

    // Request permission (Android 13+ and iOS)
    final settings = await _messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
    );
    _ref
        .read(debugLogProvider.notifier)
        .log('FCM Permission: ${settings.authorizationStatus}');

    // Load persisted sound/vibration prefs BEFORE any banner can show.
    await _loadAlertPrefs();

    // Create all four Android channels (required for Android 8+). Channels
    // are immutable once created — the prefs pick which one each alert uses.
    final androidPlugin =
        _localNotifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    // Remove the pre-chime v1 channels so updated installs don't show two
    // duplicate "Gixbee Job Alerts" sets in system notification settings.
    for (final oldId in const [
      'gixbee_high_importance',
      'gixbee_alerts_novibe',
      'gixbee_alerts_vibe_only',
      'gixbee_alerts_silent',
    ]) {
      await androidPlugin
          ?.deleteNotificationChannel(channelId: oldId)
          .catchError((_) {});
    }
    for (final ch in _channels) {
      await androidPlugin?.createNotificationChannel(ch);
    }

    // iOS: show notifications even when app is in foreground
    await _messaging.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );

    // Initialize local notifications plugin (used to show foreground banners)
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings();
    await _localNotifications.initialize(
      settings: const InitializationSettings(
        android: androidSettings,
        iOS: iosSettings,
      ),
      onDidReceiveNotificationResponse: (response) {
        final data = _localPayload(response.payload);
        if (data.isNotEmpty) _tapHandler?.call(data);
      },
    );

    _ref.read(debugLogProvider.notifier).log('NotificationService initialized');
  }

  /// Get the FCM device token to register with the backend.
  /// Call after login (in otp_screen) and on token refresh.
  Future<String?> getDeviceToken() async {
    try {
      final token = await _messaging.getToken();
      // Length-guarded: a short/null token must not RangeError.
      final tokenPreview = token == null
          ? 'null'
          : (token.length > 10 ? token.substring(0, 10) : token);
      _ref.read(debugLogProvider.notifier).log('FCM Token: $tokenPreview...');
      return token;
    } catch (e) {
      _ref.read(debugLogProvider.notifier).log('FCM Token Failed: $e');
      return null;
    }
  }

  /// Re-register with backend when FCM rotates the token.
  /// Set up once in main_wrapper._initNotifications().
  StreamSubscription<String> onTokenRefresh(
          void Function(String token) handler) =>
      _messaging.onTokenRefresh.listen(handler);

  /// Listen for messages arriving while app is in the FOREGROUND.
  /// Shows a local notification banner AND calls [handler] for in-app UI.
  /// Works for both data-only and notification+data FCM messages.
  StreamSubscription<RemoteMessage> addForegroundListener(
    void Function(RemoteMessage message) handler, {
    required bool Function(RemoteMessage message) accepts,
  }) {
    return FirebaseMessaging.onMessage.listen((message) {
      if (!accepts(message)) return;
      _ref.read(debugLogProvider.notifier).log(
          'FCM Foreground: ${message.notification?.title ?? "Data message"}');

      // iOS already presents these alerts in the foreground. Still
      // refresh the dashboards without issuing a second local banner.
      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.iOS &&
          (message.data['type'] == 'worker_job_access' ||
              hiringLaunchTypes.contains(message.data['type'])) &&
          message.notification != null) {
        handler(message);
        return;
      }

      // Support both notification+data and data-only FCM messages
      final title = message.notification?.title ??
          message.data['title'] as String? ??
          'New Job Request';
      final body = message.notification?.body ??
          message.data['body'] as String? ??
          'A new booking has arrived.';

      // Show a local foreground banner using the user's alert preferences.
      final payload = message.data.entries
          .map((e) =>
              '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent('${e.value}')}')
          .join('&');
      _localNotifications.show(
        id: message.hashCode,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            // Channel selected by the user's sound/vibration prefs — on
            // Android 8+ the CHANNEL decides sound/vibe, not the flags below.
            _activeChannelId,
            _channel.name,
            channelDescription: _channel.description,
            importance: Importance.max,
            priority: Priority.high,
            playSound: soundEnabled,
            enableVibration: vibrationEnabled,
            icon: '@mipmap/ic_launcher',
          ),
          iOS: DarwinNotificationDetails(
            // Custom chime — requires gixbee_alert.wav added to the Runner
            // bundle in Xcode; iOS silently falls back to the default tone
            // until it is.
            sound: soundEnabled ? 'gixbee_alert.wav' : null,
            presentAlert: true,
            presentBadge: true,
            presentSound: soundEnabled,
          ),
        ),
        payload: payload,
      );

      handler(message);
    });
  }

  /// Listen for notification taps when app is in the BACKGROUND.
  /// Called when user taps the system tray notification.
  StreamSubscription<RemoteMessage> addClickListener(
    void Function(RemoteMessage message) handler,
  ) =>
      FirebaseMessaging.onMessageOpenedApp.listen(handler);

  static Map<String, String> _localPayload(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      return Uri.splitQueryString(raw);
    } on FormatException {
      return const {};
    } on ArgumentError {
      return const {};
    }
  }

  static RemoteMessage? localHiringLaunch(String? payload) {
    final data = _localPayload(payload);
    return hiringLaunchTypes.contains(data['type'])
        ? RemoteMessage(data: data)
        : null;
  }

  /// A foreground banner can still be in the tray after process death.
  /// Firebase only reports taps on the notifications it displayed itself.
  Future<RemoteMessage?> getInitialMessage() async {
    if (_checkedLaunch) return null;
    _checkedLaunch = true;
    final message = await _messaging.getInitialMessage();
    if (message != null || kIsWeb) return message;
    final launch = await _localNotifications.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp != true) return null;
    return localHiringLaunch(launch?.notificationResponse?.payload);
  }
}
