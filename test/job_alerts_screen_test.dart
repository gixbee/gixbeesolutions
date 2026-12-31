import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/application_tracker_screen.dart';
import 'package:gixbee/features/jobs/find_job_module.dart';
import 'package:gixbee/features/jobs/hiring_catalog.dart';
import 'package:gixbee/features/jobs/job_alerts_screen.dart';
import 'package:gixbee/features/jobs/job_types_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/services/hiring_offer_refresh.dart';

/// Exercise the real repositories and capture what would be sent to the API.
class _JobsApi {
  final dio = Dio();
  final requests = <RequestOptions>[];
  final profiles = {'electric': 'Electrician', 'paint': 'Exterior Painter'};
  final available = {'electric', 'paint'};
  final paused = <String>{};
  final saved = <String>{};
  final applications = <Map<String, dynamic>>[];
  final posted = DateTime.now().toUtc().subtract(const Duration(hours: 6));
  bool offline = false;

  Iterable<RequestOptions> get feed =>
      requests.where((r) => r.path == '/hiring/jobs/matched');
  Iterable<RequestOptions> get actions =>
      requests.where((r) => r.method == 'POST');

  _JobsApi() {
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      requests.add(request);
      if (offline) {
        handler.reject(DioException(requestOptions: request));
        return;
      }
      handler.resolve(Response(
        requestOptions: request,
        statusCode: 200,
        data: _response(request),
      ));
    }));
  }

  Map<String, dynamic> job(String id) => {
        'id': 'job-$id',
        'isSaved': saved.contains('job-$id'),
        'title': 'Original vacancy title',
        'matchedProfileId': id,
        'matchedProfileName': profiles[id],
        'matchedPosition': profiles[id],
        'description': 'Work with an experienced team.',
        'businessName': id == 'electric' ? 'GreenBuild' : 'HomeCare',
        'location': 'Kollam, Kerala',
        'salaryMin': 18000,
        'createdAt': posted.toIso8601String(),
        'expiresAt': posted.add(const Duration(hours: 24)).toIso8601String(),
      };

  Object _response(RequestOptions request) {
    switch (request.path) {
      case '/talent/profile':
        return {
          'preferredRoles': profiles.values.toList(),
          'employmentTypes': ['FT'],
          'locationId': 'kollam',
          'profileStatus': 'ACTIVE',
          'jobAlertsEnabled': paused.length < profiles.length,
        };
      case '/hiring/match/preferences':
        return [
          for (final id in profiles.keys)
            {
              'id': id,
              'jobType': profiles[id],
              'matchingPaused': paused.contains(id)
            },
        ];
      case '/hiring/match/account-details':
        return {'ready': true};
      case '/hiring/my-applications':
        return applications;
      case '/talent/saved-jobs/toggle':
        final id = request.data['jobId'] as String;
        if (!saved.add(id)) saved.remove(id);
        return {};
      case '/hiring/jobs/matched':
        final filter = request.queryParameters['profileId'];
        final active = available.difference(paused);
        if (request.queryParameters['savedOnly'] == true) {
          active.removeWhere((id) => !saved.contains('job-$id'));
        }
        final items = [
          for (final id in active)
            if (filter == null || filter == id) job(id),
        ];
        return {
          'profiles': [
            for (final id in profiles.keys)
              {
                'id': id,
                'name': profiles[id],
                'count': active.contains(id) ? 1 : 0,
                'active': !paused.contains(id),
              },
          ],
          'items': items,
          'total': items.length,
          'allTotal': active.length,
        };
      case '/hiring/jobs/job-electric/interest':
        applications.add({
          'id': 'application-1',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'jobPost': job('electric'),
          'status': 'APPLIED',
        });
        available.remove('electric');
        return {'id': 'application-1', 'status': 'APPLIED'};
      case '/hiring/jobs/job-electric/not-interested':
        available.remove('electric');
        return {};
      default:
        throw StateError('Unexpected request: ${request.path}');
    }
  }
}

/// Two positions at company A and a third at a different company that
/// shares the same display name. Only the server knows the active policy.
class _CompanyApi extends _JobsApi {
  _CompanyApi() {
    profiles['driver'] = 'Driver';
    available.add('driver');
    saved.addAll(available.map((id) => 'job-$id'));
  }

  @override
  Map<String, dynamic> job(String id) => {
        ...super.job(id),
        'businessId': id == 'driver' ? 'company-b' : 'company-a',
        'businessName': 'GreenBuild',
      };

  @override
  Object _response(RequestOptions request) {
    final data = super._response(request);
    if (request.path == '/hiring/jobs/job-electric/interest' ||
        request.path == '/hiring/jobs/job-electric/not-interested') {
      available.remove('paint');
    }
    return data;
  }
}

class _DriverApi extends _JobsApi {
  static const offer = '/hiring/match/offers/request-1';
  static const accept =
      '/hiring/match/interests/interest-1/progress/accept-invite';
  bool closed = false;
  bool invited = false;
  bool boardInvite = false;
  Map<String, dynamic> get boardJob => {
        ...job('driver'),
        'requestId': null,
        'id': 'board-job',
      };

