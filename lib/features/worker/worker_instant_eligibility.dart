import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/auth_token_service.dart';
import '../../services/user_access.dart';
import '../../repositories/worker_repository.dart';
import 'go_live_services.dart';
import 'worker_live_presence.dart';

/// Go-Live dashboard: skills + per-service activation + earnings summary.
/// `GET /workers/me/dashboard` — refreshed after every live toggle.
final goLiveDashboardProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>(
  (ref) async {
    return ref.watch(workerRepositoryProvider).getGoLiveDashboard();
  },
  retry: (retryCount, error) {
    if (retryCount >= 2) return null;
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionError:
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.sendTimeout:
          return Duration(milliseconds: 300 * (retryCount + 1));
        default:
          return null;
      }
    }
    return null;
  },
);

/// Whether the bottom-nav availability control should show.
///
/// Matches `canAcceptInstantJobs` from the server when present: registered
/// pro who meets go-online gates (verified, languages, credits, not
/// suspended), or already online (so they can go offline).
bool shouldShowAvailabilityControl(Map<String, dynamic> dash) {
  if (!hasActiveService(dash)) return false;
  if (dash['isActive'] == true) return true;
  final flag = dash['canAcceptInstantJobs'];
  if (flag is bool) return flag;
  return _clientFallbackShowAvailabilityControl(dash);
}

/// Use the same approval and admin availability checks as the service cards.
bool hasActiveService(Map<String, dynamic> dash) =>
    !GoLiveService.hasExplicitSelection(dash) ||
    GoLiveService.fromDashboard(dash).any((job) => job.active);

bool isWorkerLive(Map<String, dynamic>? dash) =>
    dash != null && dash['isActive'] == true && hasActiveService(dash);

/// Client fallback when the dashboard predates `canAcceptInstantJobs`.
bool _clientFallbackShowAvailabilityControl(Map<String, dynamic> dash) {
  final skills = (dash['skills'] as List?)?.whereType<String>().toList() ?? [];
  final verStatus = (dash['verificationStatus'] as String?) ?? 'PENDING';
  if (skills.isEmpty && verStatus == 'PENDING') return false;
  if (skills.isEmpty) return false;
  if (dash['suspended'] == true) return false;
  final strikes = (dash['strikeCount'] as num?)?.toInt() ?? 0;
  if (strikes >= 3) return false;
  if (verStatus != 'VERIFIED') return false;
  final langs =
      (dash['languages'] as List?)?.whereType<String>().toList() ?? [];
  if (langs.isEmpty) return false;
  final credits = (dash['jobCredits'] as num?)?.toInt() ?? 0;
  return credits > 0;
}

/// Shell-level dashboard fetch — keepAlive so bottom-nav eligibility survives
/// tab switches. `null` = not a registered pro (404).
final workerShellDashboardProvider =
    FutureProvider<Map<String, dynamic>?>((ref) async {
  if (!ref.watch(userAccessProvider.select((s) => s.allows('earn_hourly')))) {
    return null;
  }
  ref.keepAlive();
  final hasToken = await ref.read(authTokenServiceProvider).hasToken();
  if (!hasToken) return null;
  try {
    return await ref.read(workerRepositoryProvider).getGoLiveDashboard();
  } on DioException catch (e) {
    if (e.response?.statusCode == 404) return null;
    rethrow;
  }
});

/// Whether the center availability control should show. Hidden while loading,
/// on error, for customers, and for ineligible pros.
final workerShowAvailabilityControlProvider = Provider<bool>((ref) {
  final dashAsync = ref.watch(workerShellDashboardProvider);
  return dashAsync.maybeWhen(
    data: (dash) => dash != null && shouldShowAvailabilityControl(dash),
    orElse: () => false,
  );
});

void _applyDashboardToLiveState(
  dynamic ref,
  Map<String, dynamic>? dash,
) {
  if (dash == null || !dash.containsKey('isActive')) return;
  final serverLive = isWorkerLive(dash);
  ref.read(workerLiveStateProvider.notifier).state = serverLive;
  final presence = ref.read(workerLivePresenceProvider);
  if (serverLive) {
    unawaited(presence.start());
  } else {
    presence.stop();
  }
}

void _clearAvailabilitySession(dynamic ref) {
  ref.read(workerLiveStateProvider.notifier).state = false;
  ref.read(workerSpokenLanguagesProvider.notifier).state = null;
  ref.read(workerLiveToggleBusyProvider.notifier).state = false;
  ref.read(workerLivePresenceProvider).stop();
  ref.invalidate(workerShellDashboardProvider);
  ref.invalidate(goLiveDashboardProvider);
}

void syncWorkerLiveFromDashboard(Ref ref, Map<String, dynamic>? dash) {
  _applyDashboardToLiveState(ref, dash);
}

void syncWorkerLiveFromDashboardWidget(
  WidgetRef ref,
  Map<String, dynamic>? dash,
) {
  _applyDashboardToLiveState(ref, dash);
}

void clearWorkerAvailabilitySessionState(ProviderContainer ref) {
  _clearAvailabilitySession(ref);
}

void clearWorkerAvailabilitySessionStateWidget(WidgetRef ref) {
  _clearAvailabilitySession(ref);
}

Future<void> refreshWorkerAvailabilityFromServer(Ref ref) async {
  ref.invalidate(workerShellDashboardProvider);
  try {
    final dash = await ref.read(workerShellDashboardProvider.future);
    _applyDashboardToLiveState(ref, dash);
    final presence = ref.read(workerLivePresenceProvider);
    if (isWorkerLive(dash)) {
      await presence.start();
    } else {
      presence.stop();
    }
  } catch (_) {}
}

Future<void> refreshWorkerAvailabilityFromServerWidget(WidgetRef ref) async {
  ref.invalidate(workerShellDashboardProvider);
  try {
    final dash = await ref.read(workerShellDashboardProvider.future);
    _applyDashboardToLiveState(ref, dash);
    final presence = ref.read(workerLivePresenceProvider);
    if (isWorkerLive(dash)) {
      await presence.start();
    } else {
      presence.stop();
    }
  } catch (_) {}
}
