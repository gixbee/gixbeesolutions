import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/home/active_booking_card.dart';
import 'package:gixbee/features/home/home_screen.dart';
import 'package:gixbee/features/home/home_sections.dart';
import 'package:gixbee/features/jobs/find_job_module.dart';
import 'package:gixbee/features/jobs/pro_skill_provider.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/features/worker/worker_instant_eligibility.dart';
import 'package:gixbee/main_wrapper.dart';
import 'package:gixbee/repositories/advertisement_repository.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/repositories/profile_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/hiring_offer_refresh.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/services/location_service.dart';
import 'package:gixbee/services/notification_service.dart';
import 'package:gixbee/services/socket_service.dart';
import 'package:gixbee/shared/models/user.dart';

import 'recording_journey_tracker.dart';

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
  final taps = StreamController<RemoteMessage>.broadcast();
  RemoteMessage? initial;
  Future<String?>? token;
  void Function(Map<String, String>)? localTap;

  @override
  Future<void> initialize({
    void Function(Map<String, String>)? onLocalNotificationTap,
  }) async {
    localTap = onLocalNotificationTap;
  }

  @override
  Future<String?> getDeviceToken() => token ?? Future.value();
  @override
  Future<RemoteMessage?> getInitialMessage() async => initial;
  @override
  StreamSubscription<String> onTokenRefresh(void Function(String) handler) =>
      const Stream<String>.empty().listen(handler);
  @override
  StreamSubscription<RemoteMessage> addClickListener(
          void Function(RemoteMessage) handler) =>
      taps.stream.listen(handler);
  @override
  StreamSubscription<RemoteMessage> addForegroundListener(
    void Function(RemoteMessage) handler, {
    required bool Function(RemoteMessage) accepts,
  }) =>
      messages.stream.where(accepts).listen(handler);
}

