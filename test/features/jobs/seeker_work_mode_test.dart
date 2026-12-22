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
  bool applicable = true;
  bool locationSearchOffline = false;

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
      {'id': id, 'label': 'Electrician', 'isWorkModeApplicable': applicable};

  @override
  Future<List<Map<String, dynamic>>> searchHiringLocations(
    String query, {
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    if (locationSearchOffline) {
      throw DioException(
        requestOptions: RequestOptions(path: '/hiring/locations/search'),
        type: DioExceptionType.connectionError,
      );
    }
    return [
      if (query == 'thiru')
        {'id': 'place-2', 'name': 'Thiruvalla', 'stateName': 'Kerala'}
      else
        {'id': 'place-1', 'name': 'Kochi', 'stateName': 'Kerala'},
    ];
  }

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
  bool applicable = true,
  String? schedule,
  Map<String, dynamic>? saved,
}) async {
  await tester.binding.setSurfaceSize(const Size(440, 1100));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final repository = _WorkModeRepository()..applicable = applicable;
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
    ...?saved,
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

Set<String> _selected(WidgetTester tester) => tester
    .widget<WorkScheduleChoices>(find.byType(WorkScheduleChoices))
    .selected;

void main() {
  test('saved arrays supersede legacy fields and follow display order', () {
    final details = {
      'workMode': 'ONSITE',
      'workModes': ['REMOTE', 'HYBRID', 'REMOTE', 'UNKNOWN'],
      'workSchedule': 'DAY',
      'workSchedules': [],
    };
    expect(
        candidateWorkModes({'seekerDetails': details, 'workMode': 'ONSITE'})
            .toList(),
        ['HYBRID', 'REMOTE']);
    expect(profileChoices(details, 'workSchedule', workScheduleLabels.keys),
        isEmpty);
  });

  test('legacy preferences and mixed workplace requirements are respected', () {
    expect(candidateWorkModes({'workMode': 'hybrid'}), {'HYBRID'});
    expect(
        candidateWorkModes({
          'seekerDetails': {'workMode': 'REMOTE'}
        }),
        {'REMOTE'});
    expect(
        candidateWorkModes({
          'seekerDetails': {'workModes': []},
          'workMode': 'ONSITE'
        }),
        isEmpty);
    expect(candidateWorkModes({'preferredWorkMode': 'REMOTE'}), isEmpty);
    final account = <String, dynamic>{
      'preferredRoles': ['Painter'],
      'employmentTypes': ['FULL_TIME'],
      'preferredWorkMode': 'REMOTE',
      'workModes': ['REMOTE', 'HYBRID'],
    };
    expect(jobProfileNeedsWizard(account), isTrue);
    account['workModes'] = ['REMOTE'];
    expect(jobProfileNeedsWizard(account), isFalse);
    account['isWorkModeApplicable'] = false;
    expect(candidateWorkModes(account), isEmpty);
    expect(jobProfileNeedsWizard(account), isTrue);
  });

  testWidgets('work preferences adapt to large text without clipping',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var modes = {'ONSITE'};
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
          child: StatefulBuilder(
            builder: (context, update) => SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: HiringWorkModeCards.multiple(
                selected: modes,
                onSelect: (value) =>
                    update(() => modes = toggleWorkMode(modes, value)),
              ),
            ),
          ),
        ),
      ),
    ));
    expect(tester.getTopLeft(find.text('Onsite')).dy,
        lessThan(tester.getTopLeft(find.text('Hybrid')).dy));
    for (final subtitle in [
      'Willing to work at the employer’s location.',
      'Willing to work at the office and remotely.',
      'Willing to work remotely.'
    ]) {
      final paragraph =
          tester.renderObject<RenderParagraph>(find.text(subtitle));
      expect(paragraph.didExceedMaxLines, isFalse);
    }
    await tester.ensureVisible(find.text('Remote'));
    await tester.tap(find.text('Remote'));
    await tester.pumpAndSettle();
    expect(modes, {'ONSITE', 'REMOTE'});
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'all seven selections work in the profile form and clearing all prevents saving',
      (tester) async {
    final repo = await _openSchedule(tester, editing: true, saved: {
      'seekerDetails': {'qualificationMarksBps': 8000},
    });
    final cards = find.byType(HiringWorkModeCards);
    expect(tester.widget<HiringWorkModeCards>(cards).selected, isEmpty);
    expect(find.text('Work Preferences'), findsOneWidget);
    expect(find.text('Select all work arrangements you are willing to accept.'),
        findsOneWidget);
    expect(find.text('Work mode'), findsNothing);
    for (final (label, expected) in [
      ('Onsite', ['ONSITE']),
      ('Hybrid', ['ONSITE', 'HYBRID']),
      ('Onsite', ['HYBRID']),
      ('Willing to work remotely.', ['HYBRID', 'REMOTE']),
      ('Onsite', ['ONSITE', 'HYBRID', 'REMOTE']),
      ('Hybrid', ['ONSITE', 'REMOTE']),
      ('Onsite', ['REMOTE']),
      ('Remote', <String>[]),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.widget<HiringWorkModeCards>(cards).selected.toList(),
          expected);
      expect(find.descendant(of: cards, matching: find.byIcon(Icons.check)),
          findsNWidgets(expected.length));
      expect(
          find.descendant(
              of: cards,
              matching: find.byIcon(Icons.check_box_outline_blank_rounded)),
          findsNWidgets(3 - expected.length));
    }
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Select at least one work preference.'), findsWidgets);
    expect(cards, findsOneWidget);
    expect(repo.saved, isNull);
  });

  testWidgets(
      'new profiles show the three hiring choices and save Day by default',
      (tester) async {
    final repository = await _openSchedule(tester);
    expect(find.text('Work Schedule'), findsOneWidget);
    expect(find.text('Select one or more shifts you are willing to work.'),
        findsOneWidget);
    for (final label in workScheduleLabels.values) {
      expect(find.text(label), findsOneWidget);
    }
    expect(_selected(tester), {'DAY'});

    await tester.tap(find.text('Remote'));
    await tester.pumpAndSettle();
    expect(find.text('Preferred work locations (0/5)'), findsOneWidget);
    await tester.tap(find.text('Onsite'));
    await tester.pumpAndSettle();
    expect(find.text('Preferred work locations (0/5)'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '25000');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Work schedule: Day Time Job'), findsOneWidget);
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();
    expect(repository.saved?['seekerDetails']['workSchedule'], 'DAY');
    expect(repository.saved?['seekerDetails']['workSchedules'], ['DAY']);
    expect(repository.saved?['seekerDetails']['workModes'], ['REMOTE']);
    expect(repository.saved?['seekerDetails']['workMode'], 'REMOTE');
  });

  testWidgets(
      'create a profile with all arrangements and reopen with the same workplace',
      (tester) async {
    final repository = await _openSchedule(tester);
    Future<void> tap(String text) async {
      final target = find.text(text);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap('Remote');
    await tap('Hybrid');
    await tester.enterText(find.byType(TextField).first, 'Koc');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await tap('Kochi');
    await tester.enterText(
        find.widgetWithText(TextField, 'Expected pay (₹)'), '25000');
    await tap('Continue');
    expect(find.text('Onsite, Hybrid, Remote'), findsOneWidget);
    await tap('Save profile');
    final saved = repository.saved!;
    expect(saved['seekerDetails']['workModes'], ['ONSITE', 'HYBRID', 'REMOTE']);
    expect(saved['seekerDetails']['workMode'], 'ONSITE');
    expect(saved['locationId'], 'place-1');
    await tester.pumpWidget(const SizedBox.shrink());
    await _openSchedule(tester, editing: true, saved: saved);
    expect(
        tester
            .widget<HiringWorkModeCards>(find.byType(HiringWorkModeCards))
            .selected,
        {'ONSITE', 'HYBRID', 'REMOTE'});
    expect(find.text('1. Kochi, Kerala'), findsOneWidget);
  });

  testWidgets('retry keeps preferred locations in order through create and edit',
      (tester) async {
    final repo = await _openSchedule(tester);
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> search(String query) async {
      await tester.enterText(find.byType(TextField).first, query);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    }

    await search('Koc');
    await tap('Kochi');
    repo.locationSearchOffline = true;
    await search('thiru');
    expect(find.text('1. Kochi, Kerala'), findsOneWidget);
    expect(find.text('thiru'), findsOneWidget);
    expect(find.text('No locations match'), findsNothing);
    repo.locationSearchOffline = false;
    await tap('Retry');
    expect(find.text('Retry'), findsNothing);
    await tap('Thiruvalla');
    await tester.enterText(
        find.widgetWithText(TextField, 'Expected pay (₹)'), '25000');
    await tap('Continue');
    await tap('Save profile');
    const locations = [
      {'id': 'place-1', 'label': 'Kochi, Kerala'},
      {'id': 'place-2', 'label': 'Thiruvalla, Kerala'},
    ];
    final saved = repo.saved!;
    expect(saved['locationId'], 'place-1');
    expect(saved['seekerDetails']['locations'], locations);

    await tester.pumpWidget(const SizedBox.shrink());
    final edit = await _openSchedule(tester, editing: true, saved: saved);
    expect(find.text('1. Kochi, Kerala'), findsOneWidget);
    expect(find.text('2. Thiruvalla, Kerala'), findsOneWidget);
    await tap('Continue');
    await tap('Save profile');
    expect(edit.saved!['locationId'], 'place-1');
    expect(edit.saved!['seekerDetails']['locations'], locations);
  });

  testWidgets('a location-based position saves and reopens without work modes',
      (tester) async {
    final repo = await _openSchedule(tester, applicable: false);
    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    expect(find.byType(HiringWorkModeCards), findsNothing);
    expect(find.text('Work Preferences'), findsNothing);
    expect(find.text('Preferred work locations (0/5)'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Koc');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await tap('Kochi');
    await tester.enterText(
        find.widgetWithText(TextField, 'Expected pay (₹)'), '25000');
    await tap('Continue');
    expect(find.text('Work Preferences'), findsNothing);
    await tap('Save profile');
    final profile = repo.saved!;
    expect(profile['locationId'], 'place-1');
    expect(profile['seekerDetails'], isNot(contains('workModes')));
    expect(profile['seekerDetails'], isNot(contains('workMode')));
    await tester.pumpWidget(const SizedBox.shrink());
    final edit = await _openSchedule(tester,
        editing: true, applicable: false, saved: profile);
    expect(find.byType(HiringWorkModeCards), findsNothing);
    expect(find.text('1. Kochi, Kerala'), findsOneWidget);
    await tap('Continue');
    await tap('Save profile');
    expect(edit.saved!['seekerDetails']['workSchedules'], ['DAY']);
    expect(edit.saved!['seekerDetails'], isNot(contains('workModes')));
  });

  testWidgets('mixed remote and onsite modes still require a work location',
      (tester) async {
    await _openSchedule(tester);
    await tester.tap(find.text('Remote'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
        find.text('Add at least one preferred work location.'), findsOneWidget);
  });

  testWidgets('narrow screens restore Night and toggle Day independently',
      (tester) async {
    await _openSchedule(tester, editing: true, schedule: 'NIGHT');
    await tester.binding.setSurfaceSize(const Size(320, 760));
    await tester.pumpAndSettle();
    final night = find.text('Night Time Job');
    await tester.scrollUntilVisible(night, 240,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(_selected(tester).contains('NIGHT'), isTrue);
    for (final label in workScheduleLabels.values) {
      final rect = tester.getRect(find.text(label));
      expect(rect.left, greaterThanOrEqualTo(20));
      expect(rect.right, lessThanOrEqualTo(300));
    }
    final day = find.text('Day Time Job');
    await Scrollable.ensureVisible(tester.element(day), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(day);
    await tester.pumpAndSettle();
    expect(_selected(tester).contains('NIGHT'), isTrue);
    expect(_selected(tester).contains('DAY'), isTrue);
    await tester.tap(day);
    await tester.pumpAndSettle();
    expect(_selected(tester).contains('DAY'), isFalse);
    expect(_selected(tester).contains('NIGHT'), isTrue);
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
        {'DAY', 'SHIFT', 'NIGHT'});
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Work schedule: Day Time Job, Shift-Based Job, Night Time Job'),
        findsOneWidget);
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();
    expect(repository.saved!['seekerDetails']['workSchedule'], 'DAY');
    expect(repository.saved!['seekerDetails']['workSchedules'],
        ['DAY', 'SHIFT', 'NIGHT']);
  });

  testWidgets('clearing every shift prevents saving an unrestricted new choice',
      (tester) async {
    final repository =
        await _openSchedule(tester, editing: true, schedule: 'SHIFT');
    await tester.ensureVisible(find.text('Shift-Based Job'));
    await tester.tap(find.text('Shift-Based Job'));
    await tester.pumpAndSettle();
    expect(find.text('Select at least one work schedule.'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(WorkScheduleChoices), findsOneWidget);
    expect(repository.saved, isNull);
  });

  testWidgets('legacy choices survive adding, saving and reopening selections',
      (tester) async {
    final repository =
        await _openSchedule(tester, editing: true, schedule: 'SHIFT');

    final cards = find.byType(HiringWorkModeCards);
    expect(tester.widget<HiringWorkModeCards>(cards).selected, {'HYBRID'});
    expect(tester.getTopLeft(find.text('Onsite')).dy,
        tester.getTopLeft(find.text('Hybrid')).dy);
    expect(tester.getTopLeft(find.text('Hybrid')).dy,
        tester.getTopLeft(find.text('Remote')).dy);
    await tester.ensureVisible(find.text('Remote'));
    await tester.tap(find.text('Remote'));
    await tester.pumpAndSettle();
    expect(tester.widget<HiringWorkModeCards>(cards).selected,
        {'HYBRID', 'REMOTE'});

    final schedule = find.text('Shift-Based Job');
    await tester.ensureVisible(schedule);
    expect(_selected(tester).contains('SHIFT'), isTrue);
    expect(find.text('Day Time Job'), findsOneWidget);
    expect(find.text('Any schedule'), findsNothing);
    await tester.ensureVisible(find.text('Night Time Job'));
    await tester.tap(find.text('Night Time Job'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Work Preferences'), findsOneWidget);
    expect(find.text('Hybrid, Remote'), findsOneWidget);
    expect(find.text('Work schedule: Shift-Based Job, Night Time Job'),
        findsOneWidget);
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();
    final saved = repository.saved!;
    expect(saved['locationId'], 'place-1');
    expect(saved['seekerDetails']['workMode'], 'HYBRID');
    expect(saved['seekerDetails']['workModes'], ['HYBRID', 'REMOTE']);
    expect(saved['seekerDetails']['workSchedule'], 'SHIFT');
    expect(saved['seekerDetails']['workSchedules'], ['SHIFT', 'NIGHT']);
    // The availability switch owns this field. Editing a schedule must not
    // overwrite an availability change made while editing.
    expect(repository.saved, isNot(contains('matchingPaused')));

    await tester.pumpWidget(const SizedBox.shrink());
    final edited = await _openSchedule(tester, editing: true, saved: saved);
    expect(tester.widget<HiringWorkModeCards>(cards).selected,
        {'HYBRID', 'REMOTE'});
    expect(_selected(tester).contains('SHIFT'), isTrue);
    expect(_selected(tester), {'SHIFT', 'NIGHT'});
    await tester.tap(find.text('Hybrid'));
    await tester.pumpAndSettle();
    await tester.tap(schedule);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Work Preferences'), findsOneWidget);
    expect(find.text('Remote'), findsOneWidget);
    expect(find.text('Work schedule: Night Time Job'), findsOneWidget);
    await tester.tap(find.text('Save profile'));
    await tester.pumpAndSettle();
    expect(edited.saved!['seekerDetails']['workModes'], ['REMOTE']);
    expect(edited.saved!['seekerDetails']['workSchedules'], ['NIGHT']);
    expect(edited.saved!['seekerDetails']['locations'], isEmpty);
    expect(edited.saved!['locationId'], isNull);
  });
}
