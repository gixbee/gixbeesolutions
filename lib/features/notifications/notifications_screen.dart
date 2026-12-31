import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:convert';
import '../../shared/widgets/glass_container.dart';
import '../../shared/widgets/gx_empty.dart';
import '../../shared/widgets/gx_pressable.dart';
import '../../shared/widgets/gx_skeleton.dart';
import '../../shared/widgets/gx_fade.dart';
import '../../shared/widgets/gx_network_error.dart';
import '../../shared/widgets/module_route.dart';
import '../../repositories/booking_repository.dart';
import '../../repositories/auth_repository.dart';
import '../../services/notification_service.dart' show candidateApplicationTarget;
import '../../theme.dart';
import '../business/business_transfer_screen.dart';
import '../jobs/find_job_module.dart';
import '../worker/go_live_screen.dart';
import '../worker/worker_instant_eligibility.dart'
    show workerShellDashboardProvider;

/// Resolve a tapped offer through the signed-in candidate's Jobs feed.
/// Older inbox entries without a request id still open the matching list.
Future<void> openHiringOffer(BuildContext context, String? requestId) async {
  final id = requestId?.trim();
  await Navigator.push<void>(
    context,
    ModuleRoute.findJob(
      builder: (_) => FindJobModule(
        focusRequestId: id == null || id.isEmpty ? null : id,
      ),
    ),
  );
}

/// Inbox and push taps share a guarded destination. A push is a refresh hint,
/// never permission to activate a service or switch the worker online.
Future<void> handleWorkerJobAccessNotification(
  BuildContext context,
  WidgetRef ref, {
  required bool fromUserGesture,
}) async {
  if (ref.read(userAccessProvider).allows('earn_hourly')) {
    ref.invalidate(workerShellDashboardProvider);
    // The dashboard auto-disposes when Go Live is no longer mounted.
    if (ref.exists(goLiveDashboardProvider)) {
      ref.invalidate(goLiveDashboardProvider);
      return;
    }
  }
  if (!fromUserGesture) return;
  await Navigator.push<void>(
    context,
    ModuleRoute.earnHourly(builder: (_) => const GoLiveScreen()),
  );
}

/// Simple in-app notification model
class AppNotification {
  final String id;
  final String title;
  final String body;
  final String type; // booking_accepted, new_booking, job_completed, etc.
  final DateTime timestamp;
  final bool isRead;
  final Map<String, dynamic>? data;

  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.type,
    required this.timestamp,
    this.isRead = false,
    this.data,
  });
}

final _inboxOwnerProvider = Provider<String?>(
  (ref) => ref.watch(currentUserProvider.select((state) => state.value?.id)),
);

/// Keep the transactional inbox alongside existing personal booking updates.
final notificationsProvider =
    FutureProvider.autoDispose<List<AppNotification>>((ref) async {
  final owner = ref.watch(_inboxOwnerProvider);
  if (owner == null) return const [];
  final results = await Future.wait([
    ref.watch(myBookingsProvider.future),
    ref
        .watch(dioProvider)
        .get<List<dynamic>>('/notifications/inbox')
        .then((response) => response.data ?? const <dynamic>[]),
  ]);
  return mergeNotifications(results.first, results.last, owner);
});

