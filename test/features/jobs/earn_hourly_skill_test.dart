import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/pro_skill_provider.dart';
import 'package:gixbee/features/jobs/pro_skill_taxonomy.dart';
import 'package:gixbee/features/jobs/register_pro_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';

import '../../recording_journey_tracker.dart';

Dio _api(Object? Function(RequestOptions) reply) {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    final data = reply(request);
    if (data == null) {
      handler.reject(DioException(
          requestOptions: request, type: DioExceptionType.connectionError));
    } else {
      handler.resolve(Response(requestOptions: request, data: data));
    }
  }));
  return dio;
}

Map<String, dynamic> _skill(
  String id,
  String label, {
  String trade = 'Baker',
  String? description,
  bool active = true,
}) =>
    {
      'id': id,
      'type': 'PRO_SUB_SKILL',
      'label': label,
      'value': description ?? label,
      'category': trade,
      'isActive': active,
    };

Future<RecordingJourneyTracker> _openEditor(
    WidgetTester tester, Dio dio) async {
  final journey = RecordingJourneyTracker();
  await tester.pumpWidget(ProviderScope(
    retry: (_, __) => null,
    overrides: [
      dioProvider.overrideWithValue(dio),
      journeyTrackerProvider.overrideWithValue(journey),
      currentUserProvider.overrideWith((_) async => null),
    ],
    child: MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const RegisterProScreen(
                            initialStep: 1,
                            isEditingSkills: true,
                          ),
                        )),
                    child: const Text('Edit'),
                  ),
                ))),
  ));
  await tester.tap(find.text('Edit'));
  await tester.pumpAndSettle();
  return journey;
}

