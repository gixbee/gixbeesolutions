import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../../core/config/app_config.dart';
import '../../repositories/auth_repository.dart';
import '../../repositories/booking_repository.dart';
import '../../repositories/payments_repository.dart';
import '../../repositories/worker_repository.dart';
import '../../services/location_service.dart';
import '../../services/journey_tracker.dart';
import '../../services/socket_service.dart';
import '../../theme.dart';
import '../../shared/widgets/module_route.dart';
import '../../shared/media/profile_photo.dart';
import '../../shared/widgets/gx_snackbar.dart';
import '../../shared/widgets/gx_button.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../jobs/register_pro_screen.dart';
import '../jobs/pro_skill_taxonomy.dart';
import '../profile/strikes_screen.dart';
import '../booking/incoming_job_screen.dart';
import '../billing/job_pack_screen.dart';
import 'worker_languages_card.dart';
import 'service_radius_card.dart';
import 'go_live_job_feed.dart';
import 'go_live_screen_widgets.dart';
import 'go_live_services.dart';
import 'worker_instant_eligibility.dart';
import 'worker_live_presence.dart';
import 'worker_live_toggle.dart';

export 'worker_instant_eligibility.dart' show goLiveDashboardProvider;

/// Worker "Go Live" engine.
///
/// Job activation is independent of going online. Service cards stay available
/// while online, alongside the timer and incoming requests.
///
/// Online state is owned by the server (`POST /workers/live-toggle`); this
/// screen reflects it via [workerLiveStateProvider] and surfaces incoming jobs
/// from the shared [socketServiceProvider] stream.
class GoLiveScreen extends ConsumerStatefulWidget {
  const GoLiveScreen({super.key, this.proName, this.proPhoto});

  final String? proName;
  final String? proPhoto;

  @override
  ConsumerState<GoLiveScreen> createState() => _GoLiveScreenState();
}