List<AppNotification> mergeNotifications(
    List<dynamic> bookings, List<dynamic> events, String owner) {
  final notifications = <AppNotification>[];
  final seen = <String>{};
  for (final event in events.whereType<Map>()) {
    final id = event['id']?.toString() ?? '';
    final timestamp = DateTime.tryParse(event['timestamp']?.toString() ?? '');
    if (id.isEmpty || timestamp == null || !seen.add(id)) continue;
    final application = candidateApplicationTarget(event);
    notifications.add(AppNotification(
      id: id,
      title: event['title']?.toString() ?? '',
      body: event['body']?.toString() ?? '',
      type: event['type']?.toString() ?? 'marketplace',
      timestamp: timestamp.toLocal(),
      data: switch (event['type']) {
        'hiring_offer' when event['requestId'] is String =>
          {'requestId': event['requestId']},
        'board_invite' when event['audience'] != 'employer' =>
          {'jobId': event['jobId'] is String ? event['jobId'] : null},
        _ when application != null => {'applicationId': application.id},
        _ => null,
      },
    ));
  }

  for (final b in bookings) {
    final status = (b['status'] ?? '').toString().toUpperCase();
    final id = b['id']?.toString() ?? '';
    final operatorName = b['operator']?['name'] ?? 'Worker';
    final customerName = b['customer']?['name'] ?? 'Customer';
    final skill = b['skill'] ?? b['serviceName'] ?? 'Service';
    if (id.isEmpty) continue;
    final isCustomer = b['customerId'] == owner;
    final eventAt = switch (status) {
      'REQUESTED' => b['createdAt'],
      'ACCEPTED' => b['acceptedAt'],
      'ACTIVE' || 'IN_PROGRESS' => b['startedAt'],
      'COMPLETED' => b['completedAt'],
      _ => b['updatedAt'],
    };
    final updatedAt = DateTime.tryParse(
            (eventAt ?? b['updatedAt'] ?? b['createdAt'] ?? '').toString())
        ?.toLocal();
    if (updatedAt == null) continue;

    switch (status) {
      case 'REQUESTED':
        notifications.add(AppNotification(
          id: '${id}_requested',
          title: 'New Booking Request',
          body: isCustomer
              ? 'You requested $skill'
              : '$customerName needs help with $skill',
          type: 'new_booking',
          timestamp: updatedAt,
          data: b,
        ));
        break;
      case 'ACCEPTED':
        notifications.add(AppNotification(
          id: '${id}_accepted',
          title: 'Booking Accepted',
          body: isCustomer
              ? '$operatorName has accepted your request for $skill'
              : 'You accepted a $skill request from $customerName',
          type: 'booking_accepted',
          timestamp: updatedAt,
          data: b,
        ));
        break;
      case 'ACTIVE':
      case 'IN_PROGRESS':
        notifications.add(AppNotification(
          id: '${id}_active',
          title: 'Job In Progress',
          body: isCustomer
              ? '$operatorName has arrived and started the job'
              : 'You started the $skill job for $customerName',
          type: 'job_started',
          timestamp: updatedAt,
          data: b,
        ));
        break;
      case 'COMPLETED':
        notifications.add(AppNotification(
          id: '${id}_completed',
          title: 'Job Completed ✅',
          body:
              '$skill with ${isCustomer ? operatorName : customerName} has been completed',
          type: 'job_completed',
          timestamp: updatedAt,
          data: b,
        ));
        break;
      case 'CANCELLED':
      case 'REJECTED':
        notifications.add(AppNotification(
          id: '${id}_cancelled',
          title: 'Booking Cancelled',
          body: 'Your $skill booking has been cancelled',
          type: 'cancelled',
          timestamp: updatedAt,
          data: b,
        ));
        break;
    }
  }

  // Sort newest first
  notifications.sort((a, b) {
    final order = b.timestamp.compareTo(a.timestamp);
    return order == 0 ? b.id.compareTo(a.id) : order;
  });
  return notifications;
}

const _storage = FlutterSecureStorage();
String _seenKey(String owner) => 'seen_notifications_$owner';

Future<Set<String>> _readIds(String key) async {
  try {
    final raw = await _storage.read(key: key);
    if (raw != null) return Set<String>.from(jsonDecode(raw) as List);
  } catch (_) {
    debugPrint('Could not load notification preferences.');
  }
  return {};
}

