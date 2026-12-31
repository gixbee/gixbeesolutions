import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/application_tracker_screen.dart';
import 'package:gixbee/features/jobs/find_job_module.dart';
import 'package:gixbee/features/jobs/hiring_progress_screen.dart';
import 'package:gixbee/features/jobs/matched_job_detail_screen.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/services/notification_service.dart';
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
  test(
      'application taps survive local banner launches and respect the audience',
      () {
    for (final type in applicationNotificationTypes) {
      final field = type == 'hiring_progress' ? 'interestId' : 'applicationId';
      final message = NotificationService.localHiringLaunch(
          'type=$type&audience=candidate&recipientId=seeker&$field=right&requestId=other');
      expect(message!.data['recipientId'], 'seeker');
      expect(candidateApplicationTarget(message.data)?.id, 'right');
      expect(
          candidateApplicationTarget({...message.data, 'audience': 'employer'}),
          isNull);
    }
    expect(
        candidateApplicationTarget(
            {'type': 'hiring_progress', 'interestId': 'legacy'}),
        isNull);
    expect(
        candidateApplicationTarget(
            {'type': 'hiring_status', 'applicationId': 'legacy'})?.id,
        'legacy');
    final invite = NotificationService.localHiringLaunch(
        'type=board_invite&jobId=post&recipientId=seeker');
    expect(invite!.data['jobId'], 'post');
    expect(invite.data['recipientId'], 'seeker');
    expect(candidateApplicationTarget(invite.data), isNull);
    expect(NotificationService.localHiringLaunch('type=other'), isNull);
    final legacy = candidateApplicationTarget(
        {'type': 'hiring_status', 'requestId': 'not-an-application'});
    expect(legacy, isNotNull);
    expect(legacy!.id, isNull);
  });

  const mobile = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  Future<void> tapInbox(
      WidgetTester tester, Map<String, dynamic> event, Dio dio,
      {bool restricted = false}) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUserProvider.overrideWith((_) => User(id: 'seeker', phone: '')),
        notificationsProvider.overrideWith(
            (_) async => mergeNotifications([], [event], 'seeker')),
        userAccessProvider.overrideWith(() => _Access(restricted)),
        dioProvider.overrideWithValue(dio),
        journeyTrackerProvider.overrideWithValue(RecordingJourneyTracker()),
      ],
      child: const MaterialApp(home: NotificationsScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text(event['title'] as String));
    await tester.pumpAndSettle();
  }

  for (final kind in [
    'board_application',
    'hiring_status',
    'hiring_progress'
  ]) {
    testWidgets('$kind inbox tap opens the matching candidate application',
        (tester) async {
      final isInterest = kind == 'hiring_progress';
      final event = {
        'id': 'notification',
        'type': kind,
        'title': 'Application update',
        'body': 'Your application is under review.',
        'audience': 'candidate',
        if (isInterest)
          'interestId': 'my-application'
        else
          'applicationId': 'my-application',
        'timestamp': '2026-12-28T08:00:00Z',
      };
      final now = DateTime.now().toUtc();
      final calls = <String>[];
      final dio = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
          calls.add('${o.method} ${o.path}');
          h.resolve(Response(requestOptions: o, data: [
            // Newer applications can have the same title and employer.
            for (var i = 0; i < 5; i++)
              {
                'id': 'another-$i',
                'candidateStatus': 'UNDER_REVIEW',
                'createdAt': now.toIso8601String(),
                'jobPost': {'title': 'Driver', 'businessName': 'GreenBuild'},
              },
            {
              'id': 'my-application',
              'candidateStatus': 'SHORTLISTED',
              'createdAt':
                  now.subtract(const Duration(days: 1)).toIso8601String(),
              'jobPost': {
                'title': 'Driver',
                'businessName': 'GreenBuild',
                if (isInterest) 'requestId': 'different-request-id',
              },
              if (isInterest) ...{
                'jobChatId': 'my-application',
                'canChat': true,
                'contactRequested': true,
                'revision': 4,
              },
            },
          ]));
        }));
      await tapInbox(tester, event, dio);
      expect(calls, ['GET /hiring/my-applications']);
      expect(find.byType(FindJobModule), findsOneWidget);
      final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(nav.selectedIndex, 1);
      expect(find.byType(ApplicationTrackerScreen), findsOneWidget);
      expect(find.byType(HiringProgressScreen), findsNothing);
      expect(find.text('Application for Driver'), findsNothing);
      final card = find.byKey(const ValueKey('application-my-application'));
      Finder inCard(String text) =>
          find.descendant(of: card, matching: find.text(text));
      if (isInterest) {
        expect(find.text('Share your contact number?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(calls, ['GET /hiring/my-applications']);
      }
      expect(inCard('Shortlisted').hitTestable(), findsOneWidget);
      if (isInterest) {
        expect(inCard('Open Chat'), findsOneWidget);
        expect(inCard('Share My Contact Number'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    }, variant: mobile);
  }

  for (final scenario in ['pending', 'applied', 'legacy', 'restricted']) {
    testWidgets('board invite inbox opens Applications ($scenario)',
        (tester) async {
      final applied = scenario == 'applied';
      final restricted = scenario == 'restricted';
      final legacy = scenario == 'legacy';
      final now = DateTime.now().toUtc().toIso8601String();
      final event = {
        'id': 'notification',
        'type': 'board_invite',
        'title': 'Job invite',
        'body': 'GreenBuild invited you to apply for Driver',
        if (!legacy) 'jobId': 'post',
        'timestamp': now,
      };
      final calls = <String>[];
      final dio = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
          calls.add('${o.method} ${o.path}');
          final data = switch (o.path) {
            '/hiring/my-applications' => [
                if (applied)
                  {
                    'id': 'board-app',
                    'jobPost': {
                      'id': 'post',
                      'title': 'Driver',
                      'businessName': 'GreenBuild',
                    },
                    'candidateStatus': 'SHORTLISTED',
                    'createdAt': now,
                  },
              ],
            '/hiring/match/offers' => [
                for (final id in ['other', 'post'])
                  {
                    'id': 'board-$id',
                    'jobId': id,
                    'boardInvite': true,
                    'invited': true,
                    'open': true,
                    'jobType': 'Driver',
                    'businessName': 'GreenBuild',
                    'notifiedAt': now,
                  },
              ],
            _ => [],
          };
          h.resolve(Response(requestOptions: o, data: data));
        }));
      await tapInbox(tester, event, dio, restricted: restricted);
      expect(find.text('Invites'), findsNothing);
      if (restricted) {
        expect(find.byType(RestrictedAccessScreen), findsOneWidget);
        expect(calls, isEmpty);
      } else {
        expect(find.byType(ApplicationTrackerScreen), findsOneWidget);
        final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
        expect(nav.selectedIndex, 1);
        if (applied) {
          final card = find.byKey(const ValueKey('application-board-app'));
          expect(find.descendant(of: card, matching: find.text('Shortlisted')),
              findsOneWidget);
          expect(find.text('View job'), findsNothing);
        } else if (legacy) {
          expect(find.text('View job'), findsWidgets);
        } else {
          final card = find.byKey(const ValueKey('invitation-board-post'));
          final action =
              find.descendant(of: card, matching: find.text('View job'));
          expect(tester.element(action),
              tester.element(find.text('View job').first));
        }
        expect(calls, contains('GET /hiring/my-applications'));
        expect(calls, everyElement(startsWith('GET ')));
      }
      await tester.pumpWidget(const SizedBox());
    }, variant: mobile);
  }

  for (final restricted in [false, true]) {
    testWidgets(
        'offer inbox routes a request through Find a Job (blocked $restricted)',
        (tester) async {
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
      await tapInbox(tester, event, dio, restricted: restricted);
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
