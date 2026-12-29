import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/hiring_location_pay.dart';
import 'package:gixbee/features/business/hiring_requests_screen.dart';
import 'package:gixbee/features/business/recommended_candidates_screen.dart';
import 'package:gixbee/repositories/hiring_repository.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/shared/models/job_post.dart';
import 'package:gixbee/theme.dart';

import '../../recording_journey_tracker.dart';

void main() {
  test('legacy jobs and nested matches restore the correct arrangements', () {
    expect(JobPost.fromJson({}).workModes, ['ONSITE']);
    expect(JobPost.fromJson({'workMode': 'REMOTE', 'workModes': []}).workModes,
        ['REMOTE']);
    final job = JobPost.fromJson({
      'workMode': 'ONSITE',
      'match': {
        'workModes': ['remote', 'HYBRID', 'REMOTE']
      },
      'locationId': 'workplace',
    });
    expect(job.workModes, ['HYBRID', 'REMOTE']);
    expect(job.workMode, 'HYBRID');
    expect(job.locationId, 'workplace');
    expect(JobPost.fromJson(job.toJson()).workModes, job.workModes);
  });

  testWidgets(
      'each arrangement toggles independently and all subsets round trip',
      (tester) async {
    var selection = <String>{};
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: [GxColors.light]),
        home: Scaffold(
          body: StatefulBuilder(
              builder: (context, update) => HiringWorkModeCards.multiple(
                    employer: true,
                    selected: selection,
                    onSelect: (code) => update(
                        () => selection = toggleWorkMode(selection, code)),
                  )),
        )));
    expect(find.text('Work Arrangement'), findsOneWidget);
    expect(find.text('Select the work arrangements available for this job.'),
        findsOneWidget);
    for (final (label, modes) in [
      ('Work at office', ['ONSITE']),
      ('Office + remote', ['ONSITE', 'HYBRID']),
      ('Onsite', ['HYBRID']),
      ('Work remotely', ['HYBRID', 'REMOTE']),
      ('Onsite', ['ONSITE', 'HYBRID', 'REMOTE']),
      ('Hybrid', ['ONSITE', 'REMOTE']),
      ('Onsite', ['REMOTE']),
      ('Remote', <String>[]),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(selection.toList(), modes);
      expect(find.byIcon(Icons.check), findsNWidgets(modes.length));
      expect(find.byIcon(Icons.check_box_outline_blank_rounded),
          findsNWidgets(3 - modes.length));
      expect(find.text('Select at least one work arrangement.'),
          modes.isEmpty ? findsOneWidget : findsNothing);
      if (modes.isNotEmpty) {
        final json = JobPost.fromJson({'workModes': modes}).toJson();
        expect(json['workMode'], modes.first);
        expect(json['workModes'], modes);
        expect(needsWorkLocation(modes), modes.first != 'REMOTE');
      }
    }
  });

  for (final board in [false, true]) {
    testWidgets(
        board
            ? 'board remote job edit requires a place, saves and reopens'
            : 'collecting request shows the remote arrangement read-only',
        (tester) async {
      final dio = Dio();
      const jobPath = '/hiring/jobs/abc';
      final data = <String, dynamic>{
        'id': 'abc',
        'title': 'Engineer',
        'jobType': 'Engineer',
        'workMode': 'REMOTE',
        'location': 'Remote',
        'status': 'COLLECTING',
        'isActive': true,
        'deadlineAt': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 2))
            .toIso8601String(),
      };
      final writes = <RequestOptions>[];
      var matchRequests = 0;
      dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
        Object response = data;
        if (request.method == 'PATCH') {
          writes.add(request);
          data.addAll(Map<String, dynamic>.from(request.data as Map));
        } else if (request.path == '/hiring/my-jobs') {
          response = [data];
        } else if (request.path == '$jobPath/matches') {
          matchRequests++;
          response = [];
        } else if (request.path == '/hiring/locations/search') {
          response = {
            'items': [
              {'id': 'town', 'name': 'Kochi', 'stateName': 'Kerala'}
            ]
          };
        }
        handler.resolve(
            Response(requestOptions: request, data: response, statusCode: 200));
      }));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          matchingRepositoryProvider.overrideWithValue(MatchingRepository(dio)),
          hiringRepositoryProvider.overrideWithValue(HiringRepository(dio)),
          journeyTrackerProvider.overrideWithValue(RecordingJourneyTracker()),
        ],
        child: MaterialApp(
            home: board
                ? const RecommendedCandidatesScreen()
                : const HiringRequestDetailScreen(requestId: 'abc')),
      ));
      await tester.pumpAndSettle();
      if (!board) {
        expect(find.text('Remote'), findsOneWidget);
        expect(find.text('Edit work arrangement'), findsNothing);
        expect(find.text('Add job location'), findsNothing);
        expect(writes, isEmpty);
        return;
      }

      Future<void> tap(String text) async {
        final target = find.text(text);
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Set<String> selected() => tester
          .widget<HiringWorkModeCards>(find.byType(HiringWorkModeCards))
          .selected;
      bool canSave() =>
          tester
              .widget<FilledButton>(
                  find.widgetWithText(FilledButton, 'Save changes'))
              .onPressed !=
          null;
      await tap('Edit work arrangement');
      expect(selected(), {'REMOTE'});
      await tap('Remote');
      expect(canSave(), isFalse);
      await tap('Cancel');
      expect(writes, isEmpty);
      await tap('Edit work arrangement');
      expect(selected(), {'REMOTE'});
      await tap('Hybrid');
      expect(canSave(), isFalse);
      await tester.enterText(find.byType(TextField), 'Koc');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await tap('Kochi');
      expect(canSave(), isTrue);
      await tap('Save changes');
      expect(writes.single.path, '$jobPath/work-modes');
      expect(writes.single.data, {
        'workModes': ['HYBRID', 'REMOTE'],
        'locationId': 'town',
        'location': 'Kochi, Kerala',
      });
      expect(matchRequests, 2);
      await tap('Edit work arrangement');
      expect(selected(), {'HYBRID', 'REMOTE'});
      expect(find.byType(TextField), findsNothing);
      await tap('Onsite');
      await tap('Save changes');
      expect(writes.last.data, {
        'workModes': ['ONSITE', 'HYBRID', 'REMOTE']
      });
      // A position can change after this posting was created. Older job
      // records may have only a Remote placeholder when the flag is disabled.
      data['isWorkModeApplicable'] = false;
      data.remove('locationId');
      data['location'] = 'Remote';
      await tap('Edit work schedule');
      await tap('Save changes');
      expect(find.text('Edit work arrangement'), findsNothing);
      expect(find.textContaining('Work arrangement ·'), findsNothing);
      expect(find.text('Edit work schedule'), findsOneWidget);
      await tap('Add job location');
      expect(find.byType(HiringWorkModeCards), findsNothing);
      expect(canSave(), isFalse);
      await tester.enterText(find.byType(TextField), 'Koc');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      await tap('Kochi');
      await tap('Save changes');
      expect(writes.last.data, {
        'locationId': 'town',
        'location': 'Kochi, Kerala',
      });
      expect(find.text('Add job location'), findsNothing);
      expect(find.text('Edit work arrangement'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