  _DriverApi() {
    profiles
      ..clear()
      ..['driver'] = 'Car Driver';
    available
      ..clear()
      ..add('driver');
  }

  @override
  Map<String, dynamic> job(String id) => {
        ...super.job(id),
        if (id == 'driver') ...{
          'id': 'interest-1',
          'title': 'Car Driver',
          'requestId': 'request-1',
          'employerId': 'employer-1',
          'businessName': 'City Cabs',
          'isActive': !closed,
        },
      };

  @override
  Object _response(RequestOptions request) {
    switch (request.path) {
      case '/hiring/match/offers':
        if (boardInvite) {
          return [
            // A retried notification must not produce a second card.
            for (final id in ['invite-1', 'invite-2'])
              {
                'boardInvite': true,
                'jobId': 'board-job',
                'jobType': 'Car Driver',
                'businessName': 'City Cabs',
                'id': id,
                'response': null,
                'open': applications.isEmpty,
                if (applications.isNotEmpty)
                  'applicationId': applications.single['id'],
              },
          ];
        }
        return [
          {
            ...job('driver'),
            'jobType': 'Car Driver',
            'invited': invited,
            'response': applications.isEmpty ? 'PENDING' : 'INTERESTED',
            'open': applications.isEmpty,
          },
        ];
      case '/hiring/jobs/board-job':
        return boardJob;
      case '/hiring/jobs/board-job/interest':
        applications.add({
          'id': 'board-application',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'jobPost': boardJob,
          'status': 'APPLIED',
          'jobChatId': 'board-application',
          'canChat': true,
        });
        return {'id': 'board-application', 'status': 'APPLIED'};
      case offer:
        return job('driver');
      case '$offer/saved':
        if (request.method == 'POST') {
          saved.add('job-driver');
        } else {
          saved.remove('job-driver');
        }
        return {};
      case accept:
      case '$offer/respond':
        available.remove('driver');
        final shared =
            request.path == accept || request.data['interested'] == true;
        if (shared) {
          applications.add({
            'id': 'interest-1',
            'createdAt': DateTime.now().toUtc().toIso8601String(),
            'jobPost': job('driver'),
            'status': 'APPLIED',
            'pipelineStage': 'CHATTING',
            'canChat': true,
            'jobChatId': 'interest-1',
            'candidateStatus': 'UNDER_REVIEW',
          });
        }
        return {
          'response': shared ? 'INTERESTED' : 'NOT_INTERESTED',
          if (shared) 'applicationId': 'interest-1',
        };
      case '/hiring/match/interests/interest-1/progress':
        return {
          'jobType': 'Car Driver',
          'businessName': 'City Cabs',
          'response': 'INTERESTED',
          'decision': 'PENDING',
          'progress': <String, dynamic>{},
        };
      default:
        return super._response(request);
    }
  }
}

void _offerHint(WidgetTester tester, {bool closed = false}) {
  final page =
      tester.element(find.byType(JobAlertsScreen, skipOffstage: false));
  ProviderScope.containerOf(page, listen: false)
      .read(hiringOfferRefreshProvider.notifier)
      .state = HiringOfferRefresh(requestId: 'request-1', closed: closed);
}

Future<void> _open(
  WidgetTester tester,
  _JobsApi api, {
  Widget? screen,
  double width = 390,
  double scale = 1,
}) async {
  // Overlays read the view metrics, so resize those along with the layout.
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 860);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(api.dio),
      hiringCatalogProvider.overrideWith((ref) async => HiringCatalog.fallback),
    ],
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: screen ??
          Scaffold(
              body: JobAlertsScreen(
                  now: () => api.posted.add(const Duration(hours: 6)))),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  final action = find.text(text).first;
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

