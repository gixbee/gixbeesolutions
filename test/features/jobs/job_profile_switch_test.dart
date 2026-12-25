import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/find_job_module.dart';
import 'package:gixbee/features/jobs/hiring_catalog.dart';
import 'package:gixbee/features/jobs/job_types_screen.dart';
import 'package:gixbee/features/jobs/seeker_profile_wizard.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/repositories/talent_repository.dart';

class ProfileMatchingRepository extends MatchingRepository {
  ProfileMatchingRepository() : super(Dio());
  final profiles = [
    {
      'id': 'developer',
      'jobType': 'Software Developer',
      'matchingPaused': false
    },
    {'id': 'teacher', 'jobType': 'Teacher', 'matchingPaused': false},
  ];
  final updates = <String>[];
  final deleted = <String>[];
  final payloads = <Map<String, dynamic>>[];
  Completer<void>? pending;
  bool matchingDetailsReady = true;

  @override
  Future<Map<String, dynamic>> jobMatchingDetails() async => {
        'ready': matchingDetailsReady,
        'dateOfBirth': '1990-01-01',
        'dateOfBirthFromAccount': true,
        'gender': 'FEMALE',
        'genderFromAccount': true,
        'languageIds': ['en'],
      };

  @override
  Future<Map<String, dynamic>> hiringCatalogue() async => {
        'languages': [
          {'id': 'en', 'label': 'English', 'isActive': true},
        ],
      };

  @override
  Future<Map<String, dynamic>> saveJobMatchingDetails(
      Map<String, dynamic> details) async {
    matchingDetailsReady = true;
    return jobMatchingDetails();
  }

  @override
  Future<List<Map<String, dynamic>>> listPreferences() async =>
      profiles.map((profile) => Map<String, dynamic>.from(profile)).toList();

  @override
  Future<void> deletePreference(String id) async {
    deleted.add(id);
    profiles.removeWhere((profile) => profile['id'] == id);
  }

  @override
  Future<Map<String, dynamic>> updatePreference(
      String id, Map<String, dynamic> body) async {
    updates.add(id);
    payloads.add(body);
    if (pending != null) await pending!.future;
    final profile = profiles.firstWhere((profile) => profile['id'] == id);
    profile['matchingPaused'] = body['matchingPaused'] as bool;
    return Map<String, dynamic>.from(profile);
  }
}

class ProfileTalentRepository extends TalentRepository {
  ProfileTalentRepository({this.status = 'ACTIVE'}) : super(Dio());
  final String status;
  int globalWrites = 0;

  @override
  Future<Map<String, dynamic>> getProfile() async => {
        'profileStatus': status,
        'preferredRoles': ['Software Developer'],
        'employmentTypes': ['FT'],
        'locationId': 'kollam',
      };

  @override
  Future<Map<String, dynamic>> updateProfile(Map<String, dynamic> data) async {
    globalWrites++;
    return data;
  }
}

Finder _availability(String id) =>
    find.byKey(ValueKey('job-profile-switch-$id'));

Finder _profileCard(String id) =>
    find.ancestor(of: _availability(id), matching: find.byType(Card));