final hasUnreadNotificationsProvider =
    FutureProvider.autoDispose<bool>((ref) async {
  final owner = ref.watch(_inboxOwnerProvider);
  if (owner == null) return false;
  final notifications = await ref.watch(notificationsProvider.future);
  if (notifications.isEmpty) return false;
  final read = await _readIds(_seenKey(owner));
  return notifications.any((n) => !read.contains(n.id));
});

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(_inboxOwnerProvider);
    return _Inbox(key: ValueKey(owner), owner: owner);
  }
}

class _Inbox extends ConsumerStatefulWidget {
  const _Inbox({super.key, required this.owner});
  final String? owner;

  @override
  ConsumerState<_Inbox> createState() => _InboxState();
}

class _InboxState extends ConsumerState<_Inbox> {
  final Set<String> _dismissedIds = {};
  String get _dismissedKey => 'dismissed_notifications_${widget.owner}';

  void _refreshInbox() {
    // The inbox includes booking-derived alerts. Refreshing just the inbox
    // would reuse the last booking list after a missed socket update.
    ref.invalidate(myBookingsProvider);
    ref.invalidate(notificationsProvider);
  }

  @override
  void initState() {
    super.initState();
    final owner = widget.owner;
    if (owner == null) return;
    _readIds(_dismissedKey).then((ids) {
      if (mounted && ids.isNotEmpty) setState(() => _dismissedIds.addAll(ids));
    });
    ref.listenManual(notificationsProvider, (_, next) async {
      final events = next.asData?.value;
      // Only mark successfully loaded events. Device clock changes, a slow
      // request, or a failed refresh must never hide an unseen alert.
      if (events == null || events.isEmpty) return;
      try {
        await _storage.write(
          key: _seenKey(owner),
          value: jsonEncode(events.map((n) => n.id).toList()),
        );
        if (mounted) ref.invalidate(hasUnreadNotificationsProvider);
      } catch (_) {
        debugPrint('Could not save read notifications.');
      }
    }, fireImmediately: true);
  }