void main() {
  test('catalogue scopes active skills by trade and caps unique choices at six',
      () async {
    final dio = _api((request) {
      expect(request.queryParameters, {
        'type': 'PRO_SUB_SKILL',
        'category': 'Baker',
        'isActive': 'true',
      });
      return [
        _skill('other', 'Other'),
        _skill('foreign', 'Kitchen', trade: 'Cleaner'),
        _skill('retired', 'Cookies', active: false),
        _skill('cookies', 'Cookies', description: 'Fresh to order'),
        _skill('duplicate', ' cookies '),
        for (var i = 1; i <= 7; i++) _skill('s$i', 'Skill $i'),
      ];
    });
    final container = ProviderContainer.test(overrides: [
      dioProvider.overrideWithValue(dio),
    ]);
    final skills = await container.read(subSkillsProvider('Baker').future);
    expect(skills.map((s) => s.id), ['cookies', 's1', 's2', 's3', 's4', 's5']);
    expect(skills.first.description, 'Fresh to order');
    expect(skills.last.description, isEmpty);
  });

  test('legacy bios restore exact matches and never replace a retired ID', () {
    const options = [ProSkill('1', 'Fan', ''), ProSkill('2', 'Light', '')];
    final legacy = restoreProSkills({'bio': 'Local — Fan, Spotlight'}, options);
    expect(legacy.bio, 'Local');
    expect(legacy.skills.single.id, '1');
    final mapped = restoreProSkills({
      'bio': 'Local — Fan, Light',
      'subSkillIds': ['old'],
    }, options);
    expect(mapped.skills, isEmpty);
    expect(mapped.bio, 'Local — Fan, Light');
  });

  test(
      'nearby skill filters are sent together and never fall back to all workers',
      () async {
    final calls = <RequestOptions>[];
    final repo = WorkerRepository(_api((request) {
      calls.add(request);
      return null;
    }));
    await expectLater(
        repo.getNearbyWorkers(
          lat: 10,
          lng: 76,
          skill: 'Cleaner',
          subSkillIds: ['a', 'b'],
        ),
        throwsA(isA<DioException>()));
    expect(calls.single.queryParameters['subSkillIds'], 'a,b');
    expect(calls.single.queryParameters['skill'], 'Cleaner');
  });

  for (final change in ['unchanged', 'remapped', 'retired', 'offline']) {
    testWidgets('Empty trade checks the catalogue before saving ($change)',
        (tester) async {
      final posts = <String, dynamic>{};
      var updated = false;
      final dio = _api((request) {
        if (request.method == 'POST') {
          posts[request.path] = request.data;
          return <String, dynamic>{};
        }
        if (request.path == '/talent/profile') {
          return {
            'professionalSkills': [
              {
                'id': 'pro',
                'name': 'Baker',
                'subSkillIds': [],
                'hourlyRate': 225
              },
            ],
          };
        }
        if (request.path == '/master-entries') {
          if (request.queryParameters['type'] == 'PRO_TRADE') {
            if (updated && change == 'retired') return [];
            if (updated && change == 'offline') return null;
            return [
              {'id': 'trade', 'type': 'PRO_TRADE', 'label': 'Baker'}
            ];
          }
          return [
            if (updated && change == 'remapped') _skill('bread', 'Bread')
          ];
        }
        return <String, dynamic>{};
      });
      final journey = await _openEditor(tester, dio);
      expect(find.text('General requests only'), findsOneWidget);
      expect(
          tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
          isTrue);
      updated = true;
      await tester.tap(find.text('Save & Return'));
      await tester.pumpAndSettle();
      final submits =
          journey.calls.where((e) => e.event == 'registration_submitted');
      if (change == 'offline' || change == 'unchanged') {
        expect(submits.single.failed, change == 'offline');
      } else {
        expect(submits, isEmpty);
      }
      if (change != 'unchanged') {
        expect(posts, isEmpty);
        if (change == 'remapped') expect(find.text('Bread'), findsOneWidget);
        if (change == 'retired') expect(find.text('Baker'), findsNothing);
      } else {
        expect(posts['/talent/skills']['subSkillIds'], isEmpty);
      }
    });
  }

  testWidgets(
      'Earn Hourly restores mapped IDs and posts separate skills, rate and bio',
      (tester) async {
    const bio = 'Certified — local, experienced';
    final posts = <String, dynamic>{};
    final dio = _api((request) {
      if (request.method == 'POST') {
        posts[request.path] = request.data;
        return <String, dynamic>{};
      }
      if (request.path == '/talent/profile') {
        return {
          'professionalSkills': [
            {
              'id': 'pro',
              'name': 'Baker',
              'subSkillIds': ['bread', 'retired'],
              'hourlyRate': 225,
              'bio': bio,
            },
          ],
        };
      }
      if (request.path == '/master-entries') {
        if (request.queryParameters['type'] == 'PRO_TRADE') {
          return [
            {'id': 'trade', 'type': 'PRO_TRADE', 'label': 'Baker'},
          ];
        }
        return [
          _skill('bread', 'Bread, buns', description: 'Fresh daily'),
          _skill('cake', 'Cakes'),
          _skill('retired', 'Old choice', active: false),
        ];
      }
      return <String, dynamic>{};
    });
    final journey = await _openEditor(tester, dio);
    expect(journey.calls.single.event, 'registration_viewed');
    expect(find.text('Baker: Bread, buns'), findsOneWidget);
    expect(find.text('Fresh daily'), findsOneWidget);
    expect(find.text('Old choice'), findsNothing);
    final cake = find.byKey(const ValueKey('cake'));
    await tester.ensureVisible(cake);
    await tester.pumpAndSettle();
    await tester.tap(cake);
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '22');
    await tester.enterText(find.byType(TextField), '225');
    await tester.pump();
    await tester.tap(find.text('Save & Return'));
    await tester.pumpAndSettle();
    expect(journey.calls.every((e) => e.module == 'earn_hourly' && !e.failed),
        isTrue);
    expect(journey.calls.map((e) => e.event), [
      'registration_viewed',
      'skill_added',
      'details_started',
      'registration_submitted',
    ]);
    expect(journey.calls.map((e) => e.selection).whereType<String>(), ['cake']);
    expect(posts['/talent/skills'], {
      'skillName': 'Baker',
      'subSkillIds': ['bread', 'cake'],
      'bio': bio,
      'rate': 225,
      'rateChart': {},
    });
    expect(posts['/workers/register'], {
      'skills': ['Baker'],
      'hourlyRate': 225,
      'bio': bio,
    });
    expect(find.text('Edit'), findsOneWidget);
  });
}
