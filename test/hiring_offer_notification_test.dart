import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/find_job_module.dart';
import 'package:gixbee/features/jobs/matched_job_detail_screen.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/services/user_access.dart';
import 'package:gixbee/shared/models/user.dart';
import 'package:gixbee/shared/widgets/access_guard.dart';

import 'recording_journey_tracker.dart';

class _Access extends UserAccessController {
  _Access(this.restricted);

  final bool restricted;

  @override
  UserAccess build() =>
      UserAccess(restrictions: {if (restricted) 'find_job': null});
}

void main() {
  for (final kind in ['board_application', 'hiring_status']) {
    testWidgets('$kind inbox tap opens the matching candidate application',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      final event = {
        'id': 'notification',
        'type': kind,
        'title': 'Application update',
        'body': 'You have been shortlisted!',
        'applicationId': 'my-application',
        'timestamp': '2026-12-28T08:00:00Z',
      };
      final dio = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
          h.resolve(Response(requestOptions: o, data: [
            {
              'id': 'my-application',
              'candidateStatus': 'SHORTLISTED',
              'createdAt': DateTime.now().toUtc().toIso8601String(),
              'jobPost': {'title': 'Driver', 'businessName': 'GreenBuild'},
            },
          ]));
        }));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          currentUserProvider
              .overrideWith((_) => User(id: 'seeker', phone: '')),
          notificationsProvider.overrideWith(
              (_) async => mergeNotifications([], [event], 'seeker')),
          userAccessProvider.overrideWith(() => _Access(false)),
          dioProvider.overrideWithValue(dio),
          journeyTrackerProvider.overrideWithValue(RecordingJourneyTracker()),
        ],
        child: const MaterialApp(home: NotificationsScreen()),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Application update'));
      await tester.pumpAndSettle();
      final module = tester.widget<FindJobModule>(
          find.byType(FindJobModule, skipOffstage: false));
      expect(module.initialIndex, 1);
      expect(module.focusApplicationId, 'my-application');
      expect(find.text('Application for Driver'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final restricted in [false, true]) {
    testWidgets(
        'offer inbox routes a request through Find a Job (blocked $restricted)',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      const event = {
        'id': 'notification',
        'type': 'hiring_offer',
        'title': 'Car Driver opportunity',
        'body': 'A new job is available',
        'requestId': 'driver-job',
        'timestamp': '2026-12-26T08:00:00Z',
      };
      final calls = <String>[];
      final dio = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
          calls.add(o.path);
          final job = {
            'id': 'driver-job',
            'requestId': 'driver-job',
            'title': 'Car Driver',
            'matchedProfileId': 'driver-profile',
            'createdAt': DateTime.now().toUtc().toIso8601String(),
            'expiresAt': DateTime.now()
                .toUtc()
                .add(const Duration(hours: 24))
                .toIso8601String(),
          };
          h.resolve(Response(
              requestOptions: o,
              data: o.path == '/hiring/match/offers/driver-job'
                  ? job
                  : {
                      'items': [job],
                      'total': 1
                    }));
        }));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          currentUserProvider
              .overrideWith((_) => User(id: 'seeker', phone: '')),
          notificationsProvider.overrideWith(
              (_) async => mergeNotifications([], [event], 'seeker')),
          userAccessProvider.overrideWith(() => _Access(restricted)),
          dioProvider.overrideWithValue(dio),
          journeyTrackerProvider.overrideWithValue(RecordingJourneyTracker()),
        ],
        child: const MaterialApp(home: NotificationsScreen()),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Car Driver opportunity'));
      await tester.pumpAndSettle();
      final module = find.byType(FindJobModule, skipOffstage: false);
      if (restricted) {
        expect(find.byType(RestrictedAccessScreen), findsOneWidget);
        expect(module, findsNothing);
        expect(calls, isEmpty);
      } else {
        expect(
            tester.widget<FindJobModule>(module).focusRequestId, 'driver-job');
        expect(calls, contains('/hiring/match/offers/driver-job'));
        final detail = tester.widget<MatchedJobDetailScreen>(
            find.byType(MatchedJobDetailScreen));
        expect(detail.job.title, 'Car Driver');
        expect(detail.job.matchedProfileId, 'driver-profile');
      }
      await tester.pumpWidget(const SizedBox());
    });
  }
}
