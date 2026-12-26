import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/features/worker/go_live_screen.dart';
import 'package:gixbee/features/worker/worker_instant_eligibility.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/booking_repository.dart';
import 'package:gixbee/services/user_access.dart';
import 'package:gixbee/shared/models/user.dart';
import 'package:gixbee/shared/widgets/access_guard.dart';

class _Access extends UserAccessController {
  _Access(this.restricted);
  final bool restricted;

  @override
  UserAccess build() =>
      UserAccess(restrictions: {if (restricted) 'earn_hourly': null});
}

void main() {
  for (final restricted in [false, true]) {
    testWidgets('job access inbox tap respects Earn Hourly block ($restricted)',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      var requests = 0;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          userAccessProvider.overrideWith(() => _Access(restricted)),
          currentUserProvider.overrideWith((_) => User(id: 'pro', phone: '')),
          notificationsProvider.overrideWith((_) async => [
                AppNotification(
                  id: 'event',
                  title: 'Driver re-enabled',
                  body: 'Review your services.',
                  type: 'worker_job_access',
                  timestamp: DateTime.now(),
                ),
              ]),
          myBookingsProvider.overrideWith((_) async => []),
          goLiveDashboardProvider.overrideWith((_) async {
            requests++;
            // Re-enabling admin access does not override a new review.
            return {'verificationStatus': 'PENDING', 'isActive': false};
          }),
        ],
        child: const MaterialApp(home: NotificationsScreen()),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Driver re-enabled'));
      await tester.pumpAndSettle();
      if (restricted) {
        expect(find.byType(RestrictedAccessScreen), findsOneWidget);
        expect(find.byType(GoLiveScreen), findsNothing);
        expect(requests, 0);
      } else {
        expect(find.byType(GoLiveScreen), findsOneWidget);
        expect(find.text('View professional profile'), findsOneWidget);
        expect(requests, 1);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('foreground hint and repeated tap refresh open dashboards only',
      (tester) async {
    var shell = 0;
    var live = 0;
    late Future<void> Function(bool) deliver;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        userAccessProvider.overrideWith(() => _Access(false)),
        workerShellDashboardProvider.overrideWith((_) async {
          shell++;
          return {};
        }),
        goLiveDashboardProvider.overrideWith((_) async {
          live++;
          return {};
        }),
      ],
      child: MaterialApp(home: Consumer(builder: (context, ref, _) {
        ref.watch(workerShellDashboardProvider);
        ref.watch(goLiveDashboardProvider);
        deliver = (tap) => handleWorkerJobAccessNotification(context, ref,
            fromUserGesture: tap);
        return const Text('Existing page');
      })),
    ));
    await tester.pumpAndSettle();
    expect((shell, live), (1, 1));
    await deliver(false);
    await tester.pumpAndSettle();
    expect((shell, live), (2, 2));
    await deliver(true);
    await tester.pumpAndSettle();
    expect((shell, live), (3, 3));
    expect(find.text('Existing page'), findsOneWidget);
  });
}
