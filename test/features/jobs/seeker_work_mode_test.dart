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
        'employmentTypes': [
          {'code': 'FT', 'label': 'Full time'}
        ],
        'sectors': [
          {'id': 'electrical', 'label': 'Electrical'}
        ],
        'languages': [
          {'id': 'en', 'label': 'English'}
        ],
        'qualifications': [
          {'id': 'below-class-10', 'label': 'Below Class 10'},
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
  Future<List<Map<String, dynamic>>> searchHiringPositions({
    String query = '',
    String? sectorId,
    int limit = 30,
    int offset = 0,
  }) async =>
      [await hiringPosition('electrician')];

  @override
  Future<Map<String, dynamic>> hiringPosition(String id) async =>
      {'id': id, 'label': 'Electrician'};

  @override
  Future<Map<String, dynamic>> createPreference(
      Map<String, dynamic> body) async {
    saved = body;
    return body;
  }

  @override
  Future<Map<String, dynamic>> updatePreference(
      String id, Map<String, dynamic> body) async {
    saved = body;
    return body;
  }
}

Future<_WorkModeRepository> _openSchedule(
  WidgetTester tester, {
  bool editing = false,
  String? schedule,
}) async {
  await tester.binding.setSurfaceSize(const Size(440, 1100));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final repository = _WorkModeRepository();
  final profile = <String, dynamic>{
    'id': 'profile-1',
    'matchingPaused': true,
    'employmentType': 'FT',
    'sectorId': 'electrical',
    'positionId': 'electrician',
    'qualificationId': 'graduate',
    'expectedSalary': 25000,
    'locationId': 'place-1',
    'preferredLocation': 'Kochi, Kerala',
    'seekerDetails': {
      'workMode': 'HYBRID',
      'workSchedule': schedule,
      'qualificationMarksBps': 8000,
    },
  };
  await tester.pumpWidget(ProviderScope(
    overrides: [matchingRepositoryProvider.overrideWithValue(repository)],
    child: MaterialApp(
      home: SeekerProfileWizard(existing: editing ? profile : null),
    ),
  ));
  await tester.pumpAndSettle();

  Future<void> tap(String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  if (!editing) {
    await tap('Full time');
    await tap('Electrical');
  }
  await tap('Continue');
  if (!editing) await tap('Electrician');
  await tap('Continue');
  if (!editing) {
    await tap('Select qualification');
    await tap('Below Class 10');
  }
  await tap('Continue');
  return repository;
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

  testWidgets(
      'new profiles show the three hiring choices and save Day by default',
      (tester) async {
    final repository = await _openSchedule(tester);
    expect(find.widgetWithText(HiringFieldCaption, 'Work schedule'),
        findsOneWidget);
    final chips = find.descendant(
      of: find.byType(WorkScheduleChoices),
      matching: find.byType(ChoiceChip),
    );
    final choices = tester.widgetList<ChoiceChip>(chips);
    expect(choices.map((chip) => (chip.label as Text).data),
        ['Day-Time Job', 'Shift-Based Job', 'Night-Time Job']);
    expect(choices.map((chip) => chip.selected), [true, false, false]);
    expect(find.text('Any schedule'), findsNothing);
    expect(tester.getTopLeft(chips.first).dy,
        tester.getBottomLeft(find.text('Work schedule')).dy + 6);

    await tester.tap(find.text('Remote'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '25000');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Work schedule: Day-Time Job'), findsOneWidget);
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();
    expect(repository.saved?['seekerDetails']['workSchedule'], 'DAY');
  });

  testWidgets('narrow screens restore Night and allow a single selection',
      (tester) async {
    await _openSchedule(tester, editing: true, schedule: 'NIGHT');
    await tester.binding.setSurfaceSize(const Size(320, 760));
    await tester.pumpAndSettle();
    final night = find.widgetWithText(ChoiceChip, 'Night-Time Job');
    await tester.scrollUntilVisible(night, 240,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(night).selected, isTrue);
    for (final label in workScheduleLabels.values) {
      final rect = tester.getRect(find.widgetWithText(ChoiceChip, label));
      expect(rect.left, greaterThanOrEqualTo(20));
      expect(rect.right, lessThanOrEqualTo(300));
    }
    final day = find.widgetWithText(ChoiceChip, 'Day-Time Job');
    await tester.ensureVisible(day);
    await tester.tap(day);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(night).selected, isFalse);
    expect(tester.widget<ChoiceChip>(day).selected, isTrue);
    await tester.tap(day);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(day).selected, isTrue);
  });

  testWidgets(
      'editing an unrestricted profile keeps its matches until a choice is made',
      (tester) async {
    final repository = await _openSchedule(tester, editing: true);
    expect(find.text('Any schedule'), findsNothing);
    expect(
        tester
            .widget<WorkScheduleChoices>(find.byType(WorkScheduleChoices))
            .selected,
        isEmpty);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Work schedule: Any schedule'), findsOneWidget);
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();
    expect(repository.saved!['seekerDetails']['workSchedule'], isNull);
  });

  testWidgets('seeker preferences restore and save work mode and schedule',
      (tester) async {
    final repository =
        await _openSchedule(tester, editing: true, schedule: 'SHIFT');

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
    expect(find.text('Any schedule'), findsNothing);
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
    // The availability switch owns this field. Editing a schedule must not
    // overwrite an availability change made while editing.
    expect(repository.saved, isNot(contains('matchingPaused')));
  });
}
