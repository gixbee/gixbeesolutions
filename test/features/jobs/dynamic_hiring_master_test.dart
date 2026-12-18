import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/hire_employee_screen.dart';
import 'package:gixbee/features/jobs/hiring_catalog.dart';
import 'package:gixbee/features/jobs/seeker_profile_wizard.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/services/app_data_cache.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/shared/models/job_post.dart';

import '../../recording_journey_tracker.dart';

class _Catalogue extends MatchingRepository {
  _Catalogue()
      : super(Dio()
          ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
            expect(options.path, '/hiring/match/estimate');
            handler.resolve(
                Response(requestOptions: options, data: {'estimated': 4}));
          })));

  int version = 1;
  int reads = 0;
  bool moved = false;
  bool failSave = false;
  String? typeLabel;
  String? requestedSector;
  Map<String, dynamic>? saved;

  @override
  Future<Map<String, dynamic>> hiringCreditBalance() async =>
      {'availableHiringCoins': 100};

  @override
  Future<Map<String, dynamic>> pricing() async => {
        'candidatePackages': [
          {'candidates': 5, 'fee': 100}
        ],
      };

  @override
  Future<Map<String, dynamic>> createRequest(Map<String, dynamic> body) async =>
      {
        'request': {'id': 'request-1'}
      };

  @override
  Future<Map<String, int>> fetchCacheVersions() async =>
      {'hiring_master': version};

  @override
  Future<Map<String, dynamic>> hiringCatalogue() async {
    reads++;
    return {
      'cacheVersion': version,
      'employmentTypes': [
        {'code': 'FT', 'label': 'Full time'}
      ],
      'sectors': [
        {
          'id': 's-47',
          'label': version == 1 ? 'Ocean services' : 'Marine services'
        },
        {'id': 's-48', 'label': 'Retired sector', 'isActive': false},
      ],
      'languages': [
        {'id': 'en', 'label': 'English'}
      ],
      'qualifications': [
        {'id': 'below-class-10', 'label': 'Below Class 10'},
        {'id': 'graduate', 'label': 'Graduate'},
      ],
      'salaryPeriods': [
        {'code': 'MONTHLY', 'label': 'Monthly'}
      ],
    };
  }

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
  }) async {
    requestedSector = sectorId;
    return [
      if (!moved) {'id': 'p-19', 'label': 'Dive planner'}
    ];
  }

  @override
  Future<Map<String, dynamic>> hiringPosition(String id) async => {
        'id': id,
        'label': 'Dive planner',
        'sectors': [
          {'id': moved ? 's-99' : 's-47'}
        ],
        if (typeLabel != null) ...{
          'typeLabel': typeLabel,
          'specializations': [
            {'id': 'sp-1', 'label': 'Offshore'},
            {'id': 'sp-2', 'label': 'Inshore'},
          ],
        },
        'skills': [
          {'id': 'k-79', 'label': 'Tide charts', 'tier': 'more'},
          {'id': 'k-81', 'label': 'Retired skill', 'isActive': false},
          if (version > 1)
            {'id': 'k-95', 'label': 'Reef survey', 'tier': 'more'},
        ],
      };

  @override
  Future<Map<String, dynamic>> createPreference(
      Map<String, dynamic> body) async {
    if (failSave) throw StateError('Failed to save');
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

const _profile = {
  'id': 'profile-1',
  'sectorId': 's-47',
  'positionId': 'p-19',
  'employmentType': 'FT',
  'qualificationId': 'below-class-10',
  'expectedSalary': 25000,
  'seekerDetails': {'workMode': 'REMOTE'},
  'skills': ['Retired skill'],
  'skillIds': ['k-81'],
};

Future<RecordingJourneyTracker> _open(
    WidgetTester tester, _Catalogue repo, Widget page) async {
  await tester.binding.setSurfaceSize(const Size(440, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final log = RecordingJourneyTracker();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      journeyTrackerProvider.overrideWithValue(log),
      matchingRepositoryProvider.overrideWithValue(repo),
      hiringCatalogProvider.overrideWith((_) async => HiringCatalog.fallback),
    ],
    child: MaterialApp(home: page),
  ));
  await tester.pumpAndSettle();
  return log;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final item = find.text(text).last;
  await tester.ensureVisible(item);
  await tester.tap(item);
  await tester.pumpAndSettle();
}

