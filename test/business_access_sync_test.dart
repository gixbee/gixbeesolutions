import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/home/active_booking_card.dart';
import 'package:gixbee/features/home/home_screen.dart';
import 'package:gixbee/features/home/home_sections.dart';
import 'package:gixbee/features/jobs/pro_skill_provider.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/features/worker/worker_instant_eligibility.dart';
import 'package:gixbee/main_wrapper.dart';
import 'package:gixbee/repositories/advertisement_repository.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/repositories/profile_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/location_service.dart';
import 'package:gixbee/services/notification_service.dart';
import 'package:gixbee/services/socket_service.dart';
import 'package:gixbee/shared/models/user.dart';

class _Socket extends SocketService {
  final hints = StreamController<Map<String, dynamic>>.broadcast();
  final connections = StreamController<bool>.broadcast();

  @override
  Stream<Map<String, dynamic>> get notifications => hints.stream;
  @override
  Stream<bool> get connectionChanges => connections.stream;
  @override
  void connect(String token) {}
}

class _Location extends Fake implements LocationService {
  @override
  Future<String?> gpsBlockReason() async => null;
}

class _Push extends Fake implements NotificationService {
  final messages = StreamController<RemoteMessage>.broadcast();

  @override
  Future<void> initialize({
    void Function(Map<String, String>)? onLocalNotificationTap,
  }) async {}

  @override
  Future<String?> getDeviceToken() async => null;
  @override
  Future<RemoteMessage?> getInitialMessage() async => null;
  @override
  StreamSubscription<String> onTokenRefresh(void Function(String) handler) =>
      const Stream<String>.empty().listen(handler);
  @override
  StreamSubscription<RemoteMessage> addClickListener(
          void Function(RemoteMessage) handler) =>
      const Stream<RemoteMessage>.empty().listen(handler);
  @override
  StreamSubscription<RemoteMessage> addForegroundListener(
    void Function(RemoteMessage) handler, {
    required bool Function(RemoteMessage) accepts,
  }) =>
      messages.stream.where(accepts).listen(handler);
}

void main() {
  testWidgets(
      'status hints and reconnect refresh both sides without navigating',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({'gixbee_auth_token': 'test'});
    final socket = _Socket();
    final push = _Push();
    addTearDown(socket.hints.close);
    addTearDown(socket.connections.close);
    addTearDown(push.messages.close);
    var owners = 0, access = 0, roster = 0;
    final container = ProviderContainer(overrides: [
      socketServiceProvider.overrideWithValue(socket),
      notificationServiceProvider.overrideWithValue(push),
      currentUserProvider.overrideWith((_) => User(id: 'user', phone: 'test')),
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
      notificationsProvider.overrideWith((_) async => []),
      myBusinessesProvider.overrideWith((_) async {
        owners++;
        return [];
      }),
      myOperatorAccessProvider.overrideWith((_) async {
        access++;
        return [];
      }),
      businessOperatorsProvider('unit').overrideWith((_) async {
        roster++;
        return [];
      }),
    ]);
    addTearDown(container.dispose);
    container.listen(myBusinessesProvider, (_, __) {});
    container.listen(myOperatorAccessProvider, (_, __) {});
    container.listen(businessOperatorsProvider('unit'), (_, __) {});
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: MainWrapper()),
    ));
    await tester.pumpAndSettle();
    socket.connections.add(true);
    push.messages.add(const RemoteMessage(
        data: {'type': 'business_status', 'recipientId': 'other'}));
    await tester.pumpAndSettle();
    expect((owners, access, roster), (1, 1, 1));

    socket.hints.add({'_event': 'business_status'});
    await tester.pumpAndSettle();
    expect((owners, access, roster), (2, 2, 2));
    push.messages.add(const RemoteMessage(
        data: {'type': 'business_status', 'recipientId': 'user'}));
    await tester.pumpAndSettle();
    expect((owners, access, roster), (3, 3, 3));

    socket.connections.add(false);
    socket.connections.add(true);
    await tester.pumpAndSettle();
    socket.connections.add(true);
    await tester.pumpAndSettle();
    expect((owners, access, roster), (4, 4, 4));
    expect(find.byType(HomeScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(socket.hints.hasListener, isFalse);
    expect(socket.connections.hasListener, isFalse);
    expect(push.messages.hasListener, isFalse);
  });
}
