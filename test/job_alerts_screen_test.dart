import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/find_job_module.dart';
import 'package:gixbee/features/jobs/hiring_catalog.dart';
import 'package:gixbee/features/jobs/job_alerts_screen.dart';
import 'package:gixbee/features/jobs/job_types_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';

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
        return {'status': 'APPLIED'};
      case '/hiring/jobs/job-electric/not-interested':
        available.remove('electric');
        return {};
      default:
        throw StateError('Unexpected request: ${request.path}');
    }
  }
}

Future<void> _open(
  WidgetTester tester,
  _JobsApi api, {
  Widget? screen,
  double width = 390,
  double scale = 1,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 860));
  addTearDown(() => tester.binding.setSurfaceSize(null));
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

  testWidgets('job details share only after a fresh consent decision',
      (tester) async {
    final api = _JobsApi();
    await _open(tester, api);
    await _tap(tester, 'Electrician');
    expect(find.text('Matching profile: Electrician'), findsOneWidget);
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
    expect(find.text('Recent'), findsOneWidget);
    expect(find.text('GreenBuild'), findsOneWidget);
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