  Future<void> _saveDismissed() async {
    if (widget.owner == null) return;
    try {
      await _storage.write(
          key: _dismissedKey, value: jsonEncode(_dismissedIds.toList()));
    } catch (_) {
      debugPrint('Could not save dismissed notifications.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final notifAsync = ref.watch(notificationsProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (_dismissedIds.isNotEmpty)
            GxPressable(
              onTap: () async {
                setState(() => _dismissedIds.clear());
                await _saveDismissed();
                if (mounted) _refreshInbox();
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(
                  'Restore All',
                  style: TextStyle(
                    color: context.gx.accent,
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _refreshInbox,
          ),
        ],
      ),
      body: GxFade(
        child: KeyedSubtree(
          key: ValueKey(notifAsync.maybeWhen(
            data: (_) => 'data',
            error: (_, __) => 'error',
            orElse: () => 'loading',
          )),
          child: notifAsync.when(
            loading: () => _buildSkeletonList(),
            error: (err, _) => GxNetworkError(
              error: err,
              title: 'Could not load notifications',
              accent: context.gx.accent,
              onRetry: _refreshInbox,
            ),
            data: (notifications) {
              // Filter out dismissed notifications
              final visible = notifications
                  .where((n) => !_dismissedIds.contains(n.id))
                  .toList();

              if (visible.isEmpty) {
                return GxEmptyState(
                  icon: Icons.notifications_off_outlined,
                  title: 'No notifications yet',
                  message: _dismissedIds.isNotEmpty
                      ? 'All notifications cleared.'
                      : 'Your business, hiring and booking updates will appear here.',
                  accent: context.gx.accent,
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: visible.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final notif = visible[index];
                  return Dismissible(
                    key: Key(notif.id),
                    direction: DismissDirection.endToStart,
                    onDismissed: (_) async {
                      setState(() => _dismissedIds.add(notif.id));
                      await _saveDismissed();
                      // itemBuilder's context needs its own mounted check —
                      // State.mounted is "unrelated" to this BuildContext.
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: const Text('Notification cleared'),
                          behavior: SnackBarBehavior.floating,
                          action: SnackBarAction(
                            label: 'Undo',
                            onPressed: () async {
                              setState(() => _dismissedIds.remove(notif.id));
                              await _saveDismissed();
                            },
                          ),
                          duration: const Duration(seconds: 3),
                        ),
                      );
                    },
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      decoration: BoxDecoration(
                        color: colorScheme.error.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child:
                          Icon(Icons.delete_outline, color: colorScheme.error),
                    ),
                    child: _buildNotificationTile(context, notif, colorScheme),
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  // ── Skeleton list while loading (Gixbee 2026 — no centered spinner) ──
  Widget _buildSkeletonList() {
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      itemCount: 7,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, __) =>
          const GxSkeleton(width: double.infinity, height: 76, radius: 16),
    );
  }

  Widget _buildNotificationTile(
      BuildContext context, AppNotification notif, ColorScheme cs) {
    final icon = _getIcon(notif.type);
    final iconColor = _getColor(notif.type);
    final timeAgo = _formatTimeAgo(notif.timestamp);

    // Merge title + time + body into one screen-reader node so each
    // notification reads as a single item rather than three swipe stops.
    final tile = MergeSemantics(
      child: GlassContainer(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: iconColor, size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          notif.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ),
                      Text(
                        timeAgo,
                        style: TextStyle(
                          fontSize: 11,
                          color: cs.onSurface.withValues(alpha: 0.4),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    notif.body,
                    style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (widget.owner == null) return tile;
    // Resolve details on the server even when the inbox has an offer id.
    final VoidCallback? onTap = switch (notif.type) {
      'hiring_offer' => () =>
          openHiringOffer(context, notif.data?['requestId'] as String?),
      'board_invite' when notif.data != null =>
        () => FindJobModule.openInvitations(context,
            jobId: notif.data!['jobId'] as String?),
      'hiring_status' || 'board_application' || 'hiring_progress'
          when notif.data?.containsKey('applicationId') == true =>
        () => FindJobModule.applicationOpener(context)(
            notif.data!['applicationId'] as String?),
      'worker_job_access' => () =>
          handleWorkerJobAccessNotification(context, ref, fromUserGesture: true),
      'business_transfer' => () =>
          handleBusinessTransferNotification(context, ref, fromUserGesture: true),
      _ => null,
    };
    if (onTap == null) return tile;
    return Semantics(
      button: true,
      child: GxPressable(onTap: onTap, child: tile),
    );
  }

  IconData _getIcon(String type) {
    switch (type) {
      case 'business_transfer':
        return Icons.swap_horiz_rounded;
      case 'business_status':
        return Icons.storefront_outlined;
      case 'worker_job_access':
        return Icons.bolt_rounded;
      case 'board_application':
      case 'board_invite':
      case 'hiring_status':
      case 'hiring_offer':
      case 'hiring_progress':
        return Icons.work_outline;
      case 'new_booking':
        return Icons.add_circle_outline;
      case 'booking_accepted':
        return Icons.check_circle_outline;
      case 'job_started':
        return Icons.play_circle_outline;
      case 'job_completed':
        return Icons.verified_outlined;
      case 'cancelled':
        return Icons.cancel_outlined;
      default:
        return Icons.notifications_outlined;
    }
  }

  Color _getColor(String type) {
    switch (type) {
      case 'new_booking':
        return GixbeeTheme.brandOrange;
      case 'booking_accepted':
        return GixbeeTheme.accentBlue;
      case 'worker_job_access':
      case 'job_started':
        return GixbeeTheme.accentGreen;
      case 'job_completed':
        return GixbeeTheme.accentTeal;
      case 'cancelled':
        return GixbeeTheme.brandRed;
      default:
        return GixbeeTheme.textMed;
    }
  }

  String _formatTimeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${dt.day}/${dt.month}';
  }
}
