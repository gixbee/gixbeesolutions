import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/hire_employee_screen.dart';
import 'package:gixbee/features/business/hiring_location_pay.dart';
import 'package:gixbee/features/jobs/course_status_field.dart';
import 'package:gixbee/features/jobs/driving_preferences.dart';
import 'package:gixbee/features/jobs/hiring_catalog.dart';
import 'package:gixbee/features/jobs/hiring_master_picker.dart';
import 'package:gixbee/features/jobs/seeker_profile_wizard.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/services/app_data_cache.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/shared/models/job_post.dart';
import 'package:gixbee/shared/widgets/gx_button.dart';
import 'package:intl/intl.dart';

import '../../recording_journey_tracker.dart';

class _Catalogue extends MatchingRepository {
  _Catalogue({
    void Function(Map<String, dynamic>)? onEstimate,
    InterceptorSendCallback? respond,
  }) : super(Dio()
          ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
            expectSync(options.path, '/hiring/match/estimate');
            onEstimate?.call(options.queryParameters);
            if (respond != null) return respond(options, handler);
            handler.resolve(
                Response(requestOptions: options, data: {'estimated': 4}));
          })));

  int version = 1;
  int reads = 0;
  bool moved = false;
  bool failSave = false;
  bool drivingEnabled = false;
  bool applicable = true;
  String positionLabel = 'Dive planner';
  String? typeLabel;
  List<String> typeChoices = const ['Offshore', 'Inshore'];
  String? requestedSector;
  Map<String, dynamic>? saved;
  Map<int, int> packageFees = {5: 100};

  @override
  Future<Map<String, dynamic>> hiringCreditBalance() async =>
      {'availableHiringCoins': 100};

  @override
  Future<Map<String, dynamic>> pricing() async => {
        'candidatePackages': [
          for (final entry in packageFees.entries)
            {'candidates': entry.key, 'fee': entry.value},
        ],
      };

  @override
  Future<Map<String, dynamic>> createRequest(Map<String, dynamic> body) async {
    saved = body;
    return {
      'request': {'id': 'request-1'}
    };
  }

  @override
  Future<Map<String, int>> fetchCacheVersions() async =>
      {'hiring_master': version};

  @override
  Future<Map<String, dynamic>> hiringCatalogue() async {
    reads++;
    return {
      'cacheVersion': version,
      'employmentTypes': [
        {'code': 'FT', 'label': 'Full time'},
        {'code': 'INTERN', 'label': 'Internship'},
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
        {'id': 'iti-diploma', 'label': 'ITI / Diploma'},
        {'id': 'graduate', 'label': 'Graduate'},
        {'id': 'postgraduate', 'label': 'Postgraduate'},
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
      if (!moved) {'id': 'p-19', 'label': positionLabel},
      if (drivingEnabled) {'id': 'p-20', 'label': 'Driver'},
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> searchHiringLocations(String query,
          {int offset = 0, CancelToken? cancelToken}) async =>
      [
        {'id': 'place-1', 'name': 'Kochi', 'stateName': 'Kerala'},
      ];

  @override
  Future<Map<String, dynamic>> hiringPosition(String id) async => {
        'id': id,
        'label': id == 'p-20' ? 'Driver' : positionLabel,
        'drivingPreferencesEnabled': id == 'p-19' && drivingEnabled,
        'isWorkModeApplicable': id != 'p-19' || applicable,
        'sectors': [
          {'id': moved ? 's-99' : 's-47'}
        ],
        if (typeLabel != null) ...{
          'typeLabel': typeLabel,
          'fieldPattern': 'typeChips',
          'specializations': [
            for (final (index, label) in typeChoices.indexed)
              {'id': 'sp-${index + 1}', 'label': label},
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

Future<void> _selectGraduate(WidgetTester tester) async {
  final field = find.widgetWithText(
      DropdownButtonFormField<String>, 'Select a qualification');
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await _tap(tester, 'Graduate');
}

Future<void> _flushEstimate(WidgetTester tester) async {
  // Advance the debounce and Dio interceptors while the spinner is running.
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
}

class _PaymentCatalogue extends _Catalogue {
  @override
  Future<Map<String, dynamic>> hiringCreditBalance() async =>
      {'availableHiringCoins': 0};

  @override
  Future<Map<String, dynamic>> createRequest(Map<String, dynamic> body) async =>
      {'needsPayment': true, 'fee': 100, 'creditApplied': 0, 'amountDue': 100};
}

class _Estimate {
  _Estimate(this.options, this.handler);

  final RequestOptions options;
  final RequestInterceptorHandler handler;
  Map<String, dynamic> get query => options.queryParameters;

  void reply(Map<String, dynamic> data) =>
      handler.resolve(Response(requestOptions: options, data: data));

  void fail() => handler.reject(DioException(requestOptions: options));
}

Future<_Catalogue> _openDriverPay(
    WidgetTester tester, List<_Estimate> requests) async {
  final repo = _Catalogue(
    respond: (options, handler) => requests.add(_Estimate(options, handler)),
  )
    ..positionLabel = 'Car Driver'
    ..drivingEnabled = true
    ..applicable = false;
  await _open(tester, repo, const HireEmployeeScreen());
  for (final label in [
    'Full time',
    'Ocean services',
    'Continue',
    'Car Driver',
    'Continue',
    'Local',
  ]) {
    await _tap(tester, label);
  }
  await _selectGraduate(tester);
  await tester.enterText(find.byType(TextField).first, '65');
  await tester.pumpAndSettle();
  await _tap(tester, 'Continue');
  expect(find.byType(HiringWorkModeCards), findsNothing);
  await tester.pump(const Duration(milliseconds: 500));
  expect(requests, isEmpty, reason: 'A confirmed location is required.');
  tester
      .widget<HiringLocationSearch>(find.byType(HiringLocationSearch))
      .onPick(const HiringLocationPick(
        id: 'place-1',
        name: 'Kochi',
        districtName: 'Ernakulam',
        stateName: 'Kerala',
        needsConfirmation: false,
      ));
  await _flushEstimate(tester);
  expect(requests, hasLength(1));
  return repo;
}

Finder _countText(String text) => find.descendant(
      of: find.byType(HiringMatchEstimateCard),
      matching: find.text(text),
    );

Future<void> _openInternshipQualifications(
    WidgetTester tester, _Catalogue repo, Widget form) async {
  await _open(tester, repo, form);
  await _tap(tester, 'Internship');
  await _tap(tester, 'Ocean services');
  await _tap(tester, 'Continue');
  await _tap(tester, 'Dive planner');
  await _tap(tester, 'Continue');
}

Future<void> _resume(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
}

void main() {
  setUp(AppDataCache.instance.clearAll);
  tearDown(AppDataCache.instance.clearAll);

  testWidgets('both forms follow master changes without stale preferences',
      (tester) async {
    for (final form in [
      const SeekerProfileWizard(),
      const HireEmployeeScreen()
    ]) {
      AppDataCache.instance.clearAll();
      final repo = _Catalogue();
      await _open(tester, repo, form);
      await _tap(tester, 'Full time');
      await _tap(tester, 'Ocean services');
      await _tap(tester, 'Continue');
      await _tap(tester, 'Dive planner');
      await _tap(tester, 'Continue');
      final field = find.byType(DrivingPreferences);
      expect(field, findsNothing);
      for (final enabled in [true, false, true]) {
        repo.drivingEnabled = enabled;
        repo.version++;
        await _resume(tester);
        if (enabled) {
          expect(tester.widget<DrivingPreferences>(field).value, isEmpty);
          await _tap(tester, 'Local');
        } else {
          expect(field, findsNothing);
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
      'profile restores and saves both preferences on an enabled position',
      (tester) async {
    final repo = _Catalogue()..drivingEnabled = true;
    await _open(
        tester,
        repo,
        SeekerProfileWizard(existing: {
          ..._profile,
          'skillIds': ['k-79'],
          'drivingPreferences': ['local'],
        }));
    await _tap(tester, 'Continue');
    await _tap(tester, 'Continue');
    final field = find.byType(DrivingPreferences);
    expect(tester.widget<DrivingPreferences>(field).value, {'local'});
    await _tap(tester, 'Long Distance');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Save profile');
    expect(repo.saved?['drivingPreferences'],
        unorderedEquals(['local', 'long_distance']));
  });

  testWidgets(
      'changing position clears driving preferences regardless of label',
      (tester) async {
    final repo = _Catalogue()
      ..drivingEnabled = true
      ..applicable = false;
    await _open(
        tester,
        repo,
        SeekerProfileWizard(existing: {
          ..._profile,
          'skillIds': ['k-79'],
        }));
    await _tap(tester, 'Continue');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Continue');
    expect(
        find.text('Choose at least one driving preference.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await _tap(tester, 'Local');
    await _tap(tester, 'Continue');
    expect(find.byType(HiringWorkModeCards), findsNothing);
    expect(find.byType(HiringLocationSearch), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await _tap(tester, 'Driver');
    await _tap(tester, 'Continue');
    expect(find.byType(DrivingPreferences), findsNothing);
    await _tap(tester, 'Continue');
    expect(find.byType(HiringWorkModeCards), findsOneWidget);
    await _tap(tester, 'Continue');
    await _tap(tester, 'Save profile');
    expect(repo.saved?['positionId'], 'p-20');
    expect(repo.saved, isNot(contains('drivingPreferences')));
  });

  for (final choice in ['Immediately', 'Choose date', 'Deselect']) {
    testWidgets('Hire Employee reviews and publishes joining date – $choice',
        (tester) async {
      final requests = <_Estimate>[];
      final repo = await _openDriverPay(tester, requests);
      requests.single.reply({'estimated': 1});
      await tester.pumpAndSettle();
      final options = find.widgetWithText(Wrap, 'Immediately').first;
      final clear =
          find.descendant(of: options, matching: find.byIcon(Icons.clear));
      bool selected(String label) =>
          tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label))
              .selected;
      expect(clear, findsNothing);
      expect(jsonDecode(requests.single.query['hiringTerms']),
          isNot(contains('joiningDate')));

      await _tap(tester, 'Immediately');
      expect(selected('Immediately'), isTrue);
      expect(clear, findsNothing);
      var value = 'IMMEDIATE';
      var label = 'Immediately';
      if (choice == 'Choose date') {
        await _tap(tester, choice);
        final picker =
            tester.widget<CalendarDatePicker>(find.byType(CalendarDatePicker));
        expect(picker.firstDate, DateUtils.dateOnly(DateTime.now()));
        final date = picker.initialDate!;
        value = DateFormat('yyyy-MM-dd').format(date);
        label = DateFormat('d MMM yyyy').format(date);
        await _tap(tester, 'OK');
        expect(selected(label), isTrue);
        expect(selected('Immediately'), isFalse);
        expect(clear, findsNothing);
        await _tap(tester, label);
        await _tap(tester, 'Cancel');
        expect(selected(label), isTrue);
        expect(clear, findsNothing);
      } else if (choice == 'Deselect') {
        await _tap(tester, 'Immediately');
        expect(selected('Immediately'), isFalse);
        expect(clear, findsNothing);
      }

      await _tap(tester, 'Continue');
      final visible = choice == 'Deselect' ? findsNothing : findsOneWidget;
      expect(find.text('Joining date'), visible);
      expect(find.text(label), visible);
      await _tap(tester, 'Choose package');
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await _tap(tester, 'Start matching (use coins)');
      final terms = repo.saved!['hiringTerms'] as Map;
      if (choice == 'Deselect') {
        expect(terms, isNot(contains('joiningDate')));
      } else {
        expect(terms['joiningDate'], value);
      }
    });
  }

  testWidgets('Hire Employee reserves the selected package at the quoted price',
      (tester) async {
    final requests = <_Estimate>[];
    final repo = await _openDriverPay(tester, requests);
    repo.packageFees = {5: 40, 10: 80, 15: 120};
    requests.single.reply({'estimated': 3});
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue');
    expect(find.textContaining('After 24 hours, unused coins'), findsOneWidget);
    await _tap(tester, 'Choose package');
    expect(find.text('8 coins per candidate'), findsNWidgets(3));
    expect(find.text('40 Coins (₹40)'), findsOneWidget);
    final consent = find.byType(CheckboxListTile);
    await tester.tap(consent);
    await tester.pumpAndSettle();
    await _tap(tester, '80 Coins');
    expect(tester.widget<CheckboxListTile>(consent).value, isFalse);
    expect(find.text('80 Coins (₹80)'), findsOneWidget);
    expect(find.text('20 Coins (₹20)'), findsOneWidget);
    await tester.tap(consent);
    await tester.pumpAndSettle();
    await _tap(tester, 'Start matching (use coins)');
    expect(repo.saved?['candidatePackage'], 10);
    expect(repo.saved?['expectedPackageFee'], 80);
    expect(repo.saved?['packageTermsAccepted'], isTrue);
  });

  testWidgets(
      'Car Driver count refreshes after edits and matches the published requirements',
      (tester) async {
    final requests = <_Estimate>[];
    final repo = await _openDriverPay(tester, requests);
    expect(_countText('Updating estimate…'), findsOneWidget);
    expect(requests.single.query['drivingPreferences'], 'local');
    expect(requests.single.query['minimumMarksBps'], 6500);
    requests.single.reply({'estimated': 0});
    await tester.pumpAndSettle();
    expect(_countText('0'), findsOneWidget);
    expect(_countText('No candidates match these requirements yet'),
        findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await _tap(tester, 'Long Distance');
    await tester.enterText(find.byType(TextField).first, '50');
    await tester.pump(const Duration(milliseconds: 500));
    expect(requests, hasLength(1),
        reason: 'Do not count half-edited requirements.');
    await tester.tap(find.text('Continue').last);
    await _flushEstimate(tester);
    expect(requests, hasLength(2));
    expect(_countText('0'), findsNothing);
    final query = requests.last.query;
    expect(query['jobType'], 'Car Driver');
    expect(query['positionId'], 'p-19');
    expect(query['drivingPreferences'], 'local,long_distance');
    expect(query, isNot(contains('workMode')));
    expect(query, isNot(contains('workModes')));
    expect(query['locationId'], 'place-1');
    expect(query['location'], 'Kochi, Ernakulam, Kerala');
    expect(query['minimumMarksBps'], 5000);
    requests.last.reply({'estimated': 1});
    await tester.pumpAndSettle();
    expect(_countText('1'), findsOneWidget);
    expect(_countText('candidate matches your requirements'), findsOneWidget);

    await _tap(tester, 'Continue');
    await _tap(tester, 'Choose package');
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await _tap(tester, 'Start matching (use coins)');
    final saved = repo.saved!;
    for (final key in [
      'jobType',
      'sectorId',
      'positionId',
      'employmentType',
      'qualificationId',
      'minimumMarksBps',
      'location',
      'locationId',
      'salaryMin',
      'salaryMax',
      'salaryPeriod',
    ]) {
      expect(query[key], saved[key], reason: key);
    }
    expect(query['experienceMin'], saved['experienceMinYears']);
    expect(query['languageIds'].split(','), saved['languageIds']);
    expect(query['drivingPreferences'].split(','), saved['drivingPreferences']);
    expect(jsonDecode(query['hiringTerms']), saved['hiringTerms']);
  });

  testWidgets('only the latest location and pay may change the candidate count',
      (tester) async {
    final requests = <_Estimate>[];
    await _openDriverPay(tester, requests);
    final minimum = find.widgetWithText(TextField, '25000');
    await tester.enterText(minimum, '26000');
    await _flushEstimate(tester);
    await tester.enterText(find.widgetWithText(TextField, '26000'), '27000');
    await _flushEstimate(tester);
    expect(requests.map((r) => r.query['salaryMin']), [25000, 26000, 27000]);
    requests.last.reply({'estimated': 3});
    await tester.pumpAndSettle();
    expect(_countText('3'), findsOneWidget);
    expect(_countText('candidates match your requirements'), findsOneWidget);
    requests[1].reply({'estimated': 0});
    await tester.pumpAndSettle();
    expect(_countText('3'), findsOneWidget);
    requests.first.fail();
    await tester.pumpAndSettle();
    expect(_countText('3'), findsOneWidget);
    expect(_countText('Retry'), findsNothing);

    await tester.enterText(
        find.widgetWithText(TextField, 'Street address (optional)'), 'MG Road');
    await _flushEstimate(tester);
    expect(requests, hasLength(4));
    expect(
        requests.last.query['location'], 'Kochi, Ernakulam, Kerala · MG Road');
    tester
        .widget<HiringLocationSearch>(find.byType(HiringLocationSearch))
        .onSelectionCleared!();
    await tester.pump();
    expect(_countText('Updating estimate…'), findsNothing);
    requests.last.reply({'estimated': 2});
    await tester.pumpAndSettle();
    expect(_countText('Set location and salary to see an estimate'),
        findsOneWidget);
    expect(_countText('2'), findsNothing);
  });

  testWidgets(
      'failed and malformed estimates offer retry instead of a false zero',
      (tester) async {
    final requests = <_Estimate>[];
    await _openDriverPay(tester, requests);
    requests.first.fail();
    for (final badResponse in <Map<String, dynamic>>[
      {},
      {'estimated': 'invalid'},
      {'estimated': -1}
    ]) {
      await tester.pumpAndSettle();
      expect(_countText('Unable to estimate candidates'), findsOneWidget);
      expect(_countText('0'), findsNothing);
      await tester.ensureVisible(_countText('Retry'));
      await tester.tap(_countText('Retry'));
      await _flushEstimate(tester);
      requests.last.reply(badResponse);
    }
    await tester.pumpAndSettle();
    expect(_countText('0'), findsNothing);
    await tester.tap(_countText('Retry'));
    await _flushEstimate(tester);
    requests.last.reply({'estimated': 1});
    await tester.pumpAndSettle();
    expect(_countText('1'), findsOneWidget);

    final refresh = find.byTooltip('Refresh candidate count');
    await tester.ensureVisible(refresh);
    await tester.tap(refresh);
    await _flushEstimate(tester);
    expect(requests, hasLength(6));
    expect(requests.last.query, requests.first.query);
    requests.last.reply({'estimated': 4});
    await tester.pumpAndSettle();
    expect(_countText('4'), findsOneWidget);
  });

  testWidgets(
      'Hire Employee preserves preferences on review and uses them in estimates and requests',
      (tester) async {
    Map<String, dynamic>? query;
    final repo = _Catalogue(onEstimate: (params) => query = params)
      ..drivingEnabled = true;
    const company = '731cd23d-3dd2-477c-afa7-b5b7324e2856';
    await _open(tester, repo, const HireEmployeeScreen(businessId: company));
    await _tap(tester, 'Full time');
    await _tap(tester, 'Ocean services');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Dive planner');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Local');
    await _selectGraduate(tester);
    await tester.enterText(find.byType(TextField).first, '65');
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue');
    await _tap(tester, 'Remote');
    await _tap(tester, 'Onsite');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(query?['drivingPreferences'], 'local');
    expect(query?['workModes'], 'REMOTE');
    expect(query, isNot(contains('locationId')));
    await _tap(tester, 'Continue');
    await _tap(tester, 'Edit');
    final field = find.byType(DrivingPreferences);
    expect(tester.widget<DrivingPreferences>(field).value, {'local'});
    await _tap(tester, 'Long Distance');
    await _tap(tester, 'Continue');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(query?['drivingPreferences'], 'local,long_distance');
    expect(query?['businessId'], company);
    await _tap(tester, 'Continue');
    await _tap(tester, 'Choose package');
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await _tap(tester, 'Start matching (use coins)');
    expect(repo.saved?['drivingPreferences'],
        unorderedEquals(['local', 'long_distance']));
    expect(repo.saved?['businessId'], company);
    expect(repo.saved?['workModes'], ['REMOTE']);
    expect(repo.saved?['location'], 'Remote');
    expect(repo.saved, isNot(contains('locationId')));
  });

  testWidgets('master changes override Remote on both forms', (tester) async {
    for (final employer in [false, true]) {
      AppDataCache.instance.clearAll();
      Map<String, dynamic>? query;
      final repo = _Catalogue(onEstimate: (params) => query = params);
      await _open(
        tester,
        repo,
        employer
            ? const HireEmployeeScreen()
            : SeekerProfileWizard(existing: {
                ..._profile,
                'skillIds': ['k-79'],
              }),
      );
      if (employer) {
        await _tap(tester, 'Full time');
        await _tap(tester, 'Ocean services');
      }
      await _tap(tester, 'Continue');
      if (employer) await _tap(tester, 'Dive planner');
      await _tap(tester, 'Continue');
      if (employer) {
        await _selectGraduate(tester);
        await tester.enterText(find.byType(TextField).first, '65');
        await tester.pumpAndSettle();
      }
      await _tap(tester, 'Continue');
      if (employer) {
        await _tap(tester, 'Remote');
        await _tap(tester, 'Onsite');
      }
      final cards = find.byType(HiringWorkModeCards);
      final picker = find.byType(HiringLocationSearch);
      expect(tester.widget<HiringWorkModeCards>(cards).selected, {'REMOTE'});
      expect(picker, findsNothing);
      for (final enabled in [false, true, false]) {
        repo.applicable = enabled;
        repo.version++;
        await _resume(tester);
        expect(cards, enabled ? findsOneWidget : findsNothing);
        expect(picker, enabled ? findsNothing : findsOneWidget);
      }
      query = null;
      await tester.enterText(
          find.descendant(of: picker, matching: find.byType(TextField)), 'Koc');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await _tap(tester, 'Kochi');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await _tap(tester, 'Continue');
      expect(find.text('Remote'), findsNothing);
      expect(find.text('Work arrangement'), findsNothing);
      expect(find.text('Work Preferences'), findsNothing);
      if (employer) {
        expect(query, containsPair('locationId', 'place-1'));
        expect(query, isNot(contains('workModes')));
        expect(query, isNot(contains('workMode')));
        await _tap(tester, 'Choose package');
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pumpAndSettle();
        await _tap(tester, 'Start matching (use coins)');
      } else {
        await _tap(tester, 'Save profile');
      }
      expect(repo.saved!['locationId'], 'place-1');
      final fields = employer ? repo.saved : repo.saved!['seekerDetails'];
      expect(fields, isNot(contains('workModes')));
      expect(fields, isNot(contains('workMode')));
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
      'Hire Employee estimates, reviews and publishes mixed arrangements and schedules',
      (tester) async {
    Map<String, dynamic>? query;
    final repo = _Catalogue(onEstimate: (params) => query = params);
    await _open(tester, repo, const HireEmployeeScreen());
    await _tap(tester, 'Full time');
    await _tap(tester, 'Ocean services');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Dive planner');
    await _tap(tester, 'Continue');
    await _selectGraduate(tester);
    await tester.enterText(find.byType(TextField).first, '65');
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue');
    final next = find.widgetWithText(GxButton, 'Continue');
    final modes = find.byType(HiringWorkModeCards);
    expect(tester.widget<HiringWorkModeCards>(modes).selected, {'ONSITE'});
    await _tap(tester, 'Onsite');
    expect(find.text('Select at least one work arrangement.'), findsOneWidget);
    expect(tester.widget<GxButton>(next).onTap, isNull);
    await _tap(tester, 'Remote');
    expect(find.text('Job location'), findsNothing);
    await _tap(tester, 'Hybrid');
    expect(find.text('Job location'), findsOneWidget);
    expect(tester.widget<GxButton>(next).onTap, isNull);
    tester
        .widget<HiringLocationSearch>(find.byType(HiringLocationSearch))
        .onPick(const HiringLocationPick(
          id: 'place-1',
          name: 'Kochi',
          districtName: 'Ernakulam',
          stateName: 'Kerala',
          needsConfirmation: false,
        ));
    await tester.pumpAndSettle();
    final choices = find.byType(WorkScheduleChoices);
    expect(tester.widget<WorkScheduleChoices>(choices).selected, {'DAY'});

    await _tap(tester, 'Day Time Job');
    expect(find.text('Select at least one work schedule.'), findsOneWidget);
    expect(tester.widget<GxButton>(next).onTap, isNull);
    await _tap(tester, 'Day Time Job');
    await _tap(tester, 'Night Time Job');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    final estimate = jsonDecode(query!['hiringTerms'] as String);
    final estimatedModes = (query!['workModes'] as String).split(',');
    expect(estimatedModes, unorderedEquals(['REMOTE', 'HYBRID']));
    expect(query!['workMode'], estimatedModes.first);
    expect(query!['locationId'], 'place-1');
    expect(estimate['workSchedules'], ['DAY', 'NIGHT']);
    expect(estimate['workSchedule'], 'DAY');
    await _tap(tester, 'Continue');
    expect(find.text('Day Time Job, Night Time Job'), findsOneWidget);
    expect(find.text(estimatedModes.map(hiringWorkModeLabel).join(', ')),
        findsOneWidget);

    await _tap(tester, 'Edit');
    await _tap(tester, 'Continue');
    expect(tester.widget<HiringWorkModeCards>(modes).selected,
        {'REMOTE', 'HYBRID'});
    expect(
        tester.widget<WorkScheduleChoices>(choices).selected, {'DAY', 'NIGHT'});
    await _tap(tester, 'Day Time Job');
    await _tap(tester, 'Shift-Based Job');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Choose package');
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await _tap(tester, 'Start matching (use coins)');
    final terms = repo.saved!['hiringTerms'] as Map;
    expect(repo.saved!['workModes'], estimatedModes);
    expect(repo.saved!['workMode'], estimatedModes.first);
    expect(repo.saved!['locationId'], 'place-1');
    expect(terms['workSchedules'], unorderedEquals(['NIGHT', 'SHIFT']));
    expect(terms['workSchedule'], terms['workSchedules'].first);
  });

  testWidgets('the compact status picker only reports a changed selection',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final changes = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CourseStatusField(value: 'FINAL_YEAR', onChanged: changes.add),
      ),
    ));
    await _tap(tester, 'Final Year / Awaiting Results');
    expect(find.text('Completed').hitTestable(), findsOneWidget);
    await _tap(tester, 'Final Year / Awaiting Results');
    expect(changes, isEmpty);
    await _tap(tester, 'Final Year / Awaiting Results');
    await _tap(tester, 'Completed');
    expect(changes, ['COMPLETED']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('internships use the same three statuses for every qualification',
      (tester) async {
    await _openInternshipQualifications(
        tester, _Catalogue(), const SeekerProfileWizard());
    var current = 'Select qualification';
    for (final qualification in [
      'Below Class 10',
      'ITI / Diploma',
      'Graduate',
      'Postgraduate',
    ]) {
      await _tap(tester, current);
      await _tap(tester, qualification);
      current = qualification;
      await _tap(tester, 'Select course status');
      final options = find.descendant(
          of: find.byType(BottomSheet), matching: find.byType(Text));
      expect(tester.widgetList<Text>(options).map((t) => t.data), [
        'Select course status',
        'Currently Studying',
        'Final Year / Awaiting Results',
        'Completed',
      ]);
      await _tap(tester, 'Currently Studying');
      expect(find.text('Currently Studying'), findsOneWidget);
    }
  });

  testWidgets('internship status and marks survive creation, edits and reopen',
      (tester) async {
    final repo = _Catalogue();
    await _openInternshipQualifications(
        tester, repo, const SeekerProfileWizard());
    await _tap(tester, 'Select qualification');
    await _tap(tester, 'ITI / Diploma');

    var current = 'Select course status';
    for (final (label, code) in [
      ('Final Year / Awaiting Results', 'FINAL_YEAR'),
      ('Currently Studying', 'PURSUING'),
      ('Completed', 'COMPLETED'),
    ]) {
      await _tap(tester, current);
      await _tap(tester, label);
      final marks = find.widgetWithText(
          TextField,
          code == 'COMPLETED'
              ? 'Qualification marks (%)'
              : 'Latest year marks (%)');
      await tester.enterText(marks, '72.5');
      await _tap(tester, 'Continue');
      if (repo.saved == null) {
        await _tap(tester, 'Remote');
        await _tap(tester, 'Onsite');
        await _tap(tester, 'Unpaid');
      }
      await _tap(tester, 'Continue');
      expect(find.text(label), findsOneWidget);
      await _tap(tester, 'Save profile');
      final saved = repo.saved!;
      expect(saved['seekerDetails']['qualificationCourseStatus'], code);
      expect(saved['seekerDetails']['qualificationMarksBps'], 7250);
      await tester.pumpWidget(const SizedBox.shrink());
      await _open(tester, repo,
          SeekerProfileWizard(existing: {...saved, 'id': 'intern-profile'}));
      await _tap(tester, 'Continue');
      await _tap(tester, 'Continue');
      expect(find.text(label), findsOneWidget);
      expect(tester.widget<TextField>(marks).controller!.text, '72.5');
      current = label;
    }
  });

  testWidgets('employers estimate and publish the same final year requirement',
      (tester) async {
    Map<String, dynamic>? query;
    final repo = _Catalogue(onEstimate: (params) => query = params);
    await _openInternshipQualifications(
        tester, repo, const HireEmployeeScreen());
    await _selectGraduate(tester);
    await _tap(tester, 'Select course status');
    await _tap(tester, 'Final Year / Awaiting Results');
    await tester.enterText(
        find.widgetWithText(TextField, 'Latest year marks (minimum %)'), '65');
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue');
    await _tap(tester, 'Remote');
    await _tap(tester, 'Onsite');
    await _tap(tester, 'Unpaid');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(query?['qualificationCourseStatus'], 'FINAL_YEAR');
    await _tap(tester, 'Continue');
    expect(find.text('Final Year / Awaiting Results'), findsOneWidget);
    await _tap(tester, 'Choose package');
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await _tap(tester, 'Start matching (use coins)');
    expect(repo.saved?['qualificationCourseStatus'], 'FINAL_YEAR');
  });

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
    await _tap(tester, 'Onsite');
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

  testWidgets(
      'Hire Employee keeps multiple types through back, estimate and publish',
      (tester) async {
    Map<String, dynamic>? query;
    final repo = _Catalogue(onEstimate: (params) => query = params)
      ..positionLabel = 'Car Driver'
      ..typeLabel = 'Type'
      ..typeChoices = ['Personal', 'Family', 'Company'];
    await _open(tester, repo, const HireEmployeeScreen());
    for (final label in [
      'Full time',
      'Ocean services',
      'Continue',
      'Car Driver',
      'Continue',
      ...repo.typeChoices,
    ]) {
      await _tap(tester, label);
    }
    expect(find.text('Type (3 selected)'), findsOneWidget);
    await _selectGraduate(tester);
    await tester.enterText(find.byType(TextField).first, '65');
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue');
    await _tap(tester, 'Remote');
    await _tap(tester, 'Onsite');
    await _flushEstimate(tester);
    expect(query?['specializationIds'], 'sp-1,sp-2,sp-3');

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    for (final label in repo.typeChoices) {
      final chip =
          tester.widget<FilterChip>(find.widgetWithText(FilterChip, label));
      expect(chip.selected, isTrue);
      expect(chip.showCheckmark, isTrue);
    }
    await _tap(tester, 'Family');
    expect(find.text('Type (2 selected)'), findsOneWidget);
    await _tap(tester, 'Continue');
    await _flushEstimate(tester);
    expect(query?['specializationIds'], 'sp-1,sp-3');
    await _tap(tester, 'Continue');
    expect(find.text('Personal, Company'), findsOneWidget);
    await _tap(tester, 'Choose package');
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await _tap(tester, 'Start matching (use coins)');
    expect(repo.saved?['specializationIds'], ['sp-1', 'sp-3']);
  });

  testWidgets('a non-driver position combines quick types and searched types',
      (tester) async {
    final repo = _Catalogue()
      ..typeLabel = 'Diving area'
      ..typeChoices = [
        'Offshore',
        'Inshore',
        'Lake',
        'Bay',
        'Harbour',
        'Canal',
        'North reef',
        'South reef',
      ];
    await _open(tester, repo, const HireEmployeeScreen());
    for (final label in [
      'Full time',
      'Ocean services',
      'Continue',
      'Dive planner',
      'Continue',
      'Offshore',
      'Inshore',
      'Show more',
    ]) {
      await _tap(tester, label);
    }
    final search = find.descendant(
        of: find.byType(BottomSheet), matching: find.byType(TextField));
    await tester.enterText(search, 'reef');
    await tester.pumpAndSettle();
    await _tap(tester, 'North reef');
    await _tap(tester, 'South reef');
    await _tap(tester, 'OK (4 selected)');
    expect(find.text('Diving area (4 selected)'), findsOneWidget);
    await _tap(tester, 'North reef');
    expect(find.text('North reef'), findsNothing);
    expect(find.text('Diving area (3 selected)'), findsOneWidget);
    for (final label in ['Offshore', 'Inshore', 'South reef']) {
      expect(
          tester
              .widget<FilterChip>(find.widgetWithText(FilterChip, label))
              .selected,
          isTrue);
    }
  });

  testWidgets('Hire Employee keeps the current position above every step',
      (tester) async {
    final repo = _PaymentCatalogue()
      ..positionLabel = 'Car Driver'
      ..drivingEnabled = true;
    await _open(tester, repo, const HireEmployeeScreen());
    final heading = find.textContaining('Selected Position: ');
    void expectPosition(String name, String step) {
      expect(heading, findsOneWidget);
      expect(find.text('Selected Position: $name'), findsOneWidget);
      expect(tester.getBottomLeft(heading).dy,
          lessThan(tester.getTopLeft(find.text(step)).dy));
    }

    expect(heading, findsNothing);
    await _tap(tester, 'Full time');
    await _tap(tester, 'Ocean services');
    await _tap(tester, 'Continue');
    expect(heading, findsNothing);
    await _tap(tester, 'Car Driver');
    expectPosition('Car Driver', 'Step 2 of 5 · Position');
    await _tap(tester, 'Continue');
    expectPosition('Car Driver', 'Step 3 of 5 · Requirements');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await _tap(tester, 'Driver');
    expectPosition('Driver', 'Step 2 of 5 · Position');
    await _tap(tester, 'Continue');
    expectPosition('Driver', 'Step 3 of 5 · Requirements');
    await _selectGraduate(tester);
    await tester.enterText(find.byType(TextField).first, '65');
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue');
    expectPosition('Driver', 'Step 4 of 5 · Location & pay');
    await _tap(tester, 'Remote');
    await _tap(tester, 'Onsite');
    await _flushEstimate(tester);
    await _tap(tester, 'Continue');
    expectPosition('Driver', 'Step 5 of 5 · Review');
    await _tap(tester, 'Choose package');
    expectPosition('Driver', 'PACKAGE');
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await _tap(tester, 'Review payment');
    expectPosition('Driver', 'PAYMENT');
    expect(find.text('Continue to Razorpay'), findsOneWidget);
  });

  testWidgets('a long position stays pinned when scrolling on a small phone',
      (tester) async {
    const role = 'Senior Electrical Maintenance and Automation Engineer';
    await _open(
        tester, _Catalogue()..positionLabel = role, const HireEmployeeScreen());
    for (final label in [
      'Full time',
      'Ocean services',
      'Continue',
      role,
      'Continue'
    ]) {
      await _tap(tester, label);
    }
    await tester.binding.setSurfaceSize(const Size(320, 480));
    await tester.pumpAndSettle();
    final title = find.text('Selected Position: $role');
    final top = tester.getTopLeft(title);
    final field = find.text('Qualification (required)');
    final before = tester.getTopLeft(field).dy;
    await tester.drag(field, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(field).dy, lessThan(before));
    expect(tester.getTopLeft(title), top);
    expect(find.byTooltip('Selected Position: $role'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('location search and the position fit above a small keyboard',
      (tester) async {
    const role = 'Control & Automation Engineer';
    await _open(
        tester, _Catalogue()..positionLabel = role, const HireEmployeeScreen());
    for (final label in [
      'Full time',
      'Ocean services',
      'Continue',
      role,
      'Continue'
    ]) {
      await _tap(tester, label);
    }
    await _selectGraduate(tester);
    await tester.enterText(find.byType(TextField).first, '65');
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue');
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.binding.setSurfaceSize(const Size(320, 480));
    await tester.pumpAndSettle();
    final search = find.descendant(
        of: find.byType(HiringLocationSearch),
        matching: find.byType(TextField));
    await tester.ensureVisible(search);
    await tester.tap(search);
    tester.view.viewInsets = const FakeViewPadding(bottom: 216);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Selected Position: $role').hitTestable(), findsOneWidget);
    expect(search.hitTestable(), findsOneWidget);
    expect(
        tester
            .widget<EditableText>(find.descendant(
                of: search, matching: find.byType(EditableText)))
            .focusNode
            .hasFocus,
        isTrue);
    await tester.ensureVisible(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Continue').hitTestable(), findsOneWidget);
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
    expect(find.byType(DrivingPreferences), findsNothing);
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
    expect(find.byType(DrivingPreferences), findsNothing);
    await _selectGraduate(tester);
    await tester.enterText(find.byType(TextField).first, '65');
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue');
    await _tap(tester, 'Remote');
    await _tap(tester, 'Onsite');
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
    expect(find.textContaining('Selected Position: '), findsNothing);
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