void main() {
  testWidgets('offer and invitation taps reach the correct Find a Job tab',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({'gixbee_auth_token': 'test'});
    final token = Completer<String?>();
    final user = Completer<User?>();
    const offer = {'type': 'hiring_offer', 'recipientId': 'user'};
    final socket = _Socket();
    final push = _Push()
      ..token = token.future
      ..initial = const RemoteMessage(data: {...offer, 'requestId': 'launch'});
    addTearDown(socket.hints.close);
    addTearDown(socket.connections.close);
    addTearDown(push.messages.close);
    addTearDown(push.taps.close);
    final calls = <String>[];
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
        calls.add(o.path);
        h.resolve(Response(
          requestOptions: o,
          data: o.path == '/hiring/my-applications' ||
                  o.path == '/hiring/match/offers'
              ? []
              : {'items': [], 'total': 0},
        ));
      }));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        socketServiceProvider.overrideWithValue(socket),
        notificationServiceProvider.overrideWithValue(push),
        currentUserProvider.overrideWith((_) => user.future),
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
        journeyTrackerProvider.overrideWithValue(RecordingJourneyTracker()),
        dioProvider.overrideWithValue(dio),
      ],
      child: const MaterialApp(home: MainWrapper()),
    ));

    Future<void> expectOffer(String request) async {
      await tester.pumpAndSettle();
      final module = find.byType(FindJobModule, skipOffstage: false);
      expect(tester.widget<FindJobModule>(module).focusRequestId, request);
      expect(calls, contains('/hiring/match/offers/$request'));
      Navigator.of(tester.element(module)).popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
    }

    await tester.pump();
    expect(find.byType(FindJobModule), findsNothing);
    user.complete(User(id: 'user', phone: 'test'));
    await expectOffer('launch');
    token.complete(null);
    push.taps.add(const RemoteMessage(data: {
      'type': 'hiring_offer',
      'recipientId': 'other',
      'requestId': 'ignored',
    }));
    await tester.pumpAndSettle();
    expect(find.byType(FindJobModule), findsNothing);
    expect(calls, isNot(contains('/hiring/match/offers/ignored')));
    push.taps.add(const RemoteMessage(data: {...offer, 'requestId': 'tray'}));
    await expectOffer('tray');
    push.localTap!({...offer, 'requestId': 'local'});
    await expectOffer('local');
    const invite = {'type': 'board_invite', 'recipientId': 'user'};
    push.taps.add(const RemoteMessage(data: {...invite, 'jobId': 'post'}));
    await tester.pumpAndSettle();
    final module = find.byType(FindJobModule);
    final target = tester.widget<FindJobModule>(module);
    expect(target.initialIndex, 1);
    expect(target.showInvitations, isTrue);
    expect(target.focusInvitationJobId, 'post');
    expect(calls, contains('/hiring/match/offers'));
    Navigator.of(tester.element(module)).pop();
    await tester.pumpAndSettle();
    push.localTap!(invite);
    await tester.pumpAndSettle();
    final legacy = tester.widget<FindJobModule>(module);
    expect(legacy.initialIndex, 1);
    expect(legacy.showInvitations, isTrue);
    expect(legacy.focusInvitationJobId, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'status hints and reconnect refresh both sides without navigating',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({'gixbee_auth_token': 'test'});
    final socket = _Socket();
    final push = _Push();
    addTearDown(socket.hints.close);
    addTearDown(socket.connections.close);
    addTearDown(push.messages.close);
    addTearDown(push.taps.close);
    var owners = 0, access = 0, roster = 0;
    var dashboardReads = 0, inboxReads = 0;
    final container = ProviderContainer(overrides: [
      socketServiceProvider.overrideWithValue(socket),
      notificationServiceProvider.overrideWithValue(push),
      currentUserProvider.overrideWith((_) => User(id: 'user', phone: 'test')),
      locationServiceProvider.overrideWithValue(_Location()),
      selectedLocationProvider
          .overrideWith((_) => (lat: 10.1, lng: 76.3, address: 'Town')),
      workerShellDashboardProvider.overrideWith((_) async {
        dashboardReads++;
        return null;
      }),
      activeBookingProvider.overrideWith((_) async => null),
      proTradesProvider.overrideWith((_) async => []),
      homeAdvertisementsProvider.overrideWith((_) => []),
      dealsProvider.overrideWith(
          (_) => const AsyncData((incomplete: false, items: <DealEntry>[]))),
      userStatsProvider.overrideWith((_) async => {}),
      notificationsProvider.overrideWith((_) async {
        inboxReads++;
        return [];
      }),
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
    container.listen(notificationsProvider, (_, __) {});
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

    final initialReads = dashboardReads;
    final initialInbox = inboxReads;
    push.messages.add(const RemoteMessage(data: {'type': 'worker_job_access'}));
    push.messages.add(const RemoteMessage(
        data: {'type': 'worker_job_access', 'recipientId': 'other'}));
    await tester.pumpAndSettle();
    expect((dashboardReads, inboxReads), (initialReads, initialInbox));
    socket.hints.add({'_event': 'worker_job_access', 'enabled': false});
    await tester.pumpAndSettle();
    expect((dashboardReads, inboxReads), (initialReads + 1, initialInbox));
    socket.hints.add({'_event': 'worker_job_access', 'enabled': true});
    await tester.pumpAndSettle();
    expect((dashboardReads, inboxReads), (initialReads + 2, initialInbox + 1));
    push.messages.add(const RemoteMessage(
        data: {'type': 'worker_job_access', 'recipientId': 'user'}));
    await tester.pumpAndSettle();
    expect((dashboardReads, inboxReads), (initialReads + 3, initialInbox + 2));
    final offers = <HiringOfferRefresh>[];
    container.listen(
        hiringOfferRefreshProvider, (_, hint) => offers.add(hint!));
    const offer = {'type': 'hiring_offer', 'requestId': 'driver'};
    push.messages
        .add(const RemoteMessage(data: {...offer, 'recipientId': 'other'}));
    await tester.pumpAndSettle();
    expect(offers, isEmpty);
    push.messages
        .add(const RemoteMessage(data: {...offer, 'recipientId': 'user'}));
    await tester.pumpAndSettle();
    expect(offers.single.requestId, 'driver');
    const hint = {'_event': 'hiring_offer', 'requestId': 'driver'};
    socket.hints.add(hint);
    socket.hints.add({...hint, 'closed': true});
    await tester.pumpAndSettle();
    expect(offers.map((e) => e.closed), [false, true]);
    socket.connections.add(false);
    socket.connections.add(true);
    await tester.pumpAndSettle();
    expect(offers.last.requestId, isNull);
    final refreshes = offers.length;
    push.messages.add(const RemoteMessage(data: {
      'type': 'board_invite',
      'recipientId': 'user',
      'jobId': 'post'
    }));
    await tester.pumpAndSettle();
    expect(offers, hasLength(refreshes + 1));
    expect(offers.last.requestId, isNull);
    expect(find.byType(FindJobModule), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(socket.hints.hasListener, isFalse);
    expect(socket.connections.hasListener, isFalse);
    expect(push.messages.hasListener, isFalse);
  });
}
