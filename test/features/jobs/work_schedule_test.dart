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
import 'package:gixbee/theme.dart';

import '../../recording_journey_tracker.dart';

void main() {
  for (final employer in [false, true]) {
    testWidgets('all 7 combinations and empty state, employer=$employer',
        (tester) async {
      await tester.binding.setSurfaceSize(Size(employer ? 820 : 375, 650));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var selected = <String>{};
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: [GxColors.light]),
        home: Scaffold(
            body: StatefulBuilder(
          builder: (_, update) => WorkScheduleChoices(
            employer: employer,
            selected: selected,
            onSelect: (code) =>
                update(() => selected = toggleWorkSchedule(selected, code)),
          ),
        )),
      ));
      expect(
          find.text(employer
              ? 'Select one or more shifts available for this job.'
              : 'Select one or more shifts you are willing to work.'),
          findsOneWidget);
      for (final example in [
        '(e.g. 8 AM – 5 PM)',
        '(Rotational Shifts)',
        '(e.g. 8 PM – 6 AM)'
      ]) {
        expect(find.text(example), findsOneWidget);
      }
      // Visit each state by changing just one shift at a time.
      for (final (label, expected) in [
        ('Day Time Job', ['DAY']),
        ('(Rotational Shifts)', ['DAY', 'SHIFT']),
        ('Day Time Job', ['SHIFT']),
        ('Night Time Job', ['SHIFT', 'NIGHT']),
        ('Day Time Job', ['DAY', 'SHIFT', 'NIGHT']),
        ('Shift-Based Job', ['DAY', 'NIGHT']),
        ('(e.g. 8 AM – 5 PM)', ['NIGHT']),
        ('Night Time Job', <String>[]),
      ]) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(selected.toList(), expected);
        expect(find.byIcon(Icons.check_box_rounded),
            findsNWidgets(expected.length));
        expect(find.byIcon(Icons.check_box_outline_blank_rounded),
            findsNWidgets(3 - expected.length));
        expect(find.text('Select at least one work schedule.'),
            expected.isEmpty ? findsOneWidget : findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('large text on small phones stacks the cards', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: MediaQuery(
      data: const MediaQueryData(textScaler: TextScaler.linear(2)),
      child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child:
              WorkScheduleChoices(selected: const {'NIGHT'}, onSelect: (_) {})),
    ))));
    expect(tester.getTopLeft(find.text('Day Time Job')).dy,
        lessThan(tester.getTopLeft(find.text('Shift-Based Job')).dy));
    expect(tester.takeException(), isNull);
  });

  for (final board in [false, true]) {
    testWidgets(
        board
            ? 'board edits an open employer schedule without closing it'
            : 'collecting request shows the selected schedule read-only',
        (tester) async {
      final dio = Dio();
      const jobPath = '/hiring/jobs/abc';
      final data = <String, dynamic>{
        'id': 'abc',
        'title': 'Painter',
        'jobType': 'Painter',
        'status': 'COLLECTING',
        'isActive': true,
        'allInvitationsSent': true,
        'deadlineAt': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 1))
            .toIso8601String(),
        if (board)
          'workSchedule': 'SHIFT'
        else
          'hiringTerms': {'workSchedule': 'SHIFT'},
      };
      final writes = <RequestOptions>[];
      var matches = 0;
      dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
        Object response = data;
        if (request.method == 'PATCH') {
          writes.add(request);
          response = {...data, ...request.data as Map};
        } else if (request.path == '/hiring/my-jobs') {
          response = [data];
        } else if (request.path == '$jobPath/matches') {
          matches++;
          response = [];
        }
        handler.resolve(
            Response(requestOptions: request, data: response, statusCode: 200));
      }));
      await tester.pumpWidget(ProviderScope(
          overrides: [
            matchingRepositoryProvider
                .overrideWithValue(MatchingRepository(dio)),
            hiringRepositoryProvider.overrideWithValue(HiringRepository(dio)),
            journeyTrackerProvider.overrideWithValue(RecordingJourneyTracker()),
          ],
          child: MaterialApp(
              home: board
                  ? const RecommendedCandidatesScreen()
                  : const HiringRequestDetailScreen(requestId: 'abc'))));
      await tester.pumpAndSettle();
      if (!board) {
        expect(find.text('Shift-Based Job'), findsOneWidget);
        expect(find.text('Edit work schedule'), findsNothing);
        expect(writes, isEmpty);
        return;
      }

      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Edit work schedule');
      expect(find.textContaining('The last invitation round has finished.'),
          findsNothing);
      await tap('Night Time Job');
      await tap('Cancel');
      expect(writes, isEmpty);
      await tap('Edit work schedule');
      expect(
          tester
              .widget<WorkScheduleChoices>(find.byType(WorkScheduleChoices))
              .selected,
          {'SHIFT'});
      await tap('Night Time Job');
      await tap('Save changes');
      expect(writes.single.path, '$jobPath/schedules');
      expect(writes.single.data, {
        'workSchedules': ['SHIFT', 'NIGHT']
      });
      expect(
          find.textContaining('Shift-Based Job, Night Time Job'), findsWidgets);
      expect(matches, 2);
      await tap('Edit work schedule');
      expect(
          tester
              .widget<WorkScheduleChoices>(find.byType(WorkScheduleChoices))
              .selected,
          {'SHIFT', 'NIGHT'});
      await tap('Cancel');
      expect(tester.takeException(), isNull);
    });
  }
}