class _GoLiveScreenState extends ConsumerState<GoLiveScreen>
    with WidgetsBindingObserver {
  final _languagesSectionKey = GlobalKey();

  /// One-shot heal of the cached user when the server proves worker status
  /// (see the registration gate in build) — guards an invalidate loop.
  bool _healedUserFlag = false;

  /// Only overlay a pending write. A refreshed review always supersedes it.
  Set<String>? _activeOverride;
  // A restriction takes effect immediately, even if the refresh fails.
  // Only a successful dashboard read can make a service available again.
  final _restrictedUntilRefresh = <String>{};
  bool _savingSkills = false;
  DateTime? _liveSince;
  Timer? _ticker;
  final _elapsed = ValueNotifier(Duration.zero);
  Timer? _reviewRefresh;

  /// Incoming job requests received while live (newest first).
  final List<Map<String, dynamic>> _jobFeed = [];
  StreamSubscription<Map<String, dynamic>>? _socketSub;

  /// True when the live-mode heartbeat can't get a GPS fix any more — the
  /// pro is drifting out of dispatch and must be told, not left "waiting".
  bool _gpsLost = false;

  /// In-flight guard for the periodic-plan payment button.
  bool _payingFee = false;

  /// Razorpay checkout for the DIRECT period-fee payment (no wallet hop).
  /// Lazily created on first use; cleared in dispose.
  Razorpay? _razorpay;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reviewRefresh = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_canRefresh ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final dashboard = ref.read(goLiveDashboardProvider).value;
      // Reviews and admin availability can change even for approved jobs.
      if (dashboard != null && GoLiveService.hasExplicitSelection(dashboard)) {
        ref.invalidate(goLiveDashboardProvider);
      }
    });
    _socketSub =
        ref.read(socketServiceProvider).notifications.listen(_onSocketEvent);
    // If already live when opening this screen, start GPS presence.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(workerLiveStateProvider)) {
        unawaited(_startTicker(reset: false));
        unawaited(ref.read(workerLivePresenceProvider).start());
        unawaited(_refreshPendingFeed());
      }
    });
  }

  bool get _canRefresh =>
      mounted &&
      !_savingSkills &&
      ModalRoute.of(context)?.isCurrent == true &&
      !ref.read(goLiveDashboardProvider).isLoading &&
      !ref.read(workerLiveToggleBusyProvider);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _canRefresh) {
      ref.invalidate(goLiveDashboardProvider);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _reviewRefresh?.cancel();
    _elapsed.dispose();
    _ticker?.cancel();
    _socketSub?.cancel();
    _razorpay?.clear();
    super.dispose();
  }

  void _onSocketEvent(Map<String, dynamic> data) {
    if (!mounted) return;
    final event = data['_event'] as String?;
    if (event == 'worker_job_access') {
      final names = data['jobs'];
      if (data['enabled'] == false && names is List) {
        setState(
            () => _restrictedUntilRefresh.addAll(names.whereType<String>()));
        final current = ref.read(goLiveDashboardProvider).value;
        if (current != null && !hasActiveService(_applyRestrictions(current))) {
          _syncLiveFromServer({'isActive': false});
        }
      }
      ref.invalidate(goLiveDashboardProvider);
      return;
    }
    final id = (data['id'] ?? data['bookingId'])?.toString();
    if (event == 'new_booking_request' && id != null) {
      if (_jobFeed.any((j) => j['id']?.toString() == id)) return;
      setState(() => _jobFeed.insert(0, data));
      unawaited(_refreshPendingFeed());
    } else if (event == 'booking_status_update' ||
        event == 'booking_accepted' ||
        event == 'booking_cancelled' ||
        event == 'booking_completed') {
      if (id != null) {
        setState(() => _jobFeed.removeWhere((j) => j['id']?.toString() == id));
      } else {
        final status = data['status']?.toString().toUpperCase();
        if (status != null && status != 'REQUESTED') {
          final targetId = (data['bookingId'] ?? data['id'])?.toString();
          if (targetId != null) {
            setState(() =>
                _jobFeed.removeWhere((j) => j['id']?.toString() == targetId));
          }
        }
      }
      unawaited(_refreshPendingFeed());
    }
  }

  Map<String, dynamic> _applyRestrictions(Map<String, dynamic> dashboard) {
    if (_restrictedUntilRefresh.isEmpty) return dashboard;
    return {
      ...dashboard,
      'disabledSkills': [
        ...?dashboard['disabledSkills'] as List?,
        ..._restrictedUntilRefresh,
      ],
    };
  }

  Future<void> _refreshPendingFeed() async {
    if (!mounted || !ref.read(workerLiveStateProvider)) return;
    try {
      final pending =
          await ref.read(bookingRepositoryProvider).getPendingBookings();
      if (!mounted || !ref.read(workerLiveStateProvider)) return;
      final pendingMaps = pending
          .whereType<Map>()
          .map((b) => Map<String, dynamic>.from(b))
          .toList();
      final pendingIds = pendingMaps.map((b) => b['id']?.toString()).toSet();
      setState(() {
        _jobFeed.removeWhere((j) => !pendingIds.contains(j['id']?.toString()));
        for (final item in pendingMaps) {
          final id = item['id']?.toString();
          if (id != null && !_jobFeed.any((j) => j['id']?.toString() == id)) {
            _jobFeed.add(item);
          }
        }
      });
    } catch (_) {}
  }

  Future<void> _startTicker({bool reset = false}) async {
    const storage = FlutterSecureStorage();
    if (reset || _liveSince == null) {
      if (!reset) {
        final stored = await storage.read(key: 'worker_live_since');
        if (stored != null) {
          _liveSince = DateTime.tryParse(stored);
        }
      }
      if (_liveSince == null || reset) {
        _liveSince = DateTime.now();
        await storage.write(
            key: 'worker_live_since', value: _liveSince!.toIso8601String());
      }
    }
    if (!mounted || !ref.read(workerLiveStateProvider)) return;
    // Eagerly compute elapsed so the UI never flashes 0:00:00 on re-entry.
    if (mounted && _liveSince != null) {
      _elapsed.value = DateTime.now().difference(_liveSince!);
    }
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _liveSince == null) return;
      _elapsed.value = DateTime.now().difference(_liveSince!);
    });
  }

  Future<void> _stopTicker() async {
    const storage = FlutterSecureStorage();
    _ticker?.cancel();
    _ticker = null;
    _liveSince = null;
    if (mounted) _elapsed.value = Duration.zero;
    await storage.delete(key: 'worker_live_since');
  }

  Future<void> _toggle() async {
    if (ref.read(workerLiveToggleBusyProvider)) return;
    final wasLive = ref.read(workerLiveStateProvider);
    await runWorkerLiveToggle(
      context,
      ref,
      scrollToLanguagesKey: _languagesSectionKey,
      dashboard: ref.read(goLiveDashboardProvider).value,
    );
    if (!mounted) return;
    final nowLive = ref.read(workerLiveStateProvider);
    if (nowLive && !wasLive) {
      unawaited(_startTicker(reset: true));
      unawaited(_refreshPendingFeed());
    } else if (!nowLive && wasLive) {
      unawaited(_stopTicker());
      _jobFeed.clear();
      if (_gpsLost) setState(() => _gpsLost = false);
    }
  }

  void _toast(String msg, {required bool error}) {
    showGxSnack(
      context,
      msg,
      type: error ? GxSnackType.error : GxSnackType.success,
    );
  }

  List<String> _spokenLanguages(dynamic raw) => parseSpokenLanguages(raw);

  /// Pay the period fee — DIRECT Razorpay checkout (production path): the
  /// server creates the order at the Master-Entries price, the user pays in
  /// checkout, and the WEBHOOK unlocks the jobs. Falls back to the wallet
  /// charge only when the gateway isn't configured (dev machines).
  // ignore: unused_element
  Future<void> _payPeriodFee() async {
    if (_payingFee) return;
    setState(() => _payingFee = true);
    try {
      final order =
          await ref.read(workerRepositoryProvider).createPeriodFeeOrder();
      final user = ref.read(currentUserProvider).value;

      _razorpay ??= Razorpay()
        ..on(Razorpay.EVENT_PAYMENT_SUCCESS, _onFeePaymentSuccess)
        ..on(Razorpay.EVENT_PAYMENT_ERROR, _onFeePaymentError)
        ..on(Razorpay.EVENT_EXTERNAL_WALLET, (_) {});

      _razorpay!.open({
        'key': order['keyId'] ?? AppConfig.razorpayKey,
        'amount': order['amount'], // paise, server-priced
        'order_id': order['orderId'],
        'currency': order['currency'] ?? 'INR',
        'name': AppConfig.appName,
        'description': 'Gixbee platform fee — unlock your next jobs',
        'timeout': AppConfig.paymentTimeoutSeconds,
        'prefill': {'contact': user?.phone ?? '', 'email': user?.email ?? ''},
      });
      // _payingFee is released by the success/error handlers.
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? (e.response?.data['message']?.toString() ?? '')
          : '';
      if (msg.contains('not configured')) {
        // Dev fallback: gateway absent → wallet charge keeps testing possible.
        await _payPeriodFeeViaWallet();
      } else {
        if (mounted) {
          _toast(msg.isEmpty ? 'Could not start the payment' : msg,
              error: true);
        }
      }
      if (mounted) setState(() => _payingFee = false);
    } catch (_) {
      if (mounted) {
        _toast('Could not start the payment', error: true);
        setState(() => _payingFee = false);
      }
    }
  }

  Future<void> _onFeePaymentSuccess(PaymentSuccessResponse response) async {
    if (!mounted) return;
    final confirmed = await ref
        .read(paymentsRepositoryProvider)
        .confirmCapturedPayment(response.orderId, response.paymentId);
    if (!mounted) return;
    setState(() => _payingFee = false);
    _toast(
        confirmed
            ? 'Payment received. Your jobs are unlocked.'
            : 'Payment is being confirmed.',
        error: false);
    ref.invalidate(goLiveDashboardProvider);
    if (confirmed) return;
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) ref.invalidate(goLiveDashboardProvider);
    });
    Future.delayed(const Duration(seconds: 6), () {
      if (mounted) ref.invalidate(goLiveDashboardProvider);
    });
  }

  void _onFeePaymentError(PaymentFailureResponse response) {
    if (!mounted) return;
    setState(() => _payingFee = false);
    _toast('Payment failed: ${response.message ?? 'try again'}', error: true);
  }

  /// Dev-only fallback when Razorpay keys aren't configured on the server.
  Future<void> _payPeriodFeeViaWallet() async {
    try {
      final res = await ref.read(workerRepositoryProvider).payPeriodFee();
      ref.invalidate(goLiveDashboardProvider);
      if (mounted) {
        _toast((res['message'] ?? 'Payment received.').toString(),
            error: false);
      }
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? (e.response?.data['message']?.toString() ?? 'Payment failed')
          : 'Payment failed';
      if (mounted) _toast(msg, error: true);
    } catch (_) {
      if (mounted) _toast('Payment failed', error: true);
    }
  }

  /// Job Credits card showing current balance and buy pack button
  Widget _jobCreditsCard(Map<String, dynamic>? dash) {
    final balance = (dash?['jobCredits'] as num?)?.toInt() ?? 0;
    return GoLiveJobCreditsCard(
      balance: balance,
      onBuyPack: () => Navigator.of(context).push(
        ModuleRoute.earnHourly(builder: (_) => const JobPackScreen()),
      ),
    );
  }

  Future<void> _openJob(Map<String, dynamic> job) async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      ModuleRoute.earnHourly(
        builder: (_) => IncomingJobScreen(bookingData: job),
        fullscreenDialog: true,
      ),
    );
    if (!mounted) return;
    setState(() => _jobFeed.removeWhere((j) => j['id'] == job['id']));
    unawaited(_refreshPendingFeed());
    // Worker ran out of credits during accept — navigate to the pack screen
    // now that we have a valid context (IncomingJobScreen is fully gone).
    if (result?['openJobPack'] == true) {
      Navigator.of(context).push(
        ModuleRoute.earnHourly(builder: (_) => const JobPackScreen()),
      );
    }
  }

  String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  }

  /// Sync the local live flag with the server's `isActive` from the
  /// dashboard. Fixes the "Go Live Now" showing after app restart while the
  /// backend still has this worker live.
  void _syncLiveFromServer(Map<String, dynamic>? dash) {
    if (dash == null || !dash.containsKey('isActive')) return;
    final serverLive = isWorkerLive(dash);
    final localLive = ref.read(workerLiveStateProvider);
    if (serverLive == localLive) {
      // The shell may already have stopped presence on the same access change.
      if (!serverLive && _ticker != null) {
        unawaited(_stopTicker());
        _jobFeed.clear();
      }
      return;
    }
    ref.read(workerLiveStateProvider.notifier).state = serverLive;
    final presence = ref.read(workerLivePresenceProvider);
    if (serverLive) {
      if (_liveSince == null) unawaited(_startTicker(reset: false));
      unawaited(presence.start());
      unawaited(_refreshPendingFeed());
    } else {
      unawaited(_stopTicker());
      _jobFeed.clear();
      presence.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(goLiveDashboardProvider, (prev, next) {
      final dash = next.asData?.value;
      if (dash == null || next.isLoading) return;
      _restrictedUntilRefresh.clear();
      _syncLiveFromServer(dash);
      final old = prev?.value;
      if (isWorkerLive(dash) && _jobFeed.isNotEmpty && !_savingSkills) {
        unawaited(_refreshPendingFeed());
      }
      if (old != null &&
          (old['isActive'] != dash['isActive'] ||
              shouldShowAvailabilityControl(old) !=
                  shouldShowAvailabilityControl(dash))) {
        ref.invalidate(workerShellDashboardProvider);
      }
    });
    ref.listen(myBookingsProvider, (prev, next) {
      if (ref.read(workerLiveStateProvider)) {
        unawaited(_refreshPendingFeed());
      }
    });
    final isLive = ref.watch(workerLiveStateProvider);
    final userAsync = ref.watch(currentUserProvider);

    return Scaffold(
      backgroundColor: context.gx.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text('Go Live',
            style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                color: context.gx.ink)),
        centerTitle: true,
        actions: [
          if (isLive)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Center(
                child: ValueListenableBuilder(
                    valueListenable: _elapsed,
                    builder: (_, elapsed, __) => Text(
                          _fmt(elapsed),
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: GixbeeTheme.accentGreen,
                              fontFeatures: [FontFeature.tabularFigures()]),
                        )),
              ),
            ),
        ],
      ),
      body: userAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, __) => GxNetworkError(
          error: e,
          title: 'Could not load your profile',
          onRetry: () => ref.invalidate(currentUserProvider),
        ),
        data: (user) {
          if (user == null) {
            return const Center(child: Text('Sign in to access Go Live.'));
          }

          final dashAsync = ref.watch(goLiveDashboardProvider);
          final dashData = dashAsync.value;

          if (dashData == null) {
            if (dashAsync.hasError) {
              return GxNetworkError(
                error: dashAsync.error,
                title: 'Could not load dashboard',
                onRetry: () => ref.invalidate(goLiveDashboardProvider),
              );
            }
            return const Center(child: CircularProgressIndicator());
          }

          if (dashData['verificationStatus'] != 'VERIFIED' &&
              dashData['isActive'] != true) {
            return Center(
              child: FilledButton(
                onPressed: () => Navigator.pushReplacement(
                    context,
                    ModuleRoute.earnHourly(
                        builder: (_) => const RegisterProScreen())),
                child: const Text('View professional profile'),
              ),
            );
          }

          // Server says registered with real skills — refresh the stale
          // cached user once if the old flag was false.
          if (!user.isWorker && !_healedUserFlag) {
            _healedUserFlag = true;
            Future.microtask(() => ref.invalidate(currentUserProvider));
          }

          final dash = _applyRestrictions(dashData);
          final jobs =
              GoLiveService.fromDashboard(dash, selected: _activeOverride);
          return Column(
            children: [
              if (dashAsync.hasError)
                TextButton.icon(
                  onPressed: () => ref.invalidate(goLiveDashboardProvider),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Could not refresh services. Retry'),
                ),
              Expanded(
                  child: RefreshIndicator(
                color: context.gx.accent,
                onRefresh: () async {
                  if (!_canRefresh) return;
                  unawaited(_refreshPendingFeed());
                  await _refreshDashboard();
                },
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: _buildDashboard(user, dash, jobs, isLive),
                    ),
                  ),
                ),
              )),
              SafeArea(
                top: false,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .46),
                  child: SingleChildScrollView(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: _buildStickyFooter(isLive, dash, jobs)),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildDashboard(dynamic user, Map<String, dynamic> dash,
      List<GoLiveService> jobs, bool isLive) {
    final busy = _savingSkills || ref.watch(workerLiveToggleBusyProvider);
    final name = widget.proName?.isNotEmpty == true
        ? widget.proName!
        : (user.name as String?) ?? 'Professional';
    final photo = resolveProfileImageUrl(widget.proPhoto ?? user.avatar);
    final initial = Text(
      name.isEmpty ? 'P' : name.characters.first.toUpperCase(),
      style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w900,
          color: context.gx.onAccent),
    );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // WORKER PROFILE CARD
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [context.gx.bg, context.gx.card],
              ),
              border: Border.all(
                  color: context.gx.accent.withValues(alpha: 0.2), width: 1.5),
              borderRadius: BorderRadius.circular(18),
            ),
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: context.gx.accentGradient,
                    ),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: photo == null
                      ? initial
                      : ClipOval(
                          child: Image.network(photo,
                              width: 52,
                              height: 52,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => initial),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: context.gx.ink)),
                      const SizedBox(height: 3),
                      _buildVerificationBadge(dash),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(Icons.location_on,
                              size: 12, color: context.gx.accent),
                          const SizedBox(width: 5),
                          Flexible(
                              child: Text('Auto-updating GPS',
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: context.gx.ink
                                          .withValues(alpha: 0.55)))),
                        ],
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      (() {
                        final r =
                            double.tryParse('${dash['rating'] ?? 0}') ?? 0.0;
                        return r > 0 ? r.toStringAsFixed(1) : 'New';
                      })(),
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: GixbeeTheme.accentGold),
                    ),
                    const Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.star_rounded,
                          size: 14, color: GixbeeTheme.accentGold),
                      SizedBox(width: 3),
                      Text('Rating',
                          style: TextStyle(
                              fontSize: 11, color: GixbeeTheme.accentGold)),
                    ]),
                    const SizedBox(height: 2),
                    Text('${dash['earnings']?['jobsCompleted'] ?? 0} jobs',
                        style: TextStyle(
                            fontSize: 10,
                            color: context.gx.ink.withValues(alpha: 0.55))),
                  ],
                ),
              ],
            ),
          ),

          _jobCreditsCard(dash),
          if (isLive && _jobFeed.isNotEmpty) _jobFeedSection(),

          Row(
            children: [
              Expanded(
                child: Text('SERVICES TO OFFER TODAY',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: context.gx.ink)),
              ),
              TextButton(
                onPressed: busy ? null : () => _editServices(),
                child: Text('Add / Edit',
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: context.gxSuccessInk)),
              ),
            ],
          ),
          if (jobs.isEmpty)
            GxButton(
              label: 'Add skills to go live',
              icon: Icons.add_rounded,
              filled: false,
              accent: context.gx.accent,
              onTap: () => _editServices(),
            ),
          for (final job in jobs)
            GoLiveServiceCard(
              key: ValueKey(job.id ?? job.name),
              job: job,
              onToggle: busy ? null : () => _toggleSkill(job, jobs),
              onResubmit: busy ? null : () => _editServices(jobId: job.id),
            ),
          if (isLive)
            _buildLiveView(dash)
          else ...[
            const SizedBox(height: 14),
            // v126 language matching: going live requires at least one language;
            // customers with a language preference only notify overlapping pros.
            Text('LANGUAGES I SPEAK',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.gx.ink.withValues(alpha: 0.55),
                    letterSpacing: 1.2)),
            const SizedBox(height: 10),
            KeyedSubtree(
              key: _languagesSectionKey,
              child: const WorkerLanguagesCard(),
            ),

            const SizedBox(height: 14),
            // How far this pro will travel — jobs outside it are never broadcast
            // to them (WorkersService.getNearby enforces it).
            const ServiceRadiusCard(),

            const SizedBox(height: 14),
            Text('YOUR LOCATION',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.gx.ink.withValues(alpha: 0.55),
                    letterSpacing: 1.2)),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: context.gx.card2,
                border: Border.all(color: context.gx.border, width: 1.5),
                borderRadius: BorderRadius.circular(14),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              margin: const EdgeInsets.only(bottom: 20),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: context.gx.accent.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.location_on,
                        size: 18, color: context.gx.accent),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Current Location',
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: context.gx.ink)),
                        const SizedBox(height: 2),
                        Text('GPS: Auto-updating · Accurate',
                            style: TextStyle(
                                fontSize: 11,
                                color: context.gx.ink.withValues(alpha: 0.55))),
                      ],
                    ),
                  ),
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: GixbeeTheme.accentGreen,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLiveView(Map<String, dynamic> dash) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Mid-session GPS loss — the pro is decaying out of dispatch; say so
        // loudly with a one-tap fix instead of a silent "waiting" forever.
        if (_gpsLost)
          GxPressable(
            onTap: () =>
                ref.read(locationServiceProvider).openLocationSettings(),
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: GixbeeTheme.accentGold.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: GixbeeTheme.accentGold.withValues(alpha: 0.5)),
              ),
              child: Row(
                children: [
                  Icon(Icons.gps_off_rounded,
                      size: 20, color: GixbeeTheme.accentGold),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'GPS signal lost — you may stop receiving jobs. Tap to '
                      'check location settings.',
                      style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          fontWeight: FontWeight.w700,
                          color: context.gx.ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        if (_jobFeed.isEmpty) _jobFeedSection(),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
                child: _buildLiveStatCard('Jobs Today',
                    '${dash['earnings']?['jobsCompleted'] ?? 0}')),
            const SizedBox(width: 12),
            Expanded(
                child: _buildLiveStatCard(
                    'Earned', '₹${dash['earnings']?['today'] ?? 0}')),
          ],
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildLiveStatCard(String label, String value) {
    return GoLiveStatCard(label: label, value: value);
  }

  /// Renders the professional review status row badge inside the profile card.
  /// PENDING → amber warning, REJECTED → red, VERIFIED → green tick.
  Widget _buildVerificationBadge(Map<String, dynamic>? dash) {
    final status = (dash?['verificationStatus'] as String?) ?? 'PENDING';
    return GoLiveVerificationBadge(status: status);
  }

  Widget _buildStickyFooter(
      bool isLive, Map<String, dynamic> dash, List<GoLiveService> jobs) {
    if (!isLive && dash['suspended'] == true) {
      return Material(
        color: context.gx.bg,
        child: ListTile(
          leading:
              Icon(Icons.block, color: Theme.of(context).colorScheme.error),
          title: const Text('Go Live suspended'),
          subtitle: const Text('View your strikes and appeals'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.of(context).push<void>(
              ModuleRoute.earnHourly(builder: (_) => const StrikesScreen()),
            );
            if (!mounted) return;
            ref.invalidate(goLiveDashboardProvider);
            ref.invalidate(workerShellDashboardProvider);
          },
        ),
      );
    }
    final toggleBusy = ref.watch(workerLiveToggleBusyProvider);
    final credits = (dash['jobCredits'] as num?)?.toInt() ?? 0;
    final verStatus = (dash['verificationStatus'] as String?) ?? 'PENDING';
    final isVerified =
        verStatus == 'VERIFIED' && dash['accountApproved'] != false;
    final fromCard = ref.watch(workerSpokenLanguagesProvider);
    final missingLanguages = fromCard != null
        ? fromCard.isEmpty
        : dash['languages'] is List &&
            _spokenLanguages(dash['languages']).isEmpty;
    final activeCount = jobs.where((job) => job.active).length;
    final modern = GoLiveService.hasExplicitSelection(dash);
    final noActiveJobs = modern && activeCount == 0;
    final isDisabled = noActiveJobs ||
        (!isLive && (credits <= 0 || !isVerified || missingLanguages));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: context.gx.bg,
        border: Border(top: BorderSide(color: context.gx.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isLive || !modern) ...[
            Text(
              isLive ? 'Online' : 'Offline',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: isLive
                    ? context.gxSuccessInk
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (!isLive && !isVerified) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: GixbeeTheme.accentGold.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: GixbeeTheme.accentGold.withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.hourglass_top,
                      size: 14, color: GixbeeTheme.accentGold),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      switch (verStatus) {
                        'REJECTED' =>
                          'Professional review rejected. Contact support for help.',
                        'VERIFIED' =>
                          'Your account needs approval. Contact support for help.',
                        _ =>
                          'Your profile is under review. You can go live once approved.',
                      },
                      style: const TextStyle(
                          fontSize: 12,
                          color: GixbeeTheme.accentGold,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (!isLive && missingLanguages) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: GixbeeTheme.accentGold.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: GixbeeTheme.accentGold.withValues(alpha: 0.4)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.translate,
                      size: 14, color: GixbeeTheme.accentGold),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Select at least one language you speak before going live.',
                      style: TextStyle(
                          fontSize: 12,
                          color: GixbeeTheme.accentGold,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ],
          Material(
            color: isLive ? context.gxSuccessSurface : context.gx.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                  color: isDisabled ? context.gx.border : context.gxSuccessInk),
            ),
            clipBehavior: Clip.antiAlias,
            child: SwitchListTile(
              value: isLive && !noActiveJobs,
              activeTrackColor: context.gxSuccessInk,
              onChanged: toggleBusy || _savingSkills || isDisabled
                  ? null
                  : (_) => _toggle(),
              secondary: toggleBusy
                  ? const SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(Icons.bolt, color: context.gxSuccessInk),
              title: const Text('Go Live',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
          ),
          if (modern || jobs.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: context.gxInfoInk.withValues(alpha: .07),
              ),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline, size: 18, color: context.gx.ink),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(_serviceSummary(jobs, isLive, activeCount),
                        style: TextStyle(color: context.gx.ink, fontSize: 13)),
                  ),
                ),
              ]),
            ),
          ],
        ],
      ),
    );
  }

  // ── Service activation ─────────────────────────────────────────────────

  String _serviceSummary(
      List<GoLiveService> jobs, bool isLive, int activeCount) {
    final unit = activeCount == 1 ? 'service' : 'services';
    final summary = [
      if (isLive && activeCount > 0)
        'You are live for $activeCount $unit.'
      else
        '$activeCount active $unit.',
    ];
    final restricted = [
      for (final job in jobs)
        if (!job.enabled) tradeDisplayName(job.name),
    ];
    if (restricted.length == 1) {
      summary.add(
          'The ${restricted.single} service is temporarily disabled by Gixbee.');
    } else if (restricted.isNotEmpty) {
      final last = restricted.removeLast();
      summary.add(
          'The ${restricted.join(', ')} and $last services are temporarily disabled by Gixbee.');
    }
    if (activeCount == 0 && jobs.any((job) => job.canActivate)) {
      summary.add('Activate an approved service before going live.');
    }
    final requested = jobs.where((job) => job.enabled && job.needsDocuments);
    if (requested.length == 1) {
      summary.add(
          'Update documents to activate ${tradeDisplayName(requested.first.name)}.');
    } else if (requested.isNotEmpty) {
      summary.add('Update documents for ${requested.length} more services.');
    }
    return summary.join(' ');
  }

  Future<void> _refreshDashboard() async {
    try {
      ref.invalidate(goLiveDashboardProvider);
      await ref.read(goLiveDashboardProvider.future);
    } catch (_) {
      // The dashboard retains its previous value and offers an explicit retry.
    }
  }

  Future<void> _editServices({String? jobId}) async {
    if (jobId == null) {
      ref
          .read(journeyTrackerProvider)
          .track('earn_hourly', 'add_skill_clicked');
    }
    final updated = await Navigator.push<bool>(
      context,
      ModuleRoute<bool>.earnHourly(
        builder: (_) => RegisterProScreen(
          editJobs: jobId == null,
          resubmitJobId: jobId,
        ),
      ),
    );
    if (!mounted) return;
    if (updated == true) ref.invalidate(workerShellDashboardProvider);
    await _refreshDashboard();
  }

  Future<void> _toggleSkill(GoLiveService job, List<GoLiveService> jobs) async {
    if (!job.canActivate ||
        _savingSkills ||
        ref.read(workerLiveToggleBusyProvider)) {
      return;
    }
    final next = {
      for (final item in jobs)
        if (item.active) item.name
    };
    if (job.active) {
      // Older APIs interpret [] as enabling every job.
      if (job.id == null && next.length == 1) {
        _toast('At least one service must stay active', error: true);
        return;
      }
      next.remove(job.name);
    } else {
      next.add(job.name);
    }
    setState(() {
      _activeOverride = next;
      _savingSkills = true;
    });
    try {
      final saved = await ref
          .read(workerRepositoryProvider)
          .setActiveSkills(next.toList());
      if (!mounted) return;
      setState(() => _activeOverride = saved.activeSkills.toSet());
      // Saving a selection can take us offline, never online. A late save
      // must not restart presence after Gixbee has restricted the last job.
      if (saved.isActive == false) _syncLiveFromServer({'isActive': false});
      if (ref.read(workerLiveStateProvider)) {
        unawaited(_refreshPendingFeed());
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _activeOverride = null);
      final data = error is DioException ? error.response?.data : null;
      _toast(
          data is Map && data['message'] is String
              ? data['message']
              : 'Could not update services. Please try again.',
          error: true);
    } finally {
      if (mounted) {
        await _refreshDashboard();
        if (mounted) {
          setState(() {
            _savingSkills = false;
            _activeOverride = null;
          });
        }
      }
    }
  }

  Widget _jobFeedSection() {
    return GoLiveJobFeed(
      jobs: _jobFeed,
      onOpenJob: _openJob,
      onDeclineJob: (job) {
        if (mounted) {
          setState(
            () => _jobFeed.removeWhere((item) => item['id'] == job['id']),
          );
        }
      },
    );
  }
}