Future<void> _resume(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
}

void main() {
  setUp(AppDataCache.instance.clearAll);
  tearDown(AppDataCache.instance.clearAll);

  testWidgets('profile creation records views, form progress and save retry',
      (tester) async {
    final repo = _Catalogue()..failSave = true;
    final log = await _open(tester, repo, const SeekerProfileWizard());
    await _tap(tester, 'Full time');
    await _tap(tester, 'Ocean services');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Dive planner');
    await _tap(tester, 'Continue');
    expect(log.calls.last.event, 'qualification_viewed');
    await _tap(tester, 'Select qualification');
    await _tap(tester, 'Below Class 10');
    expect(log.calls.last.event, 'qualification_entered');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Remote');
    await tester.enterText(find.byType(TextField).first, '30250');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Save profile');
    expect(log.calls.last.failed, isTrue);
    expect(repo.saved, isNull);
    repo.failSave = false;
    // Let the error snackbar clear the bottom action before retrying.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await _tap(tester, 'Save profile');
    expect(log.calls.every((e) => e.module == 'find_job'), isTrue);
    expect(log.calls.map((e) => e.event), [
      'sector_viewed',
      'job_type_selected',
      'sector_selected',
      'position_viewed',
      'position_selected',
      'qualification_viewed',
      'qualification_entered',
      'location_viewed',
      'location_selected',
      'review_viewed',
      'save_clicked',
      'profile_failed',
      'save_clicked',
      'profile_saved',
    ]);
    expect(log.calls.last.failed, isFalse);
    expect(log.calls.map((e) => e.selection).whereType<String>(),
        ['FT', 's-47', 'p-19']);
  });

  testWidgets('qualifications show the selected position and rename Type',
      (tester) async {
    final repo = _Catalogue()..typeLabel = 'Type';
    await _open(tester, repo, const SeekerProfileWizard());
    await _tap(tester, 'Full time');
    await _tap(tester, 'Ocean services');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Dive planner');
    await _tap(tester, 'Continue');

    expect(tester.getBottomLeft(find.text('Dive planner')).dy,
        lessThan(tester.getTopLeft(find.text('3/5 · Your qualifications')).dy));
    expect(find.text('Type'), findsNothing);
    expect(find.text('Specialization'), findsOneWidget);
    expect(find.text('Inshore'), findsOneWidget);
    await _tap(tester, 'Offshore');
    expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Offshore'))
            .selected,
        isTrue);
  });

  testWidgets('hiring estimates never count as completed candidate searches',
      (tester) async {
    final log = await _open(tester, _Catalogue(), const HireEmployeeScreen());
    await _tap(tester, 'Full time');
    await _tap(tester, 'Ocean services');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Dive planner');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Select a qualification');
    await _tap(tester, 'Graduate');
    await tester.enterText(find.byType(TextField).first, '65');
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue');
    await _tap(tester, 'Remote');
    await tester.enterText(find.byType(TextField).first, '38765');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(log.calls.last.event, 'salary_entered');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Choose package');
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await _tap(tester, 'Start matching (use coins)');
    expect(log.calls.map((e) => e.event), [
      'entered',
      'section_viewed',
      'section_selected',
      'position_viewed',
      'position_selected',
      'qualification_viewed',
      'qualification_started',
      'qualification_submitted',
      'salary_location_viewed',
      'location_entered',
      'salary_entered',
      'request_submitted',
      'search_started',
    ]);
    expect(log.calls.map((e) => e.selection).whereType<String>(),
        ['s-47', 'p-19', 'request-1', 'request-1']);
  });

  testWidgets('editing keeps the saved specialization and custom field label',
      (tester) async {
    final repo = _Catalogue()..typeLabel = 'Diving area';
    await _open(
        tester,
        repo,
        SeekerProfileWizard(existing: {
          ..._profile,
          'jobType': 'Previous position name',
          'skills': ['Tide charts'],
          'skillIds': ['k-79'],
          'specializationIds': ['sp-2'],
        }));
    await _tap(tester, 'Continue');
    await _tap(tester, 'Continue');
    expect(find.text('Dive planner'), findsOneWidget);
    expect(find.text('Previous position name'), findsNothing);
    expect(find.text('Diving area'), findsOneWidget);
    expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Inshore'))
            .selected,
        isTrue);
    await _tap(tester, 'Continue');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Save profile');
    expect(repo.saved?['specializationIds'], ['sp-2']);
  });

  testWidgets(
      'Find a Job removes inactive skill IDs and saves the current mapping',
      (tester) async {
    final repo = _Catalogue();
    final log = await _open(
        tester, repo, const SeekerProfileWizard(existing: _profile));
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Retired sector'), findsNothing);
    await _tap(tester, 'Continue');
    expect(repo.requestedSector, 's-47');
    await _tap(tester, 'Continue');
    expect(find.text('Dive planner'), findsOneWidget);
    expect(find.text('Specialization'), findsNothing);
    expect(find.text('Specializations'), findsNothing);
    expect(find.text('Retired skill'), findsNothing);
    await _tap(tester, 'Tide charts');
    repo.version++;
    await _resume(tester);
    expect(find.text('Reef survey'), findsOneWidget);
    await _tap(tester, 'Continue');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Save profile');
    expect(repo.saved?['sectorId'], 's-47');
    expect(repo.saved?['positionId'], 'p-19');
    expect(repo.saved?['skillIds'], ['k-79']);
    expect(repo.saved?['skills'], ['Tide charts']);
    expect(log.calls, isEmpty, reason: 'Editing is not a new profile');
  });

  testWidgets(
      'Hiring rechecks versions and shows skills even when all are additional',
      (tester) async {
    final repo = _Catalogue();
    final log = await _open(tester, repo, const HireEmployeeScreen());
    expect(find.text('Ocean services'), findsOneWidget);
    await _resume(tester);
    expect(repo.reads, 1);
    repo.version++;
    await _resume(tester);
    await _tap(tester, 'Full time');
    await _tap(tester, 'Marine services');
    await _tap(tester, 'Continue');
    expect(repo.requestedSector, 's-47');
    await _tap(tester, 'Dive planner');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Add skills');
    expect(find.text('Retired skill'), findsNothing);
    await _tap(tester, 'Reef survey');
    await _tap(tester, 'OK (1 selected)');
    expect(log.calls.every((e) => e.module == 'hire_service'), isTrue);
    expect(log.calls.map((e) => e.event), [
      'entered',
      'section_viewed',
      'section_selected',
      'position_viewed',
      'position_selected',
      'qualification_viewed',
      'qualification_started',
    ]);
    expect(log.calls.map((e) => e.selection).whereType<String>(),
        ['s-47', 'p-19']);
    expect(find.widgetWithText(InputChip, 'Reef survey'), findsOneWidget);
    repo.moved = true;
    repo.version++;
    await _resume(tester);
    expect(find.text('Choose a position'), findsOneWidget);
    expect(find.text('Dive planner'), findsNothing);
    expect(find.text('Reef survey'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  test('job post round-trips catalogue IDs independently of names', () {
    final post = JobPost.fromJson({
      'sectorId': 's-47',
      'positionId': 'p-19',
      'skillIds': ['k-79'],
      'requiredSkills': ['Tide charts'],
    }).toJson();
    expect(post['sectorId'], 's-47');
    expect(post['positionId'], 'p-19');
    expect(post['skillIds'], ['k-79']);
    expect(post['requiredSkills'], ['Tide charts']);
  });
}