void main() {
  const mobile = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  for (final live in [false, true]) {
    for (final details in [false, true]) {
      testWidgets(
          'View Application focuses one fresh match (live $live, details $details)',
          (tester) async {
        final api = live ? _DriverApi() : _JobsApi();
        await _open(tester, api, screen: const FindJobModule());
        if (details) await _tap(tester, live ? 'Car Driver' : 'Electrician');
        await _tap(tester, 'Interested');
        final share = find.text('Share Profile');
        await tester.ensureVisible(share);
        await tester.pumpAndSettle();
        await tester.tap(share);
        await tester.tap(share);
        await tester.pumpAndSettle();
        expect(api.actions, hasLength(1));
        final target = api.applications.single;
        target['candidateStatus'] = 'SHORTLISTED';
        target['createdAt'] =
            DateTime.now().subtract(const Duration(days: 1)).toIso8601String();
        api.applications.add({
          ...target,
          'id': 'different',
          'candidateStatus': 'UNDER_REVIEW',
          'createdAt': DateTime.now().toIso8601String(),
        });

        await _tap(tester, 'View Application');
        expect(find.byType(FindJobModule, skipOffstage: false), findsOneWidget);
        expect(
            tester
                .widget<NavigationBar>(find.byType(NavigationBar))
                .selectedIndex,
            1);
        final card = find.byKey(ValueKey("application-${target['id']}"));
        expect(
            find
                .descendant(of: card, matching: find.text('Shortlisted'))
                .hitTestable(),
            findsOneWidget);
        expect(find.text('All (2)'), findsOneWidget);
        expect(find.text('Application progress'), findsNothing);
        expect(find.text('Application details'), findsNothing);
        expect(api.requests.where((r) => r.path == '/hiring/my-applications'),
            hasLength(1));
        expect(api.actions, hasLength(1));
        await tester.pumpWidget(const SizedBox());
      }, variant: mobile);
    }
  }

  testWidgets('Jobs has no invitation bell and keeps the existing job controls',
      (tester) async {
    final api = _DriverApi();
    await _open(tester, api, screen: const FindJobModule(), width: 320);
    expect(find.byTooltip('Job invitations'), findsNothing);
    expect(find.byIcon(Icons.notifications_none_rounded), findsNothing);
    expect(find.text('Find jobs matching your profiles'), findsOneWidget);
    expect(find.text('All Profiles (1)'), findsOneWidget);
    expect(find.text('Car Driver (1)'), findsOneWidget);
    expect(find.byTooltip('Saved jobs'), findsOneWidget);
    expect(find.textContaining('24 hours only'), findsOneWidget);
    expect(find.text('Interested'), findsOneWidget);
    expect(find.text('Not Interested'), findsOneWidget);
    expect(
        api.requests.where((r) => r.path == '/hiring/match/offers'), isEmpty);
    await tester
        .tap(find.widgetWithText(NavigationDestination, 'Applications'));
    await tester.pumpAndSettle();
    expect(find.byType(ApplicationTrackerScreen), findsOneWidget);
    expect(
        api.requests.where((r) => r.path == '/hiring/match/offers'), isEmpty);
    await tester.tap(find.byTooltip('Job invitations'));
    await tester.pumpAndSettle();
    expect(find.text('Employer invitations'), findsOneWidget);
    expect(find.text('Invites'), findsNothing);
    expect(find.byType(ApplicationTrackerScreen), findsOneWidget);
    expect(find.text('View job'), findsOneWidget);
    expect(find.text('All (0)'), findsOneWidget);
    await tester.tap(find.byTooltip('Close invitations'));
    await tester.pumpAndSettle();
    expect(find.text('View job'), findsNothing);
    expect(api.requests.where((r) => r.path == '/hiring/match/offers'),
        hasLength(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: mobile);

  testWidgets(
      'Profile opens the inline invitations and board consent applies once',
      (tester) async {
    final api = _DriverApi()..boardInvite = true;
    await _open(tester, api,
        screen: const FindJobModule(initialIndex: 2), width: 320);
    await tester.tap(find.byTooltip('Job invitations'));
    await tester.pumpAndSettle();
    expect(find.byType(FindJobModule, skipOffstage: false), findsOneWidget);
    expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1);
    expect(find.text('View job'), findsOneWidget);
    expect(find.text('All (0)'), findsOneWidget);
    await _tap(tester, 'View job');
    expect(find.text('Job Details'), findsOneWidget);
    expect(find.text('City Cabs'), findsOneWidget);
    await _tap(tester, 'Interested');
    await _tap(tester, 'Cancel');
    expect(api.actions, isEmpty);
    await _tap(tester, 'Interested');
    await _tap(tester, 'Share Profile');
    expect(api.actions.single.path, '/hiring/jobs/board-job/interest');
    expect(api.actions.single.data,
        {'profileId': 'driver', 'shareContact': false});
    expect(find.text('All (1)'), findsOneWidget);
    expect(find.text('View job'), findsNothing);
    expect(find.text('Open Chat'), findsOneWidget);
    await _tap(tester, 'View Application');
    expect(find.byKey(const ValueKey('application-board-application')),
        findsOneWidget);
    expect(find.text('Under Review'), findsOneWidget);
    expect(api.actions, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  }, variant: mobile);

  testWidgets('board alerts focus the existing application by job ID',
      (tester) async {
    final api = _DriverApi()..boardInvite = true;
    api.applications.add({
      'id': 'board-application',
      'jobPost': {...api.job('driver'), 'requestId': null, 'id': 'board-job'},
      'createdAt': DateTime.now().toIso8601String(),
    });
    await _open(tester, api, screen: const FindJobModule());
    for (final stage in ['SHORTLISTED', 'REJECTED']) {
      api.applications.single['candidateStatus'] = stage;
      await FindJobModule.openInvitations(
          tester.element(find.byType(JobAlertsScreen)),
          jobId: 'board-job');
      await tester.pumpAndSettle();
      final focus = find.byKey(const ValueKey('application-board-application'));
      expect(
          find.descendant(
              of: focus,
              matching:
                  find.text(stage == 'REJECTED' ? 'Rejected' : 'Shortlisted')),
          findsOneWidget);
      expect(find.text('Employer invitations'), findsNothing);
      await tester.tap(find.widgetWithText(NavigationDestination, 'Jobs'));
      await tester.pumpAndSettle();
    }
    expect(api.requests.where((r) => r.path == '/hiring/my-applications'),
        hasLength(2));
    expect(
        api.requests.where((r) => r.path == '/hiring/match/offers'), isEmpty);
    expect(api.actions, isEmpty);
    await tester.pumpWidget(const SizedBox());
  }, variant: mobile);

  testWidgets(
      'expanding invitations keeps the active application filter and history',
      (tester) async {
    final api = _DriverApi();
    api.applications.add({
      'id': 'interest-1',
      'jobPost': api.job('driver'),
      'createdAt':
          DateTime.now().subtract(const Duration(days: 2)).toIso8601String(),
      'candidateStatus': 'REJECTED',
    });
    await _open(tester, api, screen: const FindJobModule(initialIndex: 1));
    await _tap(tester, 'Recent (0)');
    await tester.tap(find.byTooltip('Job invitations'));
    await tester.pumpAndSettle();
    expect(find.text('No pending invitations'), findsOneWidget);
    expect(find.text('Rejected'), findsNothing);
    expect(find.text('View job'), findsNothing);
    await _tap(tester, 'Old (1)');
    expect(find.byType(FindJobModule, skipOffstage: false), findsOneWidget);
    expect(find.text('All (1)'), findsOneWidget);
    expect(find.text('Rejected'), findsOneWidget);
    expect(find.text('Car Driver'), findsOneWidget);
    expect(api.actions, isEmpty);
    await tester.pumpWidget(const SizedBox());
  }, variant: mobile);

  testWidgets(
      'a new offer refreshes an empty Jobs tab and uses its matched profile',
      (tester) async {
    final api = _DriverApi()..available.clear();
    await _open(tester, api);
    expect(api.feed.single.method, 'GET');
    expect(api.feed.single.queryParameters['profilesOnly'], isTrue);
    expect(api.feed.single.queryParameters['includeOffers'], isTrue);
    expect(find.text('Car Driver (0)'), findsOneWidget);
    api.available.add('driver');
    _offerHint(tester);
    await tester.pumpAndSettle();
    expect(find.text('All Profiles (1)'), findsOneWidget);
    expect(find.text('Car Driver (1)'), findsOneWidget);
    expect(find.text('City Cabs'), findsOneWidget);
    await _tap(tester, 'Car Driver (1)');
    expect(api.feed.last.queryParameters['profileId'], 'driver');
    expect(find.text('City Cabs'), findsOneWidget);
    await tester.tap(find.byTooltip('Save job'));
    await tester.pumpAndSettle();
    expect(api.actions.single.path, '${_DriverApi.offer}/saved');
    await tester.tap(find.byTooltip('Saved jobs'));
    await tester.pumpAndSettle();
    expect(api.feed.last.queryParameters['savedOnly'], isTrue);
    expect(find.text('City Cabs'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove from saved jobs'));
    await tester.pumpAndSettle();
    expect(api.requests.singleWhere((r) => r.method == 'DELETE').path,
        '${_DriverApi.offer}/saved');
    expect(find.text('City Cabs'), findsNothing);
  });

  testWidgets(
      'resuming an empty feed fetches offers and decline uses the request ID',
      (tester) async {
    final api = _DriverApi()..available.clear();
    await _open(tester, api);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    api.available.add('driver');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('City Cabs'), findsOneWidget);
    await _tap(tester, 'Not Interested');
    expect(find.text('Duplicate job listing'), findsNothing);
    expect(api.actions, isEmpty);
    await _tap(tester, 'Submit');
    expect(api.actions.single.path, '${_DriverApi.offer}/respond');
    expect(api.actions.single.data, {'interested': false});
    expect(find.text('City Cabs'), findsNothing);
    expect(find.text('Car Driver (0)'), findsOneWidget);
  });

  testWidgets(
      'a notification opens an offer outside page one and shares only after consent',
      (tester) async {
    final api = _DriverApi()..available.clear();
    await _open(tester, api,
        screen: const FindJobModule(focusRequestId: 'request-1'));
    expect(api.requests.singleWhere((r) => r.path == _DriverApi.offer).method,
        'GET');
    expect(find.text('Job Details'), findsOneWidget);
    expect(find.text('City Cabs'), findsOneWidget);
    await _tap(tester, 'Interested');
    expect(find.text('Share my contact details'), findsNothing);
    await _tap(tester, 'Cancel');
    expect(api.actions, isEmpty);
    await _tap(tester, 'Interested');
    await _tap(tester, 'Share Profile');
    expect(api.actions.single.path, '${_DriverApi.offer}/respond');
    expect(api.actions.single.data, {'interested': true});
    expect(find.text('Job Details'), findsNothing);
    expect(find.text('City Cabs'), findsNothing);
  });

  for (final invited in [false, true]) {
    testWidgets('responding inline refreshes Applications (invited $invited)',
        (tester) async {
      final api = _DriverApi()..invited = invited;
      await _open(tester, api, screen: const FindJobModule(initialIndex: 1));
      expect(find.text('No applications yet'), findsOneWidget);
      await tester.tap(find.byTooltip('Job invitations'));
      await tester.pumpAndSettle();
      await _tap(tester, invited ? 'Accept invite' : "I'm Interested");
      await _tap(tester, 'Share profile');
      expect(api.actions.single.path,
          invited ? _DriverApi.accept : '${_DriverApi.offer}/respond');
      expect(find.text('View job'), findsNothing);
      expect(find.byType(ApplicationTrackerScreen), findsOneWidget);
      expect(find.text('All (1)'), findsOneWidget);
      expect(find.text('Recent (1)'), findsOneWidget);
      expect(find.text('City Cabs'), findsOneWidget);
      expect(find.text('Under Review'), findsOneWidget);
      expect(find.text('CHATTING'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpWidget(const SizedBox());
    }, variant: mobile);
  }

  testWidgets(
      'Interested on an offer tracks one application through employer decisions',
      (tester) async {
    final api = _DriverApi();
    await _open(tester, api, screen: const FindJobModule());
    await _tap(tester, 'Interested');
    await _tap(tester, 'Share Profile');
    expect(api.actions.single.path, '${_DriverApi.offer}/respond');
    await tester
        .tap(find.widgetWithText(NavigationDestination, 'Applications'));
    await tester.pumpAndSettle();
    expect(find.text('All (1)'), findsOneWidget);
    expect(find.text('Recent (1)'), findsOneWidget);
    expect(find.text('Car Driver'), findsOneWidget);
    expect(find.text('City Cabs'), findsOneWidget);
    expect(find.text('Under Review'), findsOneWidget);
    expect(find.text('Open Chat'), findsOneWidget);
    expect(find.text('Company Details'), findsNothing);
    await _tap(tester, 'Car Driver');
    expect(
        api.requests.where(
            (r) => r.path == '/hiring/match/interests/interest-1/progress'),
        hasLength(1));
    expect(find.text('Application details'), findsOneWidget);
    expect(find.text('Application progress'), findsNothing);
    expect(
        find.descendant(
            of: find.byType(BottomSheet), matching: find.text('Under Review')),
        findsOneWidget);
    expect(find.text('CHATTING'), findsNothing);
    expect(find.text('Withdraw application'), findsNothing);
    api.applications.single.addAll({
      'pipelineStage': 'INTERVIEW_PROPOSED',
      'candidateStatus': 'SHORTLISTED',
    });
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Shortlisted'), findsOneWidget);
    expect(find.text('Open Chat'), findsOneWidget);
    api.applications.single.addAll({
      'status': 'REJECTED',
      'pipelineStage': 'NOT_SELECTED',
      'candidateStatus': 'REJECTED',
      'canChat': false,
    });
    final page = tester.element(find.byType(ApplicationTrackerScreen));
    ProviderScope.containerOf(page, listen: false)
        .read(hiringOfferRefreshProvider.notifier)
        .state = HiringOfferRefresh();
    await tester.pumpAndSettle();
    expect(find.text('Rejected'), findsOneWidget);
    expect(find.text('Shortlisted'), findsNothing);
    // Retain access to the read-only conversation until its deadline.
    expect(find.text('Open Chat'), findsOneWidget);
    expect(find.text('All (1)'), findsOneWidget);
    expect(find.text('Recent (1)'), findsOneWidget);
    expect(api.actions, hasLength(1));
  });

  testWidgets('a closure disables an open offer detail and removes its listing',
      (tester) async {
    final api = _DriverApi();
    await _open(tester, api);
    await _tap(tester, 'Car Driver');
    expect(find.text('Job Details'), findsOneWidget);
    expect(find.text('Car Driver'), findsOneWidget);
    api.closed = true;
    api.available.clear();
    _offerHint(tester, closed: true);
    await tester.pumpAndSettle();
    expect(find.text('Interested'), findsNothing);
    expect(find.text('This job is no longer available.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('All Profiles (0)'), findsOneWidget);
    expect(find.text('City Cabs'), findsNothing);
    expect(api.actions, isEmpty);
  });

  testWidgets('a missing notification target cannot be applied to',
      (tester) async {
    final api = _DriverApi()..available.clear();
    api.dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (request, handler) {
      if (request.path != _DriverApi.offer) return handler.next(request);
      handler.reject(DioException(
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: 404),
      ));
    }));
    await _open(tester, api,
        screen:
            const Scaffold(body: JobAlertsScreen(focusRequestId: 'request-1')));
    expect(find.text('This job is no longer available.'), findsOneWidget);
    expect(find.text('Interested'), findsNothing);
    expect(api.actions, isEmpty);
  });

  for (final interested in [true, false]) {
    testWidgets(
        'a response rechecks all company offers and profile counts (interested $interested)',
        (tester) async {
      final api = _CompanyApi();
      await _open(tester, api, width: 740);
      if (!interested) {
        await tester.tap(find.byTooltip('Saved jobs'));
        await tester.pumpAndSettle();
      }
      expect(find.text('All Profiles (3)'), findsOneWidget);
      await _tap(tester, interested ? 'Interested' : 'Not Interested');
      await _tap(tester, interested ? 'Share Profile' : 'Submit');
      expect(api.feed.last.queryParameters['savedOnly'] == true, !interested);
      expect(find.text('All Profiles (1)'), findsOneWidget);
      expect(find.text('Electrician (0)'), findsOneWidget);
      expect(find.text('Exterior Painter (0)'), findsOneWidget);
      expect(find.text('Exterior Painter'), findsNothing);
      expect(find.text('Driver'), findsOneWidget);
      expect(find.text('GreenBuild'), findsOneWidget);
      expect(api.applications, hasLength(interested ? 1 : 0));
      expect(api.actions, hasLength(1));
    }, variant: mobile);
  }

  testWidgets(
      'an application decision invalidates an open board job at that company',
      (tester) async {
    final api = _CompanyApi();
    await _open(tester, api, width: 740);
    await _tap(tester, 'Electrician');
    expect(find.text('Interested'), findsOneWidget);
    api.available.removeAll(['electric', 'paint']);
    api.dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (request, handler) {
      if (request.path != '/hiring/jobs/job-electric') {
        return handler.next(request);
      }
      handler.reject(DioException(
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: 404),
      ));
    }));
    final page =
        tester.element(find.byType(JobAlertsScreen, skipOffstage: false));
    ProviderScope.containerOf(page, listen: false)
        .read(hiringOfferRefreshProvider.notifier)
        .state = HiringOfferRefresh();
    await tester.pumpAndSettle();
    expect(find.text('Interested'), findsNothing);
    expect(find.text('This job is no longer available.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('All Profiles (1)'), findsOneWidget);
    expect(find.text('Driver'), findsOneWidget);
    expect(api.actions, isEmpty);
  });

  for (final live in [false, true]) {
    testWidgets(
        'a stale bookmark refreshes the feed and detail without closing other offers (live $live)',
        (tester) async {
      final api = _DriverApi();
      api.profiles['electric'] = 'Electrician';
      api.available.add('electric');
      await _open(tester, api, width: 740);
      await _tap(tester, live ? 'Car Driver' : 'Electrician');
      expect(find.text('Interested'), findsOneWidget);
      final path =
          live ? '${_DriverApi.offer}/saved' : '/talent/saved-jobs/toggle';
      api.dio.interceptors.insert(0,
          InterceptorsWrapper(onRequest: (request, handler) {
        if (request.path == path) {
          api.available.remove(live ? 'driver' : 'electric');
        } else if (request.path != '/hiring/jobs/job-electric') {
          return handler.next(request);
        }
        handler.reject(DioException(
          requestOptions: request,
          response:
              Response(requestOptions: request, statusCode: live ? 409 : 404),
        ));
      }));
      await tester.tap(find.byTooltip('Save job'));
      await tester.pumpAndSettle();
      expect(find.text('Interested'), findsNothing);
      expect(find.text('This job is no longer available.'), findsWidgets);
      final page =
          tester.element(find.byType(JobAlertsScreen, skipOffstage: false));
      final hint = ProviderScope.containerOf(page, listen: false)
          .read(hiringOfferRefreshProvider);
      expect(hint?.closed, live);
      expect(hint?.requestId, live ? 'request-1' : null);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('All Profiles (1)'), findsOneWidget);
      expect(find.text(live ? 'Electrician' : 'Car Driver'), findsOneWidget);
      expect(find.text(live ? 'Car Driver' : 'Electrician'), findsNothing);
    });
  }

  testWidgets('a temporary bookmark failure leaves the job available',
      (tester) async {
    final api = _DriverApi();
    await _open(tester, api);
    api.offline = true;
    await tester.tap(find.byTooltip('Save job'));
    await tester.pumpAndSettle();
    expect(find.text('Could not update saved jobs. Please try again.'),
        findsOneWidget);
    expect(find.text('City Cabs'), findsOneWidget);
    expect(find.byTooltip('Save job'), findsOneWidget);
    expect(api.feed, hasLength(1));
  });

  testWidgets('active profiles drive server filters, counts and job names',
      (tester) async {
    final api = _JobsApi();
    await _open(tester, api);
    expect(api.feed.single.queryParameters['profilesOnly'], isTrue);
    expect(api.feed.single.queryParameters, isNot(contains('profileId')));
    expect(find.text('All Profiles (2)'), findsOneWidget);
    expect(find.text('Electrician (1)'), findsOneWidget);
    expect(find.text('Exterior Painter (1)'), findsOneWidget);
    for (final label in [
      'Best Match',
      'Nearby',
      'New',
      'Original vacancy title'
    ]) {
      expect(find.text(label), findsNothing);
    }
    expect(find.text('GreenBuild'), findsOneWidget);
    expect(find.text('HomeCare'), findsOneWidget);
    expect(find.text('Electrician'), findsWidgets);
    expect(find.textContaining('Kollam'), findsWidgets);
    expect(find.textContaining(RegExp(r'18,?000')), findsWidgets);
    expect(find.textContaining('18h'), findsWidgets);
    expect(find.textContaining('Posted'), findsWidgets);

    await _tap(tester, 'Exterior Painter (1)');
    expect(api.feed.last.queryParameters['profileId'], 'paint');
    expect(find.text('GreenBuild'), findsNothing);
    expect(find.text('HomeCare'), findsOneWidget);
    await _tap(tester, 'All Profiles (2)');
    expect(api.feed.last.queryParameters, isNot(contains('profileId')));
    expect(find.text('GreenBuild'), findsOneWidget);
  });

  testWidgets(
      'bookmarks can be saved, filtered and removed without changing profile',
      (tester) async {
    final api = _JobsApi();
    await _open(tester, api);
    expect(api.feed.single.queryParameters, isNot(contains('savedOnly')));
    await tester.tap(find.byTooltip('Save job').first);
    await tester.pumpAndSettle();
    expect(api.actions.single.data, {'jobId': 'job-electric'});
    expect(find.byTooltip('Remove from saved jobs'), findsOneWidget);
    await _tap(tester, 'Electrician (1)');
    await tester.tap(find.byTooltip('Saved jobs'));
    await tester.pumpAndSettle();
    expect(api.feed.last.queryParameters['savedOnly'], isTrue);
    expect(api.feed.last.queryParameters['profileId'], 'electric');
    await _tap(tester, 'All Profiles (1)');
    expect(api.feed.last.queryParameters['savedOnly'], isTrue);
    expect(find.text('GreenBuild'), findsOneWidget);
    expect(find.text('HomeCare'), findsNothing);
    await tester.tap(find.byTooltip('Remove from saved jobs'));
    await tester.pumpAndSettle();
    expect(api.saved, isEmpty);
    expect(find.text('GreenBuild'), findsNothing);
  });

  testWidgets('late results cannot replace the newly selected profile',
      (tester) async {
    final api = _JobsApi();
    final delayed = Completer<void>();
    api.dio.interceptors.insert(0, InterceptorsWrapper(
      onRequest: (request, handler) async {
        if (request.queryParameters['profileId'] == 'electric') {
          await delayed.future;
        }
        handler.next(request);
      },
    ));
    await _open(tester, api, width: 740);
    await tester.tap(find.text('Electrician (1)'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.text('All Profiles (2)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('HomeCare'), findsOneWidget);
    delayed.complete();
    await tester.pumpAndSettle();
    expect(api.feed.last.queryParameters['profileId'], 'electric');
    expect(find.text('HomeCare'), findsOneWidget);
    expect(find.text('GreenBuild'), findsOneWidget);
  });

  testWidgets('all profiles paused leaves no jobs and offers profile editing',
      (tester) async {
    final api = _JobsApi()..paused.addAll(['electric', 'paint']);
    var edit = false;
    await _open(tester, api,
        screen:
            Scaffold(body: JobAlertsScreen(onEditProfile: () => edit = true)));
    expect(find.text('Interested'), findsNothing);
    await _tap(tester, 'Edit Profile');
    expect(edit, isTrue);
  });

  testWidgets('a network error offers retry instead of an empty feed',
      (tester) async {
    final api = _JobsApi()..offline = true;
    await _open(tester, api);
    expect(find.text('Could not load jobs'), findsOneWidget);
    expect(find.text('No jobs available right now'), findsNothing);
    api.offline = false;
    await _tap(tester, 'Refresh Jobs');
    expect(find.text('GreenBuild'), findsOneWidget);
  });

  testWidgets(
      'empty state reflects selected profile and refreshes that profile',
      (tester) async {
    final api = _JobsApi()..available.clear();
    await _open(tester, api);
    expect(find.text('No jobs available right now'), findsOneWidget);
    await _tap(tester, 'Electrician (0)');
    expect(
        find.text('No Electrician jobs available right now'), findsOneWidget);
    api.available.addAll(['electric', 'paint']);
    await _tap(tester, 'Refresh Jobs');
    expect(api.feed.last.queryParameters['profileId'], 'electric');
    expect(find.text('GreenBuild'), findsOneWidget);
    expect(find.text('HomeCare'), findsNothing);
  });

  testWidgets('jobs disappear at the 24-hour boundary while the feed is open',
      (tester) async {
    final api = _JobsApi();
    var now =
        api.posted.add(const Duration(hours: 23, minutes: 59, seconds: 59));
    await _open(tester, api,
        screen: Scaffold(body: JobAlertsScreen(now: () => now)));
    expect(find.text('GreenBuild'), findsOneWidget);
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('GreenBuild'), findsNothing);
    expect(find.text('Interested'), findsNothing);
    expect(find.text('No jobs available right now'), findsOneWidget);
  });

  testWidgets(
      'cancelling feedback preserves the job, submitting needs no reason',
      (tester) async {
    final api = _JobsApi();
    await _open(tester, api);
    await _tap(tester, 'Not Interested');
    expect(find.text('Not Interested?'), findsOneWidget);
    expect(
        find.text('Would you like to tell us why? (Optional)'), findsOneWidget);
    for (final reason in [
      'Job description is unclear',
      'Job details are incorrect',
      'Duplicate job listing',
      'Employer seems suspicious',
      'Already found work',
      'Other',
    ]) {
      expect(find.text(reason), findsOneWidget);
    }
    await _tap(tester, 'Duplicate job listing');
    await _tap(tester, 'Cancel');
    expect(api.actions, isEmpty);
    expect(find.text('GreenBuild'), findsOneWidget);
    await _tap(tester, 'Not Interested');
    await _tap(tester, 'Submit');
    expect(api.actions.single.path, '/hiring/jobs/job-electric/not-interested');
    expect(api.actions.single.data, isEmpty);
    expect(find.text('GreenBuild'), findsNothing);
    expect(find.text('HomeCare'), findsOneWidget);
  });

  testWidgets('only the last selected feedback reason is sent', (tester) async {
    final api = _JobsApi();
    await _open(tester, api);
    await _tap(tester, 'Not Interested');
    await _tap(tester, 'Job details are incorrect');
    await _tap(tester, 'Duplicate job listing');
    await _tap(tester, 'Submit');
    expect(api.actions.single.data, {'reason': 'DUPLICATE'});
  });

  for (final consent in [false, true]) {
    testWidgets(
        'Interested sends the matched profile with contact consent $consent',
        (tester) async {
      final api = _JobsApi();
      await _open(tester, api);
      await _tap(tester, 'Interested');
      expect(api.actions, isEmpty);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      if (consent) await _tap(tester, 'Share my contact details');
      await _tap(tester, 'Share Profile');
      expect(api.actions.single.path, '/hiring/jobs/job-electric/interest');
      expect(api.actions.single.data,
          {'profileId': 'electric', 'shareContact': consent});
      expect(find.text('GreenBuild'), findsNothing);
    });
  }

  for (final smart in [true, false]) {
    testWidgets(
        'bookmarks stay in sync between details and the feed (offer $smart)',
        (tester) async {
      final api = smart ? _DriverApi() : _JobsApi();
      final title = smart ? 'Car Driver' : 'Electrician';
      await _open(tester, api);
      await _tap(tester, title);
      await tester.tap(find.byTooltip('Save job'));
      await tester.pumpAndSettle();
      expect(api.actions.single.path,
          smart ? '${_DriverApi.offer}/saved' : '/talent/saved-jobs/toggle');
      expect(find.byTooltip('Remove from saved jobs'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Remove from saved jobs'), findsOneWidget);
      await _tap(tester, title);
      await tester.tap(find.byTooltip('Remove from saved jobs'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(api.saved, isEmpty);
      expect(find.byTooltip('Remove from saved jobs'), findsNothing);
    });
  }

  testWidgets('job details share only after a fresh consent decision',
      (tester) async {
    final api = _JobsApi();
    await _open(tester, api);
    await _tap(tester, 'Electrician');
    expect(find.text('Job Details'), findsOneWidget);
    expect(find.text('Original vacancy title'), findsOneWidget);
    expect(find.text('GreenBuild'), findsOneWidget);
    await _tap(tester, 'Interested');
    await _tap(tester, 'Share my contact details');
    await _tap(tester, 'Cancel');
    expect(api.actions, isEmpty);
    await _tap(tester, 'Interested');
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await _tap(tester, 'Share Profile');
    expect(api.actions.single.data,
        {'profileId': 'electric', 'shareContact': false});
    expect(find.text('GreenBuild'), findsNothing);
  });

  testWidgets('a job expiring during consent cannot be shared', (tester) async {
    final api = _JobsApi();
    var now = api.posted.add(const Duration(hours: 23));
    await _open(tester, api,
        screen: Scaffold(body: JobAlertsScreen(now: () => now)));
    await _tap(tester, 'Interested');
    now = now.add(const Duration(hours: 1));
    await _tap(tester, 'Share Profile');
    expect(api.actions, isEmpty);
    expect(find.text('This job has expired.'), findsOneWidget);
  });

  testWidgets('narrow job cards keep long positions, pay and actions readable',
      (tester) async {
    final api = _JobsApi()
      ..profiles['electric'] = 'Control & Automation Engineer';
    await _open(tester, api, width: 320, scale: 1.4);
    expect(find.textContaining(RegExp(r'18,?000')), findsWidgets);
    await _tap(tester, 'Not Interested');
    await _tap(tester, 'Cancel');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Find a Job has three destinations and shows submitted interest',
      (tester) async {
    final api = _JobsApi();
    await _open(tester, api, screen: const FindJobModule());
    expect(
        tester
            .widgetList<NavigationDestination>(
                find.byType(NavigationDestination))
            .map((destination) => destination.label),
        ['Jobs', 'Applications', 'Profile']);
    await _tap(tester, 'Interested');
    await _tap(tester, 'Share Profile');
    await tester
        .tap(find.widgetWithText(NavigationDestination, 'Applications'));
    await tester.pumpAndSettle();
    expect(find.text('Recent (1)'), findsOneWidget);
    expect(find.text('GreenBuild'), findsOneWidget);
    expect(find.text('Under Review'), findsOneWidget);
    api.applications.single['status'] = 'INTERVIEW';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Shortlisted'), findsOneWidget);
    expect(find.text('All (1)'), findsOneWidget);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Profile'));
    await tester.pumpAndSettle();
    expect(find.byType(JobTypesScreen), findsOneWidget);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Jobs'));
    await tester.pumpAndSettle();
    expect(find.byType(JobAlertsScreen), findsOneWidget);
    expect(find.text('GreenBuild'), findsNothing);
    expect(find.text('HomeCare'), findsOneWidget);
  });
}