Future<void> _openProfiles(
  WidgetTester tester,
  ProfileMatchingRepository repository, {
  ProfileTalentRepository? talent,
  bool inModule = false,
  double textScale = 1,
}) async {
  await tester.pumpWidget(ProviderScope(
      overrides: [
        matchingRepositoryProvider.overrideWithValue(repository),
        talentRepositoryProvider
            .overrideWithValue(talent ?? ProfileTalentRepository()),
        hiringCatalogProvider
            .overrideWith((ref) async => HiringCatalog.fallback),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: inModule
            ? const FindJobModule(initialIndex: 2)
            : const Scaffold(body: JobTypesScreen()),
      )));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('internship details show the saved course status on small screens',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = ProfileMatchingRepository();
    repository.profiles.first.addAll({
      'employmentType': 'INTERN',
      'qualificationLabel': 'Diploma',
      'seekerDetails': {
        'qualificationCourseStatus': 'FINAL_YEAR',
        'qualificationMarksBps': 6250,
      },
    });
    await _openProfiles(tester, repository);
    final view = find.descendant(
        of: _profileCard('developer'), matching: find.text('View Details'));
    await tester.ensureVisible(view);
    await tester.pumpAndSettle();
    await tester.tap(view);
    await tester.pumpAndSettle();
    expect(find.text('Job Profile Details'), findsOneWidget);
    expect(find.text('Course status'), findsOneWidget);
    expect(find.text('Final Year / Awaiting Results'), findsOneWidget);
    expect(find.text('62.5%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('details belong to the selected card and share its summary',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = ProfileMatchingRepository();
    repository.profiles.first['seekerDetails'] = {'workSchedule': 'NIGHT'};
    repository.profiles.last.addAll({
      'sectorLabel': 'Mechanical, HVAC & Appliances',
      'positionLabel': 'AC Installer',
      'qualificationLabel': 'Diploma',
      'specializationLabels': ['AC installation', 'Servicing'],
      'employmentType': 'FT',
      'expectedSalaryPeriod': 'WEEKLY',
      'expectedSalary': '25000.00',
      'salaryNegotiable': true,
      'noticePeriod': 'DAYS_15',
      'experienceYears': 2,
      'skillLabels': ['AC Servicing', 'Troubleshooting'],
      'skills': ['AC Servicing'],
      'resumeSizeBytes': 1258291,
      'seekerDetails': {
        'workMode': 'ONSITE',
        'workModes': ['ONSITE', 'HYBRID', 'REMOTE'],
        'workSchedules': ['DAY', 'NIGHT', 'SHIFT', 'DAY'],
        'locations': [
          {'label': 'Kozhikode'},
          {'label': 'Feroke'},
        ],
        'travelRadiusKm': 25,
        'qualificationMarksBps': 6035,
        'resumeId': 'resume-2',
        'resumeName': 'My_Resume.pdf',
      },
    });
    await _openProfiles(tester, repository);
    final first = _profileCard('developer');
    final second = _profileCard('teacher');
    for (final schedule in ['Day Time', 'Shift-Based', 'Night Time']) {
      expect(find.descendant(of: first, matching: find.text(schedule)),
          schedule == 'Night Time' ? findsOneWidget : findsNothing);
      expect(find.descendant(of: second, matching: find.text(schedule)),
          findsOneWidget);
    }
    const summary = [
      'Sector: Mechanical, HVAC & Appliances',
      'AC Installer',
      'Full Time',
      '₹25,000 per week',
      'Kozhikode · Feroke'
    ];
    for (final text in summary) {
      expect(find.descendant(of: second, matching: find.text(text)),
          findsOneWidget);
    }
    for (final text in [
      'Profile Strength',
      'Diploma',
      'Troubleshooting',
      'AC Servicing'
    ]) {
      expect(find.text(text), findsNothing);
    }
    await tester
        .tap(find.descendant(of: second, matching: find.text('View Details')));
    await tester.pumpAndSettle();
    for (final text in [
      ...summary,
      'Job Profile Details',
      'Profile Overview',
      'Specialization',
      'AC installation, Servicing',
      'Qualifications & Skills',
      'Diploma',
      '60.35%',
      '2 Years',
      'AC Servicing',
      'Troubleshooting',
      'Work Preferences',
      'Onsite',
      'Hybrid',
      'Remote',
      'Kozhikode',
      'Feroke',
      'Within 25 km',
      'Day Time Job',
      'Shift-Based Job',
      'Night Time Job',
      'Pay & Availability',
      'Yes',
      'Within 15 days',
      'My_Resume.pdf',
      '1.2 MB',
      'View',
      'Edit',
      'Delete',
    ]) {
      expect(find.text(text),
          text == '₹25,000 per week' ? findsNWidgets(2) : findsOneWidget,
          reason: text);
    }
    for (final text in [
      'Software Developer',
      'Duplicate',
      'Job Description',
      'Work Mode'
    ]) {
      expect(find.text(text), findsNothing);
    }
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Job Profiles'), findsOneWidget);
    expect(find.text('View Details'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'details edit and confirmed deletion affect only the chosen profile',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 950));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = ProfileMatchingRepository();
    repository.profiles.last.addAll({
      'createdAt': '2023-01-01',
      'seekerDetails': {'workSchedule': 'NIGHT', 'workMode': 'REMOTE'},
      'employmentType': 'GIG',
    });
    await _openProfiles(tester, repository);
    await tester.tap(find.text('View Details').last);
    await tester.pumpAndSettle();
    expect(find.text('Resume'), findsNothing);
    expect(find.text('Specialization'), findsNothing);
    expect(find.text('Qualifications & Skills'), findsNothing);
    expect(find.text('Gig'), findsOneWidget);
    expect(find.byIcon(Icons.check_box_rounded), findsOneWidget);
    expect(
        find.byIcon(Icons.check_box_outline_blank_rounded), findsNWidgets(2));
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    final wizard =
        tester.widget<SeekerProfileWizard>(find.byType(SeekerProfileWizard));
    expect(wizard.existing, repository.profiles.last);
    Navigator.pop(tester.element(find.byType(SeekerProfileWizard)));
    await tester.pumpAndSettle();
    expect(find.text('Job Profile Details'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Remove "Teacher"'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repository.deleted, isEmpty);
    expect(find.text('Job Profile Details'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Delete')));
    await tester.pumpAndSettle();
    expect(repository.deleted, ['teacher']);
    expect(find.text('Job Profiles'), findsOneWidget);
    expect(find.text('Software Developer'), findsOneWidget);
    expect(find.text('Teacher'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saving from details returns to the refreshed matching card',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = ProfileMatchingRepository();
    await _openProfiles(tester, repository);
    await tester.tap(find.text('View Details').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    final wizard = find.byType(SeekerProfileWizard);
    expect(tester.widget<SeekerProfileWizard>(wizard).existing?['id'],
        'developer');
    repository.profiles.first.addAll({
      'expectedSalary': 31000,
      'expectedSalaryPeriod': 'MONTHLY',
      'seekerDetails': {
        'workSchedules': ['SHIFT', 'DAY']
      },
    });
    Navigator.pop(tester.element(wizard), SeekerProfileResult.profiles);
    await tester.pumpAndSettle();
    expect(find.text('Job Profiles'), findsOneWidget);
    for (final label in ['₹31,000 per month', 'Day Time', 'Shift-Based']) {
      expect(
          find.descendant(
              of: _profileCard('developer'), matching: find.text(label)),
          findsOneWidget);
      expect(
          find.descendant(
              of: _profileCard('teacher'), matching: find.text(label)),
          findsNothing);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'large text on a narrow phone still scrolls above details actions',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 680));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = ProfileMatchingRepository();
    repository.profiles.removeLast();
    repository.profiles.single.addAll({
      'sectorLabel': 'Engineering and mechanical services',
      'skills': ['Raspberry Pi programming', 'Validation and automation'],
      'employmentType': 'CONTRACT',
      'expectedSalary': 123456,
      'salaryNegotiable': false,
      'noticePeriod': 'CUSTOM_DATE',
      'availableOn': '2027-05-12',
      'seekerDetails': {
        'locations': [
          {'label': 'Thiruvananthapuram, Kerala'}
        ],
        'workModes': ['ONSITE', 'REMOTE'],
        'workSchedules': ['DAY', 'SHIFT'],
        'resumeId': 'saved',
        'resumeName': 'Very long software development resume.pdf',
      },
    });
    await _openProfiles(tester, repository, textScale: 1.5);
    await tester.scrollUntilVisible(find.text('View Details'), 250);
    await tester.pumpAndSettle();
    await tester.tap(find.text('View Details'));
    await tester.pumpAndSettle();
    final edit = tester.getRect(find.text('Edit'));
    await tester.scrollUntilVisible(find.text('View'), 300);
    await tester.pumpAndSettle();
    expect(find.text('No'), findsOneWidget);
    expect(find.text('12 May 2027'), findsOneWidget);
    expect(find.text('₹1,23,456 per month'), findsWidgets);
    expect(tester.getRect(find.text('Edit')), edit);
    expect(find.text('Delete').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'default and custom profile names show the role and location once',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = ProfileMatchingRepository();
    for (final (profile, role, title) in [
      (
        repository.profiles.first,
        'Exterior Painter',
        'Exterior Painter · Kollam, Kerala'
      ),
      (repository.profiles.last, 'Electrician', 'Weekday repairs'),
    ]) {
      profile.addAll({
        'jobType': role,
        'seekerDetails': {
          'profileName': title,
          'locations': [
            {'label': 'Kollam, Kerala'},
            {'label': 'Kochi, Kerala'},
          ],
        },
      });
    }
    await _openProfiles(tester, repository);
    expect(find.text('Exterior Painter'), findsOneWidget);
    expect(find.text('Weekday repairs'), findsOneWidget);
    for (final (id, role) in [
      ('developer', 'Exterior Painter'),
      ('teacher', 'Electrician')
    ]) {
      final card = _profileCard(id);
      for (final label in [role, 'Kollam, Kerala', 'Kochi, Kerala']) {
        expect(find.descendant(of: card, matching: find.textContaining(label)),
            findsOneWidget);
      }
    }
  });

  for (final (size, scale) in [
    (const Size(320, 680), 1.3),
    (const Size(390, 844), 1.0),
    (const Size(720, 960), 1.1),
  ]) {
    testWidgets(
        'profile action stays above navigation as cards scroll at $size, scale $scale',
        (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = ProfileMatchingRepository();
      for (final role in ['Exterior Painter', 'Electrician', 'Plumber']) {
        repository.profiles.add({
          'id': role,
          'jobType': role,
          'isPaid': true,
          'createdAt': '2024-01-01',
          'preferredLocation': 'Kollam, Kerala',
          'employmentType': 'FT',
          'expectedSalary': 20000,
          'skills': ['Equipment maintenance', 'Installation', 'Repairs'],
        });
      }
      await _openProfiles(tester, repository, inModule: true, textScale: scale);
      final action =
          find.widgetWithText(OutlinedButton, 'Add Another Job Profile');
      final original = tester.getRect(action);
      final nav = tester.getRect(find.byType(NavigationBar));
      expect(nav.top - original.bottom, inInclusiveRange(0, 16));
      expect(action.hitTestable(), findsOneWidget);
      final list = find.byType(ListView);
      await tester.drag(list, Offset(0, -size.height / 2));
      await tester.pumpAndSettle();
      expect(tester.getRect(action), original);
      final last = _profileCard('Plumber');
      final edit = find.descendant(of: last, matching: find.text('Edit'));
      final remove = find.descendant(of: last, matching: find.text('Delete'));
      await tester.scrollUntilVisible(remove, 300,
          scrollable: find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first);
      await tester.pumpAndSettle();
      expect(tester.getRect(action), original);
      expect(tester.getRect(find.byType(NavigationBar)), nav);
      for (final target in [edit, remove]) {
        expect(tester.getRect(target).bottom, lessThan(original.top));
        expect(target.hitTestable(), findsOneWidget);
      }
      if (scale == 1) {
        await tester.tap(remove);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
            find.descendant(
                of: find.byType(AlertDialog),
                matching: find.textContaining('Plumber')),
            findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(edit);
        await tester.pumpAndSettle();
        final wizard = tester
            .widget<SeekerProfileWizard>(find.byType(SeekerProfileWizard));
        expect(wizard.existing?['id'], 'Plumber');
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final used in [0, 1, 2]) {
    testWidgets('create opens the existing wizard with $used free slots used',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = ProfileMatchingRepository();
      repository.profiles.length = used;
      await _openProfiles(tester, repository, inModule: true);
      final wizard = find.byType(SeekerProfileWizard);
      if (used == 0) {
        // A first-time user can dismiss the initial setup and reopen it.
        Navigator.of(tester.element(wizard)).pop();
        await tester.pumpAndSettle();
      }
      final create = find.text('Create Profile');
      final add = find.text('Add Another Job Profile');
      expect(create, used == 0 ? findsOneWidget : findsNothing);
      expect(add, used == 0 ? findsNothing : findsOneWidget);
      await tester.tap(used == 0 ? create : add);
      await tester.pumpAndSettle();
      final form = tester.widget<SeekerProfileWizard>(wizard);
      expect(form.existing, isNull);
      expect(form.freeSlotsLeft, 2 - used);
    });
  }

  testWidgets(
      'only profile switches control alerts on a formerly paused account',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = ProfileMatchingRepository();
    for (final profile in repository.profiles) {
      profile['matchingPaused'] = true;
    }
    final talent = ProfileTalentRepository(status: 'PAUSED');
    await _openProfiles(tester, repository, talent: talent);

    expect(find.textContaining(RegExp('open to work', caseSensitive: false)),
        findsNothing);
    expect(find.byType(Switch), findsNWidgets(2));
    expect(find.text('2/2 Free'), findsOneWidget);
    expect(find.text('Receive matching job notifications for this profile'),
        findsNWidgets(2));
    for (final id in ['developer', 'teacher']) {
      final card = _availability(id);
      expect(
          find.descendant(of: card, matching: find.text('Available for Work')),
          findsOneWidget);
      expect(tester.widget<SwitchListTile>(card).value, isFalse);
    }

    await tester.tap(_availability('teacher'));
    await tester.pumpAndSettle();
    expect(repository.updates, ['teacher']);
    expect(repository.payloads.single, {'matchingPaused': false});
    expect(talent.globalWrites, 0);
    expect(
        tester.widget<SwitchListTile>(_availability('teacher')).value, isTrue);
    expect(tester.widget<SwitchListTile>(_availability('developer')).value,
        isFalse);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Paused'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _openProfiles(tester, repository, talent: talent);
    expect(
        tester.widget<SwitchListTile>(_availability('teacher')).value, isTrue);
    expect(tester.widget<SwitchListTile>(_availability('developer')).value,
        isFalse);
    expect(talent.globalWrites, 0);
  });

  testWidgets('a narrow profile card keeps the switch inside the card',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 820));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = ProfileMatchingRepository();
    repository.profiles.removeLast();
    repository.profiles.first.addAll({
      'preferredLocation': 'Kollam, Kerala',
      'employmentType': 'FT',
      'expectedSalary': 20000,
      'expectedSalaryPeriod': 'PER_JOB',
      'skills': ['Test automation', 'Mobile app development'],
    });
    await _openProfiles(tester, repository);

    expect(find.text('Kollam, Kerala'), findsOneWidget);
    expect(find.textContaining('₹20,000 per job'), findsOneWidget);
    expect(find.text('Mobile app development'), findsNothing);
    expect(find.text('Profile Strength'), findsNothing);
    expect(find.text('View Details'), findsOneWidget);
    final card = tester.getRect(
        find.ancestor(of: find.byType(Switch), matching: find.byType(Card)));
    final toggle = tester.getRect(find.byType(Switch));
    expect(card.contains(toggle.center), isTrue);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(repository.updates, ['developer']);
    expect(repository.profiles.single['matchingPaused'], isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expired access affects only the profile requiring that plan',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = ProfileMatchingRepository();
    repository.profiles.first['requiresCareerPlan'] = true;
    repository.profiles.last['isPaid'] = true;
    await _openProfiles(tester, repository);
    final expired = tester.widget<SwitchListTile>(_availability('developer'));
    final paid = tester.widget<SwitchListTile>(_availability('teacher'));
    expect(expired.onChanged, isNull);
    expect(expired.value, isFalse);
    expect(find.text('Expired'), findsOneWidget);
    expect(paid.value, isTrue);
    expect(paid.onChanged, isNotNull);
    expect(repository.updates, isEmpty);
  });

  testWidgets('completing matching details unlocks each saved switch state',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = ProfileMatchingRepository()
      ..matchingDetailsReady = false;
    repository.profiles.first['matchingPaused'] = true;
    await _openProfiles(tester, repository);

    SwitchListTile tile(String id) =>
        tester.widget<SwitchListTile>(_availability(id));
    expect(find.text('Complete now'), findsOneWidget);
    expect(tile('teacher').value, isFalse);
    expect(tile('teacher').onChanged, isNull);

    await tester.tap(find.text('Complete now'));
    await tester.pumpAndSettle();
    final checkboxes = find.byType(CheckboxListTile);
    for (var i = 0; i < 2; i++) {
      await tester.tap(checkboxes.at(i));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Complete now'), findsNothing);
    expect(find.text('Edit my details'), findsOneWidget);
    expect(tile('developer').value, isFalse);
    expect(tile('teacher').value, isTrue);
    expect(tile('teacher').onChanged, isNotNull);
    expect(repository.updates, isEmpty);
  });

  testWidgets('profile switches persist independently and disable during save',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = ProfileMatchingRepository();
    SwitchListTile tile(String id) =>
        tester.widget<SwitchListTile>(_availability(id));
    await _openProfiles(tester, repository);
    repository.pending = Completer<void>();
    tile('developer').onChanged!(false);
    await tester.pump();
    expect(tile('developer').onChanged, isNull);
    expect(tile('teacher').onChanged, isNotNull);
    repository.pending!.complete();
    await tester.pumpAndSettle();
    expect(tile('developer').value, isFalse);
    expect(tile('teacher').value, isTrue);
    expect(repository.updates, ['developer']);
    expect(repository.payloads.single, {'matchingPaused': true});
    await tester.pumpWidget(const SizedBox.shrink());
    await _openProfiles(tester, repository);
    expect(tile('developer').value, isFalse);
    expect(tile('teacher').value, isTrue);
    repository.pending = null;
    tile('developer').onChanged!(true);
    await tester.pumpAndSettle();
    expect(tile('developer').value, isTrue);
    expect(tile('teacher').value, isTrue);
    repository.pending = Completer<void>();
    tile('developer').onChanged!(false);
    await tester.pump();
    repository.pending!.completeError(Exception('Save failed'));
    await tester.pumpAndSettle();
    expect(tile('developer').value, isTrue);
    expect(tile('developer').onChanged, isNotNull);
    expect(tile('teacher').value, isTrue);
    expect(repository.profiles.first['matchingPaused'], isFalse);
  });
}
