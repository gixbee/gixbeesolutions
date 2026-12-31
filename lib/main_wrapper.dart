import 'shared/widgets/module_route.dart';
import 'dart:async';
import 'dart:convert';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'services/debug_log_service.dart';
import 'services/location_bootstrap.dart';
import 'services/location_service.dart';
import 'core/config/app_strings.dart';
import 'theme.dart';
import 'features/home/home_screen.dart';
import 'features/home/active_booking_card.dart';
import 'features/messages/messages_list_screen.dart';
import 'features/notifications/notifications_screen.dart';
import 'features/business/business_transfer_screen.dart';
import 'features/business/business_unit_dashboard.dart';
import 'repositories/business_repository.dart' show invalidateBusinessAccess;
import 'features/profile/profile_screen.dart';
import 'features/jobs/booking_detail_screen.dart';
import 'features/activity/activity_screen.dart';
import 'features/jobs/find_job_module.dart';
import 'features/jobs/matched_job_actions.dart' show refreshCandidateOffers;
import 'features/business/hiring_requests_screen.dart';
import 'features/business/hiring_pipeline_screen.dart';
import 'features/events/event_plan_detail_screen.dart';
import 'features/jobs/hiring_progress_screen.dart';
import 'features/rentals/my_rentals_screen.dart';
import 'features/rentals/owner_rentals_screen.dart';
import 'features/booking/incoming_job_screen.dart';
import 'features/booking/voice_call_screen.dart';
import 'features/billing/job_pack_screen.dart';
import 'services/voice_call_controller.dart';
import 'features/jobs/pro_skill_provider.dart';
import 'features/profile/addresses/address_picker_bottom_sheet.dart';
import 'features/worker/worker_availability_fab.dart';
import 'features/worker/worker_instant_eligibility.dart';
import 'features/worker/worker_live_presence.dart';
import 'features/worker/worker_live_toggle.dart';
import 'repositories/matching_repository.dart';
import 'repositories/worker_repository.dart';
import 'repositories/auth_repository.dart';
import 'repositories/booking_repository.dart';
import 'repositories/booking_status_provider.dart';
import 'repositories/chat_repository.dart' show chatRepositoryProvider;
import 'services/auth_token_service.dart';
import 'services/hiring_offer_refresh.dart';
import 'services/notification_service.dart';
import 'services/socket_service.dart';
import 'shared/widgets/dribbble_background.dart';
import 'core/main_tab_provider.dart';

/// Push `data.type` values that mean "this booking changed" — every one of
/// them should refresh the booking lists and the live status stream.
/// `new_booking` is excluded: it opens the incoming-job screen instead.
const _bookingStateTypes = {
  'booking_accepted',
  'booking_assigned',
  'booking_reassigned_away',
  'booking_cancelled',
  'booking_status_update',
  'booking_search_expanded',
  'worker_arrived',
  'job_complete',
  'cancel_requested',
  'cancel_declined',
  'worker_no_progress',
  'late_cancel_compensation_paid',
  'dispute_resolved',
};

class MainWrapper extends ConsumerStatefulWidget {
  const MainWrapper({super.key});

  @override
  ConsumerState<MainWrapper> createState() => _MainWrapperState();
}

