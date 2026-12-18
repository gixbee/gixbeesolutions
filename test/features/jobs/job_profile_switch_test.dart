import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/hiring_catalog.dart';
import 'package:gixbee/features/jobs/job_types_screen.dart';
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
  Future<Map<String, dynamic>> getProfile() async => {'profileStatus': status};

  @override
  Future<Map<String, dynamic>> updateProfile(Map<String, dynamic> data) async {
    globalWrites++;
    return data;
  }
}

Finder _availability(String id) =>
    find.byKey(ValueKey('job-profile-switch-$id'));

Future<void> _openProfiles(
  WidgetTester tester,
  ProfileMatchingRepository repository, {
  ProfileTalentRepository? talent,
}) async {
  await tester.pumpWidget(ProviderScope(overrides: [
    matchingRepositoryProvider.overrideWithValue(repository),
    talentRepositoryProvider
        .overrideWithValue(talent ?? ProfileTalentRepository()),
    hiringCatalogProvider.overrideWith((ref) async => HiringCatalog.fallback),
  ], child: const MaterialApp(home: Scaffold(body: JobTypesScreen()))));
  await tester.pumpAndSettle();
}

void main() {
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
    expect(find.text('2/2 Profiles Used'), findsOneWidget);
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
    expect(find.text('Mobile app development'), findsOneWidget);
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
