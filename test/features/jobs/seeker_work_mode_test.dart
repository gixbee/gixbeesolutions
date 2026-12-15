import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/hiring_location_pay.dart';
import 'package:gixbee/features/jobs/seeker_profile_wizard.dart';
import 'package:gixbee/repositories/matching_repository.dart';

class _WorkModeRepository extends MatchingRepository {
  _WorkModeRepository() : super(Dio());
  Map<String, dynamic>? saved;

  @override
  Future<Map<String, dynamic>> hiringCatalogue() async => {
        'languages': [
          {'id': 'en', 'label': 'English'}
        ],
        'qualifications': [
          {'id': 'graduate', 'label': 'Graduate'}
        ],
        'salaryPeriods': [
          {'code': 'MONTHLY', 'label': 'Monthly'}
        ],
      };

  @override
  Future<Map<String, dynamic>> jobMatchingDetails() async => {
        'ready': true,
        'languageIds': ['en'],
      };

  @override
  Future<Map<String, dynamic>> hiringPosition(String id) async =>
      {'id': id, 'label': 'Electrician'};

  @override
  Future<Map<String, dynamic>> updatePreference(
      String id, Map<String, dynamic> body) async {
    saved = body;
    return body;
  }
}

void main() {
  testWidgets('work mode cards adapt to large text without clipping',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var mode = 'ONSITE';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
          child: StatefulBuilder(
            builder: (context, update) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: HiringWorkModeCards(
                selected: mode,
                onSelect: (value) => update(() => mode = value),
              ),
            ),
          ),
        ),
      ),
    ));
    expect(tester.getTopLeft(find.text('Onsite')).dy,
        lessThan(tester.getTopLeft(find.text('Hybrid')).dy));
    for (final subtitle in [
      'Work at location',
      'Office + remote',
      'Work remotely'
    ]) {
      final paragraph =
          tester.renderObject<RenderParagraph>(find.text(subtitle));
      expect(paragraph.didExceedMaxLines, isFalse);
    }
    await tester.tap(find.text('Remote'));
    await tester.pumpAndSettle();
    expect(mode, 'REMOTE');
    expect(tester.takeException(), isNull);
  });

  testWidgets('seeker preferences restore and save work mode and schedule',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(440, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _WorkModeRepository();
    await tester.pumpWidget(ProviderScope(
      overrides: [matchingRepositoryProvider.overrideWithValue(repository)],
      child: const MaterialApp(
        home: SeekerProfileWizard(existing: {
          'id': 'profile-1',
          'employmentType': 'FULL_TIME',
          'sectorId': 'electrical',
          'positionId': 'electrician',
          'qualificationId': 'graduate',
          'expectedSalary': 25000,
          'locationId': 'place-1',
          'preferredLocation': 'Kochi, Kerala',
          'seekerDetails': {
            'workMode': 'HYBRID',
            'workSchedule': 'SHIFT',
            'qualificationMarksBps': 8000,
          },
        }),
      ),
    ));
    await tester.pumpAndSettle();
    for (var step = 0; step < 3; step++) {
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }

    final cards = find.byType(HiringWorkModeCards);
    expect(tester.widget<HiringWorkModeCards>(cards).selected, 'HYBRID');
    expect(tester.getTopLeft(find.text('Onsite')).dy,
        tester.getTopLeft(find.text('Hybrid')).dy);
    expect(tester.getTopLeft(find.text('Hybrid')).dy,
        tester.getTopLeft(find.text('Remote')).dy);
    await tester.ensureVisible(find.text('Remote'));
    await tester.tap(find.text('Remote'));
    await tester.pumpAndSettle();
    expect(tester.widget<HiringWorkModeCards>(cards).selected, 'REMOTE');

    final schedule = find.widgetWithText(ChoiceChip, 'Shift-Based Job');
    await tester.ensureVisible(schedule);
    expect(tester.widget<ChoiceChip>(schedule).selected, isTrue);
    expect(find.text('Day-Time Job'), findsOneWidget);
    expect(find.text('Any schedule'), findsOneWidget);
    await tester.ensureVisible(find.text('Night-Time Job'));
    await tester.tap(find.text('Night-Time Job'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Work mode: Remote'), findsOneWidget);
    expect(find.text('Work schedule: Night-Time Job'), findsOneWidget);
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();
    expect(repository.saved?['seekerDetails']['workMode'], 'REMOTE');
    expect(repository.saved?['seekerDetails']['workSchedule'], 'NIGHT');
  });
}