class _MainWrapperState extends ConsumerState<MainWrapper>
    with WidgetsBindingObserver {
  StreamSubscription? _notifSub; // AUDIT FIX: was leaked (never cancelled)
  StreamSubscription<bool>? _accessConnectionSub;
  StreamSubscription<Map<String, dynamic>>? _jobDeliverySub;
  StreamSubscription? _voiceSub;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _foregroundSub;
  StreamSubscription<RemoteMessage>? _clickSub;
  late final int _session;

  bool get _hasSession => mounted && !_sessionExitStarted &&
      ref.read(authTokenServiceProvider).session == _session;

  bool _acceptsPush(Map<String, dynamic> data) {
    if (!_hasSession) return false;
    final recipient = data['recipientId'];
    // Older push types may omit a recipient. A job access notice is personal.
    if (recipient == null) return data['type'] != 'worker_job_access';
    return recipient == ref.read(currentUserProvider).value?.id;
  }

  /// One-shot guard for the first-run location prompt (Swiggy pattern).
  bool _locationPromptShown = false;

  /// Tracks booking IDs already shown — prevents duplicate popups from
  /// FCM, socket, and HTTP reconciliation firing for the same booking.
  final Set<String> _shownBookingIds = {};

  /// Worker declined / dismissed these — never re-open via HTTP/FCM/socket
  /// for the rest of this session (backend also drops Redis pending).
  final Set<String> _declinedBookingIds = {};

  /// True while IncomingJobScreen is on the navigator stack — blocks stacked
  /// duplicate pushes from socket + FCM racing.
  bool _incomingJobOpen = false;

  /// Body screens, indexed by [mainTabIndexProvider]. Eligible workers get a center
  /// availability FAB (online/offline toggle); others see four even tabs.
  /// Tab order: Home · Activity · Messages · Profile.
  final List<Widget> _screens = [
    const HomeScreen(),
    const ActivityScreen(),
    const MessagesListScreen(),
    const ProfileScreen(),
  ];

  void _goToTab(int index) {
    if (!_hasSession) return;
    unawaited(() async {
      final authed = await ref.read(authTokenServiceProvider).hasToken();
      if (!_hasSession) return;
      if (!authed) {
        _forceSessionEnd();
        return;
      }
      ref.read(mainTabIndexProvider.notifier).state = index;
    }());
  }

  bool _sessionExitStarted = false;

  /// Leave the shell entirely (no bottom nav / Go Live) on sign-out or expiry.
  void _forceSessionEnd() {
    // A sign-out already handled by the repository changes the session before
    // notifying this shell. Don't run its cleanup again or replace a new login.
    if (!_hasSession) return;
    _sessionExitStarted = true;
    unawaited(forceLogoutToWelcomeFromWidget(ref));
  }

  /// Soft check used on resume/tab — only exit when there is truly no token.
  void _kickToWelcomeIfLoggedOut() {
    unawaited(() async {
      final authed = await ref.read(authTokenServiceProvider).hasToken();
      if (authed || !mounted) return;
      _forceSessionEnd();
    }());
  }

  @override
  void initState() {
    super.initState();
    _session = ref.read(authTokenServiceProvider).session;
    // Observe app lifecycle to reconcile offers received while backgrounded.
    WidgetsBinding.instance.addObserver(this);
    // Use addPostFrameCallback so ref is safe to use after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_hasSession) return;
      _initSocket();
      _initNotifications();
      _checkWorkerPendingOnce();
      // Location chain: restore last pick, else GPS auto-detect + nearest
      // serviceable city. Device GPS is gated app-wide by LocationRequiredHost;
      // this picker is only a fallback when GPS is on but no pin was saved.
      ensureLocationInitialized(ref).then((_) async {
        if (!mounted) return;
        final blocked =
            await ref.read(locationServiceProvider).gpsBlockReason();
        if (!mounted || blocked != null) return;
        if (ref.read(selectedLocationProvider) == null) {
          _promptLocationPicker();
        }
      });
      // CACHE WARM (client bug: Instant Help showed a ~4s blank grid on
      // first open): kick the trades-master fetch NOW, at app start. The
      // provider keepAlives for 10 min, so the grid is already populated
      // when the user reaches it — the skeleton only ever shows on a truly
      // cold cache with a slow connection.
      ref.read(proTradesProvider);
      unawaited(refreshWorkerAvailabilityFromServerWidget(ref));
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notifSub?.cancel();
    _accessConnectionSub?.cancel();
    _jobDeliverySub?.cancel();
    _voiceSub?.cancel();
    _tokenSub?.cancel();
    _foregroundSub?.cancel();
    _clickSub?.cancel();
    super.dispose();
  }

  /// Socket + FCM are primary. On resume, perform one HTTP reconciliation for
  /// offers delivered while the app was suspended.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      _kickToWelcomeIfLoggedOut();
      unawaited(_reconcilePendingBookings());
      unawaited(refreshWorkerAvailabilityFromServerWidget(ref));
      ref.invalidate(myBookingsProvider);
      invalidateBusinessAccess(ref);
      ref.invalidate(notificationsProvider);
    }
  }

  // ── Notification Initialization ─────────────────────────────────────────

  Future<void> _initNotifications() async {
    final notifService = ref.read(notificationServiceProvider);

    // STEP 1 — Initialize FCM listeners, Android channel, permission prompt.
    // This is called ONCE here. The _initialized guard in NotificationService
    // ensures it's a no-op if somehow called again.
    // Note: FirebaseMessaging.onBackgroundMessage was already registered in
    // main() before runApp() — NotificationService.initialize() does NOT
    // register it again.
    await notifService.initialize(
      onLocalNotificationTap: (payload) {
        unawaited(
          _handleNotificationData(payload, fromUserGesture: true),
        );
      },
    );

    // STEP 2 — Token registration can retry for several seconds. Register
    // listeners and handle the launch tap without waiting for the network.
    if (!_hasSession) return;
    unawaited(_syncFcmToken(notifService));

    // STEP 3 — Listen for token rotation by FCM (happens ~monthly)
    _tokenSub = notifService.onTokenRefresh((newToken) async {
      if (!_hasSession) return;
      try {
        await ref.read(authRepositoryProvider).registerFcmToken(newToken);
        debugPrint('[FCM] Token refreshed and re-registered with backend');
      } catch (e) {
        debugPrint('[FCM] Token refresh registration failed: $e');
      }
    });

    // STEP 4 — Foreground messages (app is open)
    _foregroundSub = notifService.addForegroundListener(
      _handleFcmMessage,
      accepts: (message) =>
          _acceptsPush(message.data) &&
          switch (message.data['type']) {
            'worker_job_access' =>
              ref.read(userAccessProvider).allows('earn_hourly'),
            'hiring_offer' || 'board_invite' =>
              ref.read(userAccessProvider).allows('find_job'),
            _ => true,
          },
    );

    // STEP 5 — Notification tap (app was in background)
    _clickSub = notifService.addClickListener(_handleNotificationTap);

    // STEP 6 — Already past the first frame. Waiting for another frame
    // could leave the launch tap unhandled until the user's next gesture.
    final initialMessage = await notifService.getInitialMessage();
    if (initialMessage != null && _hasSession) {
      _handleNotificationTap(initialMessage);
    }
  }

  Future<void> _syncFcmToken(NotificationService notifService) async {
    for (int attempt = 1; attempt <= 3; attempt++) {
      if (!_hasSession) return;
      try {
        final token = await notifService.getDeviceToken();
        if (token == null) return;
        if (!_hasSession) return;
        await ref.read(authRepositoryProvider).registerFcmToken(token);
        if (!_hasSession) return;
        ref.read(debugLogProvider.notifier).log('FCM token synced on start');
        return;
      } catch (e) {
        debugPrint('[FCM] Token sync attempt $attempt failed: $e');
        if (attempt < 3) {
          await Future.delayed(Duration(seconds: attempt * 2));
        }
      }
    }
  }

  // ── Socket ──────────────────────────────────────────────────────────────

  Future<void> _initSocket() async {
    final token = await ref.read(authTokenServiceProvider).getToken();
    if (token == null || !_hasSession) return;

    final socketService = ref.read(socketServiceProvider);
    _jobDeliverySub?.cancel();
    _jobDeliverySub = socketService.listenForJobDeliveries(
      currentUserId: () =>
          _hasSession ? ref.read(currentUserProvider).value?.id : null,
      acknowledge: (chatId, messageId) => ref
          .read(chatRepositoryProvider)
          .acknowledgeJobDelivery(chatId, messageId),
    );
    socketService.connect(token);

    // Join personal chat room so the server can push `new_message` events.
    final user = await ref.read(currentUserProvider.future);
    if (!_hasSession) return;
    if (user != null) socketService.joinUserRoom(user.id);

    // A revocation or invitation may have arrived while disconnected.
    // Socket.IO can report both reconnect and connect for the same recovery.
    _accessConnectionSub?.cancel();
    _accessConnectionSub = socketService.connectionChanges
        .distinct()
        .skipWhile((connected) => connected)
        .listen((connected) {
      if (!connected || !mounted || !_hasSession) return;
      invalidateBusinessAccess(ref);
      refreshCandidateOffers(ref);
      ref.invalidate(hiringRequestsProvider);
      ref.invalidate(hiringRequestDetailProvider);
      // Recover restrictions missed while offline without fetching a worker
      // profile for customers on every reconnect.
      if (ref.read(workerShellDashboardProvider).value != null ||
          ref.exists(goLiveDashboardProvider)) {
        unawaited(handleWorkerJobAccessNotification(
          context,
          ref,
          fromUserGesture: false,
        ));
      }
    });

    _notifSub?.cancel();
    _notifSub = socketService.notifications.listen((data) {
      if (!_hasSession) return;
      final event = data['_event'] as String?;
      final id = data['id'] as String?;

      if (event == 'business_status') {
        invalidateBusinessAccess(ref, businessId: data['businessId']?.toString());
        ref.invalidate(notificationsProvider);
      } else if (event == 'hiring_offer') {
        if (!ref.read(userAccessProvider).allows('find_job')) return;
        final closed = data['closed'] == true;
        refreshHiringOffers(ref,
            requestId: data['requestId']?.toString(), closed: closed);
        if (!closed) ref.invalidate(notificationsProvider);
      } else if (event == 'hiring_request') {
        if (ref.read(userAccessProvider).allows('hire_service')) {
          ref.invalidate(hiringRequestsProvider);
          final requestId = data['requestId']?.toString();
          if (requestId != null) {
            ref.invalidate(hiringRequestDetailProvider(requestId));
          } else {
            ref.invalidate(hiringRequestDetailProvider);
          }
        }
      } else if (event == 'hiring_application') {
        if (ref.read(userAccessProvider).allows('find_job')) {
          refreshCandidateOffers(ref);
        }
      } else if (event == 'worker_job_access') {
        if (!ref.read(userAccessProvider).allows('earn_hourly')) return;
        ref.invalidate(workerShellDashboardProvider);
        if (data['enabled'] == true) ref.invalidate(notificationsProvider);
      } else if (event == 'new_booking_request') {
        if (id != null &&
            !_shownBookingIds.contains(id) &&
            !_declinedBookingIds.contains(id)) {
          ref.read(debugLogProvider.notifier).log('[SOURCE: SOCKET] Incoming job $id');
          unawaited(_showIncomingJobScreen(data));
        }
      } else if (_bookingStateTypes.contains(event)) {
        // The live status stream consumes these directly; the lists and the
        // home active-job card need an explicit refresh.
        ref.invalidate(myBookingsProvider);
        ref.invalidate(activeBookingProvider);
        if (event == 'booking_accepted' && mounted) _goToTab(0);
      }
    });

    _voiceSub?.cancel();
    _voiceSub = socketService.voiceCalls.listen((data) {
      final event = data['_event'] as String?;
      if (event == 'voice_call_invite' && mounted) {
        unawaited(_presentIncomingVoiceCall(data));
      }
    });
  }

  Future<void> _presentIncomingVoiceCall(Map<String, dynamic> invite) async {
    if (!mounted) return;
    final ctrl = ref.read(voiceCallControllerProvider);
    if (ctrl.phase != VoiceCallPhase.idle &&
        ctrl.phase != VoiceCallPhase.ended) {
      return;
    }
    // A delayed push can predate a block or reassignment. Only ring for a
    // currently accessible booking and use its server-side participant role.
    final id = invite['bookingId']?.toString();
    if (id == null || id.isEmpty) return;
    final booking = await ref.read(bookingRepositoryProvider).getBookingById(id);
    if (!mounted || booking == null ||
        (ctrl.phase != VoiceCallPhase.idle &&
            ctrl.phase != VoiceCallPhase.ended)) {
      return;
    }
    final userId = ref.read(currentUserProvider).value?.id;
    final operator = booking['operator'];
    final operatorId = booking['operatorId'] ?? (operator is Map ? operator['id'] : null);
    final isWorker = userId != null && userId == operatorId;
    if (!ref.read(userAccessProvider).allows(isWorker ? 'earn_hourly' : 'instant_help')) return;
    await VoiceCallScreen.showIncoming(context, invite: invite, isWorker: isWorker);
  }

  // ── One-shot worker queue reconciliation (FCM + Socket fallback) ────────

  Future<void> _checkWorkerPendingOnce() async {
    // await .future to get the resolved value — .value is null at initState time
    final user = await ref.read(currentUserProvider.future);
    if (mounted && user?.isWorker == true) {
      await _reconcilePendingBookings();
    }
  }

  Future<void> _reconcilePendingBookings() async {
    if (!ref.read(userAccessProvider).allows('earn_hourly')) return;
    try {
      final pending =
          await ref.read(bookingRepositoryProvider).getPendingBookings();
      for (final booking in pending) {
        final id = booking['id'] as String?;
        if (id != null &&
            !_shownBookingIds.contains(id) &&
            !_declinedBookingIds.contains(id)) {
          ref
              .read(debugLogProvider.notifier)
              .log('[SOURCE: HTTP_RECONCILE] Incoming job $id');
          await _showIncomingJobScreen(
            Map<String, dynamic>.from(booking as Map),
          );
        }
      }
    } catch (_) {
      // Silent — FCM is the primary delivery channel
    }
  }

  // ── FCM Message Handlers ─────────────────────────────────────────────────

  void _handleFcmMessage(RemoteMessage message) {
    unawaited(_handleNotificationData(
      message.data.map((k, v) => MapEntry(k, '$v')),
      notificationTitle: message.notification?.title,
      fromUserGesture: false,
    ));
  }

  void _handleNotificationTap(RemoteMessage message) {
    unawaited(_handleNotificationData(
      message.data.map((k, v) => MapEntry(k, '$v')),
      notificationTitle: message.notification?.title,
      fromUserGesture: true,
    ));
  }

  Future<void> _handleNotificationData(
    Map<String, String> data, {
    String? notificationTitle,
    bool fromUserGesture = false,
  }) async {
    // A launch tap may arrive during a profile refresh. Wait for the account
    // before checking the recipient, and reject taps from a previous session.
    if (fromUserGesture &&
        hiringLaunchTypes.contains(data['type']) &&
        _hasSession &&
        ref.read(currentUserProvider).isLoading) {
      try {
        await ref.read(currentUserProvider.future);
      } catch (_) {
        return;
      }
    }
    if (!mounted || !_acceptsPush(data)) return;
    ref.invalidate(notificationsProvider);
    final type = data['type'];
    final bookingId = data['bookingId'];

    if (data['audience'] != 'employer' &&
        applicationNotificationTypes.contains(type) &&
        ref.read(userAccessProvider).allows('find_job')) {
      // Refresh mounted candidate lists even when the notification isn't tapped.
      refreshHiringOffers(ref);
    }

    if (type == 'worker_job_access') {
      await handleWorkerJobAccessNotification(
        context,
        ref,
        fromUserGesture: fromUserGesture,
      );
      return;
    }

    if (type == 'business_transfer') {
      await handleBusinessTransferNotification(
        context,
        ref,
        fromUserGesture: fromUserGesture,
        businessId: data['businessId'],
      );
      return;
    }

    if (type == 'business_status') {
      invalidateBusinessAccess(ref);
      if (fromUserGesture) {
        await Navigator.push(context, ModuleRoute.business(
          builder: (_) => const BusinessUnitDashboard(),
        ));
      }
      return;
    }

    if (type == 'new_booking') {
      if (fromUserGesture && !allowModuleAccess(context, ref, 'earn_hourly')) return;
      // Dedup auto-delivery only. Taps always open the popup — workers often
      // see the tray banner while backgrounded and expect the accept screen.
      // Never reopen after this worker already declined/dismissed.
      if (bookingId != null && _declinedBookingIds.contains(bookingId)) {
        debugPrint('[FCM] Skipping declined booking $bookingId');
        return;
      }
      if (!fromUserGesture &&
          bookingId != null &&
          _shownBookingIds.contains(bookingId)) {
        debugPrint('[FCM] Skipping duplicate auto-popup for $bookingId');
        return;
      }

      ref
          .read(debugLogProvider.notifier)
          .log('[SOURCE: FCM] Incoming job $bookingId');

      await _showIncomingJobScreen({
        'id': bookingId,
        'skill': data['skill'] ?? 'General Help',
        'customer_name': () {
          final name = data['customer_name']?.toString().trim() ?? '';
          if (name.isNotEmpty) return name;
          return notificationTitle ?? AppStrings.fcmDefaultTitle;
        }(),
        'serviceLocation': data['serviceLocation'] ?? '',
        // Coords → the "· 2.3 km away" line on the incoming card. Empty
        // strings parse to null and the card just omits the distance.
        'serviceLat': data['serviceLat'] ?? '',
        'serviceLng': data['serviceLng'] ?? '',
        // Server timestamp → wall-clock accept deadline (createdAt + 90s).
        // Without it the card restarted a full window on FCM open.
        'createdAt': data['createdAt'] ?? '',
        'notifiedAt': data['notifiedAt'] ?? '',
        'amount': double.tryParse(data['amount'] ?? '0') ?? 0.0,
        'description': data['description'] ?? '',
        'preferredLanguages': _parseFcmLanguages(data['preferredLanguages']),
      });
      return;
    }

    if (type == 'voice_call' && bookingId != null) {
      await _presentIncomingVoiceCall({
        'bookingId': bookingId,
        'callId': data['callId'],
        'callerId': data['callerId'],
        'callerName': data['callerName'] ?? notificationTitle ?? 'Incoming call',
      });
      return;
    }

    if (type == 'rental_request' || type == 'rental_status') {
      if (fromUserGesture && mounted) {
        final id = data['reservationId'];
        await Navigator.push(context, MaterialPageRoute(builder: (_) =>
          data['audience'] == 'owner' || type == 'rental_request'
              ? AccessGuard(
                  scope: 'business',
                  child: OwnerRentalsScreen(initialReservationId: id, showRequests: true))
              : MyRentalsScreen(initialReservationId: id)));
      }
      return;
    }
    // Smart Hiring deep links
    final application = candidateApplicationTarget(data);
    if (application != null) {
      if (fromUserGesture) {
        FindJobModule.applicationOpener(context)(application.id);
      }
      return;
    }
    if (type == 'hiring_progress') {
      final interestId = data['interestId'];
      if (!fromUserGesture || interestId == null || interestId.isEmpty) return;
      // Older pushes omitted the role. Resolve ownership with the API before
      // choosing the employer workflow or the candidate Applications tab.
      if (data['audience'] != 'employer') {
        try {
          final details = await ref.read(matchingRepositoryProvider)
              .applicationProgress(interestId);
          if (!_acceptsPush(data) || !mounted) return;
          if (details['isEmployer'] != true) {
            FindJobModule.applicationOpener(context)(interestId);
            return;
          }
        } catch (_) {
          if (mounted && _acceptsPush(data)) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Could not open this application. Please try again.')),
            );
          }
          return;
        }
      }
      await Navigator.push(context, ModuleRoute.hireService(
        builder: (_) => HiringProgressScreen(interestId: interestId),
      ));
      return;
    }
    if (type == 'event_enquiry' || type == 'event_quote' || type == 'event_update') {
      final planId = data['planId'];
      if (fromUserGesture && mounted && planId != null && planId.isNotEmpty) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => EventPlanDetailScreen(planId: planId)));
      }
      return;
    }
    if (type == 'board_application') {
      final jobId = data['jobId'];
      if (fromUserGesture && data['audience'] == 'employer' &&
          jobId != null && jobId.isNotEmpty) {
        await Navigator.push(
          context,
          ModuleRoute.hireService(
            builder: (_) => HiringPipelineScreen(jobId: jobId, jobTitle: 'Applications'),
          ),
        );
      }
      return;
    }
    if (type == 'hiring_offer') {
      if (fromUserGesture) {
        await openHiringOffer(context, data['requestId']);
      } else {
        refreshHiringOffers(ref, requestId: data['requestId']);
      }
      return;
    }
    if (type == 'board_invite') {
      if (data['audience'] == 'employer') return;
      if (fromUserGesture) {
        await FindJobModule.openInvitations(context, jobId: data['jobId']);
      } else if (ref.read(userAccessProvider).allows('find_job')) {
        refreshHiringOffers(ref);
      }
      return;
    }
    if (type == 'hiring_delivered' || type == 'hiring_guarantee_failed') {
      ref.invalidate(hiringRequestsProvider);
      final changed = data['requestId'];
      if (changed != null && changed.isNotEmpty) {
        ref.invalidate(hiringRequestDetailProvider(changed));
      }
      if (fromUserGesture && mounted) {
        final requestId = data['requestId'];
        if (requestId != null && requestId.isNotEmpty) {
          await Navigator.push(
            context,
            ModuleRoute.hireService(
              builder: (_) =>
                  HiringRequestDetailScreen(requestId: requestId),
            ),
          );
        } else {
          await Navigator.push(
            context,
            ModuleRoute.hireService(builder: (_) => const HiringRequestsScreen()),
          );
        }
      }
      return;
    }

    if (_bookingStateTypes.contains(type)) {
      // Everything that moves a booking forward: refresh the lists and make
      // the live status stream re-poll now. Previously only `booking_accepted`
      // was handled, so a push that arrived while the socket was down (or
      // while backgrounded) left the open screen waiting for its next poll.
      ref.invalidate(myBookingsProvider);
      ref.invalidate(activeBookingProvider);
      if (bookingId != null) {
        ref.read(bookingStatusNudgeProvider).poke(bookingId);
      }
      if (mounted &&
          (type == 'booking_accepted' ||
              (type == 'booking_assigned' && fromUserGesture))) {
        _goToTab(0);
      }
      // A cancel request needs an answer, so the tap must land on the job
      // itself — the tray banner is the pro's only prompt.
      if (type == 'cancel_requested' &&
          fromUserGesture &&
          bookingId != null &&
          mounted) {
        await _openBookingDetail(bookingId);
      }
    }
  }

  Future<void> _openBookingDetail(String bookingId) async {
    try {
      final booking =
          await ref.read(bookingRepositoryProvider).getBookingById(bookingId);
      if (!mounted || booking == null) return;
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => BookingDetailScreen(booking: booking)),
      );
    } catch (e) {
      debugPrint('[FCM] Could not open booking $bookingId: $e');
    }
  }

  /// FCM data values are strings — languages arrive as JSON array text.
  List<String> _parseFcmLanguages(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) {
      return raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
    }
    final text = raw.toString().trim();
    if (text.isEmpty) return const [];
    try {
      final decoded = jsonDecode(text);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString())
            .where((s) => s.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  // ── Incoming Job Screen ──────────────────────────────────────────────────

  Future<void> _showIncomingJobScreen(Map<String, dynamic> bookingData) async {
    if (!mounted || !ref.read(userAccessProvider).allows('earn_hourly')) return;
    final id = bookingData['id']?.toString();

    // Don't stack multiple incoming screens; keep the ID unmarked so a later
    // tap/reconciliation can present it once the current one closes.
    if (_incomingJobOpen) return;

    // Mark only once we're about to present — avoids permanent skip if
    // !mounted aborts before Navigator.push.
    if (!mounted) return;
    _incomingJobOpen = true;
    if (id != null && id.isNotEmpty) _shownBookingIds.add(id);

    try {
      final result = await Navigator.push<Map<String, dynamic>>(
        context,
        ModuleRoute.earnHourly(
          builder: (_) => IncomingJobScreen(bookingData: bookingData),
          fullscreenDialog: true,
        ),
      );
      if (!mounted) return;
      if (result != null && result['accepted'] == true) {
        ref.invalidate(myBookingsProvider);
        _goToTab(0); // Home — active job card
      } else {
        final declined = result?['declinedIds'];
        if (declined is List) {
          for (final d in declined) {
            final did = d?.toString();
            if (did != null && did.isNotEmpty) _declinedBookingIds.add(did);
          }
        } else if (id != null) {
          // Decline/timeout/empty queue — keep out of HTTP/FCM reopen.
          _declinedBookingIds.add(id);
        }
        if (id != null) _shownBookingIds.remove(id);
        // Worker ran out of credits during accept — open the pack screen
        // now that we have a live context (IncomingJobScreen is fully gone).
        if (result?['openJobPack'] == true && mounted) {
          Navigator.push(
            context,
            ModuleRoute.earnHourly(builder: (_) => const JobPackScreen()),
          );
        }
      }
    } finally {
      _incomingJobOpen = false;
    }
  }

  // ── Build ────────────────────────────────────────────────────────────────

  /// Swiggy-style first-run prompt: opens the address picker sheet when the
  /// app has no location at all. One-shot per session — if the user swipes
  /// it away they can still pick later from the home location bar.
  void _promptLocationPicker() {
    if (_locationPromptShown || !mounted) return;
    _locationPromptShown = true;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddressPickerBottomSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final canEarn = ref.watch(userAccessProvider.select((s) => s.allows('earn_hourly')));
    final showAvailabilityControl =
        canEarn && ref.watch(workerShowAvailabilityControlProvider);
    ref.listen(userAccessProvider.select((s) => s.allows('earn_hourly')),
        (_, allowed) {
      if (allowed) unawaited(_checkWorkerPendingOnce());
    });
    ref.listen(workerShellDashboardProvider, (_, next) {
      // The shared sync checks service eligibility before starting GPS.
      if (!next.isLoading) {
        syncWorkerLiveFromDashboardWidget(ref, next.asData?.value);
      }
    });
    // If worker status is discovered mid-session, reconcile the queue once.
    // Future offers arrive through Socket.IO / FCM.
    ref.listen(currentUserProvider, (prev, next) {
      final prevId = prev?.asData?.value?.id;
      final nextId = next.asData?.value?.id;
      if (prevId != null && nextId != null && prevId != nextId) {
        clearWorkerAvailabilitySessionStateWidget(ref);
        unawaited(ref.read(workerShellDashboardProvider.future));
      }
      final wasWorker = prev?.asData?.value?.isWorker == true;
      final becameWorker = !wasWorker && next.asData?.value?.isWorker == true;
      if (becameWorker) {
        unawaited(_reconcilePendingBookings());
        ref.invalidate(workerShellDashboardProvider);
      }
      if (shouldLeaveAppShell(ref.read(authStateProvider), next)) {
        _forceSessionEnd();
      }
    });
    ref.listen(authStateProvider, (prev, next) {
      if (shouldLeaveAppShell(next, ref.read(currentUserProvider))) {
        _forceSessionEnd();
      }
    });
    final currentIndex = ref.watch(mainTabIndexProvider);
    final authAsync = ref.watch(authStateProvider);
    final userAsync = ref.watch(currentUserProvider);
    // JWT gone or profile 401/null while "authed" ⇒ leave the whole shell.
    // A refreshing null profile after OTP must not bounce back to Welcome.
    final sessionGone =
        _sessionExitStarted || shouldLeaveAppShell(authAsync, userAsync);
    // Don't paint Home / bottom nav until /auth/profile resolves. An expired
    // JWT still counts as "hasToken" while the 401 is in flight — that's how
    // Profile could show Session Expired while Home stayed fully usable.
    final confirmingSession = !sessionGone &&
        authAsync.asData?.value == true &&
        (userAsync.isLoading || userAsync.isRefreshing) &&
        userAsync.asData?.value == null;
    if (sessionGone || confirmingSession) {
      if (sessionGone) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _forceSessionEnd();
        });
      }
      return Scaffold(
        backgroundColor: context.gx.bg,
        body: Center(
          child: CircularProgressIndicator(color: context.gx.accent),
        ),
      );
    }

    // An admin can assign a worker without the incoming-offer screen.
    // Only a server-confirmed assignment for this worker can start job GPS.
    final user = userAsync.asData?.value;
    if (canEarn && user != null && user.isWorker) {
      ref.listen(myBookingsProvider, (_, next) {
        if (!_hasSession) return;
        for (final booking in next.asData?.value ?? const []) {
          if (booking is Map &&
              booking['id'] is String &&
              booking['operatorId'] == user.id &&
              booking['type'] == 'INSTANT' &&
              booking['status'] == 'ACCEPTED') {
            ref.read(workerLivePresenceProvider).startJob(user.id, booking['id']);
            break;
          }
        }
      });
    }

    // Solid scaffold colour (not transparent) so the FAB notch never falls
    // through to the black window behind — that was the harsh "black scoop".
    return Scaffold(
      backgroundColor: context.gx.bg,
      body: DribbbleBackground(
        child: Stack(
          children: [
            _screens[currentIndex],
            // Gixbee 2026: Uber-style persistent activity pill — the active
            // booking stays visible on every tab. Home (index 0) already
            // renders ActiveBookingCard inline, so skip it there.
            if (currentIndex != 0)
              const Positioned(
                left: 0,
                right: 0,
                bottom: 4,
                child: SafeArea(
                  top: false,
                  child: ActiveBookingCard(),
                ),
              ),
          ],
        ),
      ),
      floatingActionButton: showAvailabilityControl
          ? WorkerAvailabilityFab(
              onToggle: () => unawaited(runWorkerLiveToggle(context, ref)),
            )
          : null,
      floatingActionButtonLocation: showAvailabilityControl
          ? FloatingActionButtonLocation.centerDocked
          : null,
      bottomNavigationBar: BottomAppBar(
        height: 64,
        color: scheme.surface,
        elevation: 0,
        shadowColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shape: showAvailabilityControl
            ? const CircularNotchedRectangle()
            : null,
        notchMargin: showAvailabilityControl ? 10 : 0,
        padding: EdgeInsets.zero,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _navItem(scheme, currentIndex, index: 0, icon: Icons.home_outlined,
                activeIcon: Icons.home, label: 'Home'),
            _navItem(scheme, currentIndex, index: 1, icon: Icons.timeline_outlined,
                activeIcon: Icons.timeline, label: 'Activity'),
            if (showAvailabilityControl) const SizedBox(width: 72),
            _navItem(scheme, currentIndex, index: 2, icon: Icons.chat_bubble_outline,
                activeIcon: Icons.chat_bubble, label: 'Messages'),
            _navItem(scheme, currentIndex, index: 3, icon: Icons.person_outline,
                activeIcon: Icons.person, label: 'Profile'),
          ],
        ),
      ),
    );
  }

  Widget _navItem(
    ColorScheme scheme,
    int currentIndex, {
    required int index,
    required IconData icon,
    required IconData activeIcon,
    required String label,
  }) {
    final selected = currentIndex == index;
    final color = selected ? context.gxAccentInk : scheme.onSurfaceVariant;
    return Expanded(
      child: LayoutBuilder(builder: (context, constraints) {
        // Use the same threshold for all four destinations, even with the
        // central worker button taking up some of the space.
        final showLabels = constraints.maxWidth >=
            MediaQuery.textScalerOf(context).scale(11) * 5.5;
        return Semantics(
          button: true,
          selected: selected,
          label: label,
          child: Tooltip(
            message: label,
            excludeFromSemantics: true,
            child: InkWell(
              onTap: () => _goToTab(index),
              borderRadius: BorderRadius.circular(12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(selected ? activeIcon : icon, size: 24, color: color),
                  if (showLabels) ...[
                    const SizedBox(height: 3),
                    ExcludeSemantics(
                      child: Text(label, maxLines: 1,
                          style: TextStyle(fontSize: 11, height: 1.2,
                              letterSpacing: 0, fontWeight: FontWeight.w700, color: color)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      }),
    );
  }
}

