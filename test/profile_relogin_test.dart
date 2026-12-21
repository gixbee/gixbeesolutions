import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/core/navigator_key.dart';
import 'package:gixbee/features/auth/otp_screen.dart';
import 'package:gixbee/features/home/active_booking_card.dart';
import 'package:gixbee/features/home/home_screen.dart';
import 'package:gixbee/features/home/home_sections.dart';
import 'package:gixbee/features/jobs/pro_skill_provider.dart';
import 'package:gixbee/features/onboarding/welcome_screen.dart';
import 'package:gixbee/features/profile/profile_screen.dart';
import 'package:gixbee/features/worker/worker_instant_eligibility.dart';
import 'package:gixbee/repositories/advertisement_repository.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/profile_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/location_service.dart';
import 'package:gixbee/services/notification_service.dart';
import 'package:gixbee/services/socket_service.dart';

class _Socket extends SocketService {
  @override
  void connect(String token) {}
}

class _Location extends Fake implements LocationService {
  @override
  Future<String?> gpsBlockReason() async => null;
}

class _Notifications extends Fake implements NotificationService {
  @override
  Future<String?> getDeviceToken() async => null;

  // Keep platform notification setup out of the navigation test.
  @override
  Future<void> initialize({
    void Function(Map<String, String>)? onLocalNotificationTap,
  }) =>
      Completer<void>().future;
}

void main() {
  testWidgets('Home avatar opens Profile after signing out and back in',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var account = (id: 'u1', phone: '9999999999', name: 'Ada');
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      final data = switch (options.path) {
        '/auth/verify-otp' => {'accessToken': 'test-${account.id}'},
        '/users/me/access' => {'restrictions': []},
        '/auth/profile' => {
            'id': account.id,
            'phone': account.phone,
            'name': account.name,
          },
        _ => throw StateError('Unexpected request ${options.path}'),
      };
      handler.resolve(Response(requestOptions: options, data: data));
    }));
    addTearDown(dio.close);

    // Rebuilding the provider scope between logins would hide stale tab state.
    await tester.pumpWidget(ProviderScope(
      overrides: [
        dioProvider.overrideWithValue(dio),
        socketServiceProvider.overrideWithValue(_Socket()),
        notificationServiceProvider.overrideWithValue(_Notifications()),
        locationServiceProvider.overrideWithValue(_Location()),
        selectedLocationProvider
            .overrideWith((_) => (lat: 10.1, lng: 76.3, address: 'Town')),
        workerShellDashboardProvider.overrideWith((_) async => null),
        activeBookingProvider.overrideWith((_) async => null),
        proTradesProvider.overrideWith((_) async => []),
        homeAdvertisementsProvider.overrideWith((_) => []),
        dealsProvider.overrideWith(
            (_) => const AsyncData((incomplete: false, items: <DealEntry>[]))),
        userStatsProvider.overrideWith((_) async => {}),
      ],
      child: MaterialApp(
        navigatorKey: rootNavigatorKey,
        home: const WelcomeScreen(),
      ),
    ));

    Future<void> signInAndOpenProfile() async {
      rootNavigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => OtpScreen(phone: account.phone, initialOtp: '123456'),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);
      await tester.tap(find.byTooltip('Open profile'));
      await tester.pumpAndSettle();
      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(find.text(account.name), findsOneWidget);
    }

    Future<void> signOut() async {
      final button = find.text('Sign Out');
      await tester.ensureVisible(button);
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      // Welcome has a continuous animation, so pump through device cleanup
      // and the route transition without waiting for the screen to settle.
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(WelcomeScreen), findsOneWidget);
    }

    await signInAndOpenProfile();
    await signOut();
    await signInAndOpenProfile();

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);

    await signOut();
    account = (id: 'u2', phone: '8888888888', name: 'Grace');
    await signInAndOpenProfile();
    expect(find.text('Ada'), findsNothing);
  });
}
