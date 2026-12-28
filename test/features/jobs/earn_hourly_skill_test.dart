import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/pro_skill_provider.dart';
import 'package:gixbee/features/jobs/pro_skill_taxonomy.dart';
import 'package:gixbee/features/jobs/register_pro_screen.dart';
import 'package:gixbee/features/worker/go_live_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/shared/models/user.dart';
import 'package:gixbee/theme.dart';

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

Future<RecordingJourneyTracker> _openEditor(WidgetTester tester, Dio dio,
    {bool edit = true}) async {
  final journey = RecordingJourneyTracker();
  await tester.pumpWidget(ProviderScope(
    retry: (_, __) => null,
    overrides: [
      dioProvider.overrideWithValue(dio),
      journeyTrackerProvider.overrideWithValue(journey),
      currentUserProvider.overrideWith((_) async => User(
          id: 'worker',
          phone: '',
          name: 'Account name',
          hasWorkerProfile: true)),
    ],
    child: MaterialApp(
        theme: ThemeData(extensions: const [GxColors.light]),
        home: Builder(
            builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => RegisterProScreen(editJobs: edit),
                        )),
                    child: const Text('Edit'),
                  ),
                ))),
  ));
  await tester.tap(find.text('Edit'));
  await tester.pumpAndSettle();
  return journey;
}

class _Files extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      FilePickerResult([
        PlatformFile(
            name: 'proof.pdf',
            size: 4,
            bytes: Uint8List.fromList([37, 80, 68, 70])),
      ]);
}

void _screen(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label).last;
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

const _profile = {
  'fullName': 'Test Professional',
  'location': 'Kochi, Kerala',
  'bio': 'Certified — local, experienced',
};

Dio _approvedEditorApi(Object? Function(RequestOptions) write,
        {String? revision = 'r1', String status = 'APPROVED'}) =>
    _api((request) {
      if (request.method != 'GET') return write(request);
      if (request.path == '/talent/pro-registration') {
        return {
          ..._profile,
          'revision': revision,
          if (revision == null) 'location': null,
          'submitted': revision != null,
          'professionalStatus': 'VERIFIED',
          'professionalSkills': [
            {
              'id': 'job-one',
              'name': 'Baker',
              'status': status,
              'hourlyRate': 200,
              'subSkillIds': ['bread'],
              'documentIds': ['proof-one'],
            },
          ],
        };
      }
      if (request.path == '/master-entries') {
        if (request.queryParameters['type'] == 'PRO_TRADE') {
          return [
            {'id': 'trade', 'type': 'PRO_TRADE', 'label': 'Baker'}
          ];
        }
        return [_skill('bread', 'Bread'), _skill('cake', 'Cakes')];
      }
      return {};
    });

Future<void> _setRate(WidgetTester tester, double rate) async {
  tester.widget<Slider>(find.byType(Slider)).onChanged!(rate);
  await tester.pumpAndSettle();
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
    testWidgets('General job rechecks mappings at submission ($change)',
        (tester) async {
      Map? submitted;
      var updated = false;
      final dio = _api((request) {
        if (request.method == 'POST') {
          expect(request.path, '/talent/pro-registration');
          submitted = request.data;
          return {'professionalStatus': 'PENDING', 'submitted': true};
        }
        if (request.path == '/talent/pro-registration') {
          return {
            ..._profile,
            'submitted': true,
            'bio': '',
            'aadhaarVerified': true,
            'professionalSkills': [
              {
                'name': 'Baker',
                'subSkillIds': [],
                'hourlyRate': 225,
                'bio': 'Older job description',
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
      await _tap(tester, 'Edit');
      expect(
          tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
          isTrue);
      await _tap(tester, 'Save Job');
      await _tap(tester, 'Continue');
      updated = true;
      await _tap(tester, 'Verify & Continue');
      final submits =
          journey.calls.where((e) => e.event == 'registration_submitted');
      if (change == 'offline' || change == 'unchanged') {
        expect(submits.single.failed, change == 'offline');
      } else {
        expect(submits, isEmpty);
      }
      if (change != 'unchanged') {
        expect(submitted, isNull);
        if (change == 'remapped') expect(find.text('Bread'), findsOneWidget);
        if (change == 'retired') {
          expect(find.text('Your Jobs & Rates'), findsOneWidget);
        }
      } else {
        expect(submitted!['bio'], isEmpty);
        expect(submitted!['professionalSkills'].single['subSkillIds'], isEmpty);
        expect(find.text('Pending Review'), findsOneWidget);
      }
    });
  }

  testWidgets(
      'a pending applicant can retry a requested document without replacing the application',
      (tester) async {
    _screen(tester, const Size(360, 720));
    FilePicker.platform = _Files();
    var uploads = 0;
    var resubmissions = 0;
    final dio = _api((request) {
      if (request.path == '/talent/pro-registration') {
        expect(request.method, 'GET');
        return {
          ..._profile,
          'revision': 'r1',
          'submitted': true,
          'professionalStatus': 'PENDING',
          'professionalSkills': [
            {
              'name': 'Baker',
              'id': 'b',
              'status': resubmissions == 0 ? 'DOCUMENTS_REQUIRED' : 'PENDING',
              if (resubmissions == 0)
                'reviewNote': 'Please attach your course certificate.',
              'subSkillIds': ['bread'],
              'hourlyRate': 210,
              'documentIds': ['old-file'],
            },
            {
              'name': 'Plumber',
              'id': 'p',
              'status': 'PENDING',
              'hourlyRate': 320
            },
          ],
        };
      }
      if (request.path == '/master-entries') {
        if (request.queryParameters['type'] == 'PRO_TRADE') {
          return [
            {'id': 'bakery', 'type': 'PRO_TRADE', 'label': 'Baker'}
          ];
        }
        expect(request.queryParameters['category'], 'Baker');
        return [_skill('bread', 'Bread')];
      }
      if (request.path == '/talent/pro-documents') {
        uploads++;
        return uploads == 1 ? null : {'id': 'new-file'};
      }
      expect(request.path, '/talent/pro-registration/jobs/b/resubmit');
      expect(request.data, {
        'name': 'Baker',
        'hourlyRate': 210,
        'subSkillIds': ['bread'],
        'documentIds': ['old-file', 'new-file'],
        'revision': 'r1',
      });
      resubmissions++;
      return {
        'professionalStatus': 'PENDING',
        'revision': 'r2',
        'submitted': true
      };
    });
    await _openEditor(tester, dio, edit: false);
    expect(find.text('Pending Review'), findsOneWidget);
    expect(find.text('Please attach your course certificate.'), findsOneWidget);
    await _tap(tester, 'Edit & Resubmit Documents');
    expect(find.text('Plumber'), findsNothing);
    await _tap(tester, 'Resubmit Documents');
    expect(resubmissions, 0);
    await tester.pump(const Duration(seconds: 5));
    await _tap(tester, 'Upload File');
    expect(uploads, 1);
    expect(find.text('Saved document 1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await _tap(tester, 'Upload File');
    await _tap(tester, 'Resubmit Documents');
    expect(resubmissions, 1);
    expect(find.text('Pending Review'), findsOneWidget);
    expect(find.text('Verification in Progress'), findsNWidgets(2));
    expect(find.text('Go Live'), findsNothing);
  });

  testWidgets('pending review unlocks Go Live only after approval on refresh',
      (tester) async {
    _screen(tester, const Size(320, 480));
    var approved = false;
    var dashboardLoads = 0;
    final dio = _api((request) {
      if (request.path == '/talent/pro-registration') {
        return {
          ..._profile,
          'submitted': true,
          'professionalStatus': approved ? 'VERIFIED' : 'PENDING',
        };
      }
      if (request.path == '/workers/me/dashboard') dashboardLoads++;
      if (request.path.startsWith('/bookings')) return [];
      return <String, dynamic>{
        'isActive': false,
        'verificationStatus': 'VERIFIED',
        'accountApproved': true,
        'skills': ['Baker'],
        'languages': ['Malayalam'],
        'jobCredits': 1,
      };
    });
    await _openEditor(tester, dio, edit: false);
    expect(find.text('Pending Review'), findsOneWidget);
    expect(dashboardLoads, 0);
    approved = true;
    await _tap(tester, 'Refresh status');
    expect(find.byType(GoLiveScreen), findsOneWidget);
    expect(find.text('Profile approved'), findsOneWidget);
    expect(find.text('Test Professional'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    expect(dashboardLoads, 1);
    final toggle = tester
        .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Go Live'));
    expect(toggle.value, isFalse);
    expect(toggle.onChanged, isNotNull);
  });

  testWidgets('retry loads rejection advice and reopens the saved application',
      (tester) async {
    _screen(tester, const Size(1280, 760));
    var failed = true;
    final dio = _api((request) {
      if (failed) return null;
      return {
        ..._profile,
        'submitted': true,
        'professionalStatus': 'REJECTED',
        'rejectionReason': 'Upload a clearer ID.',
      };
    });
    await _openEditor(tester, dio, edit: false);
    failed = false;
    await _tap(tester, 'Retry');
    expect(find.text('Upload a clearer ID.'), findsOneWidget);
    expect(find.text('Go Live'), findsNothing);
    await _tap(tester, 'Update application');
    expect(find.text(_profile['fullName']!), findsOneWidget);
    expect(find.text(_profile['bio']!), findsOneWidget);
    expect(find.text(_profile['location']!), findsOneWidget);
  });

  testWidgets('name and location stay required with a blank About You field',
      (tester) async {
    final dio = _api((_) => {'fullName': '', 'location': ''});
    await _openEditor(tester, dio, edit: false);
    await _tap(tester, 'Register as Pro');
    await tester.enterText(find.byType(TextField).last, '   ');
    await _tap(tester, 'Continue');
    expect(find.text('Enter your full name.'), findsOneWidget);
    expect(find.text('Select a location.'), findsOneWidget);
    expect(find.text('Add a short introduction.'), findsNothing);
    expect(
        tester
            .widget<TextField>(find.byType(TextField).last)
            .decoration
            ?.errorText,
        isNull);
  });

  testWidgets(
      'a new application with a blank bio submits two jobs and enters review',
      (tester) async {
    _screen(tester, const Size(390, 820));
    FilePicker.platform = _Files();
    final uploads = <String>[];
    Map? posted;
    final dio = _api((request) {
      if (request.path == '/talent/pro-documents') {
        expect((request.data as FormData).files.single.key, 'file');
        uploads.add('doc-${uploads.length}');
        return {'id': uploads.last};
      }
      if (request.path == '/talent/pro-registration') {
        if (request.method == 'POST') {
          posted = request.data;
          return {'professionalStatus': 'PENDING', 'submitted': true};
        }
        return {..._profile, 'bio': '', 'submitted': false};
      }
      if (request.path == '/master-entries') {
        if (request.queryParameters['type'] == 'PRO_TRADE') {
          return [
            {'id': 'trade1', 'type': 'PRO_TRADE', 'label': 'Baker'},
            {'id': 'trade2', 'type': 'PRO_TRADE', 'label': 'Plumber'},
          ];
        }
        return request.queryParameters['category'] == 'Baker'
            ? [_skill('bread', 'Bread'), _skill('cake', 'Cakes')]
            : [_skill('leaks', 'Leak repairs', trade: 'Plumber')];
      }
      return {};
    });
    final tracker = await _openEditor(tester, dio, edit: false);
    await _tap(tester, 'Register as Pro');
    expect(
        find.text('About You (optional)', findRichText: true), findsOneWidget);
    await _tap(tester, 'Continue');
    await _tap(tester, 'Baker');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Bread');
    await _tap(tester, 'Cakes');
    await _tap(tester, 'Upload File');
    await _tap(tester, 'Save Job');
    await _tap(tester, 'Add Job');
    await _tap(tester, 'Plumber');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Leak repairs');
    tester.widget<Slider>(find.byType(Slider)).onChanged!(345);
    await tester.pumpAndSettle();
    await _tap(tester, 'Save Job');
    expect(find.text('Selected Jobs (2)'), findsOneWidget);
    await _tap(tester, 'Continue');
    await _tap(tester, 'Verify & Continue');
    expect(posted, isNull);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await _tap(tester, 'Upload masked Aadhaar');
    await _tap(tester, 'ID Proof Verification');
    await _tap(tester, 'Government ID');
    await _tap(tester, 'Driving Licence');
    expect(find.text('Upload ID proof'), findsOneWidget);
    await _tap(tester, 'Upload ID proof');
    await _tap(tester, 'Verify & Continue');
    expect(find.text('Pending Review'), findsOneWidget);
    expect(find.text('Go Live'), findsNothing);
    expect(posted!['identityType'], 'DRIVING_LICENCE');
    expect(posted!['identityDocumentId'], 'doc-2');
    expect(posted!['bio'], isEmpty);
    expect(posted!['professionalSkills'], [
      {
        'name': 'Baker',
        'hourlyRate': 200,
        'subSkillIds': ['bread', 'cake'],
        'documentIds': ['doc-0']
      },
      {
        'name': 'Plumber',
        'hourlyRate': 345,
        'subSkillIds': ['leaks'],
        'documentIds': []
      },
    ]);
    expect(
        tracker.calls
            .where((e) => e.event == 'skill_added')
            .map((e) => e.selection),
        ['bread', 'cake', 'leaks']);
  });

  testWidgets('approved rate updates immediately and uses the new revision',
      (tester) async {
    _screen(tester, const Size(360, 720));
    final writes = <RequestOptions>[];
    await _openEditor(tester, _approvedEditorApi((request) {
      writes.add(request);
      return {
        'id': 'job-one',
        'hourlyRate': request.data['hourlyRate'],
        'status': 'APPROVED',
        'revision': 'r${writes.length + 1}',
      };
    }));
    for (final price in [279, 174]) {
      await _tap(tester, 'Edit');
      expect(find.text('Save Job'), findsNothing);
      await _setRate(tester, price.toDouble());
      await _tap(tester, 'Update Job');
      expect(writes.last.method, 'PATCH');
      expect(writes.last.path, '/talent/pro-registration/jobs/job-one/rate');
      expect(writes.last.data,
          {'revision': 'r${writes.length}', 'hourlyRate': price});
      expect(find.text('Job details updated successfully.'), findsOneWidget);
      expect(find.text('₹$price / hour'), findsOneWidget);
      expect(find.text('Verify & Continue'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    }
    await _tap(tester, 'Done');
    expect(find.byType(RegisterProScreen), findsNothing);
    expect(writes, hasLength(2));
  });

  testWidgets('an immediate rate update keeps other unsaved profile edits',
      (tester) async {
    var updates = 0;
    await _openEditor(tester, _approvedEditorApi((request) {
      expect(request.method, 'PATCH');
      expect(request.data, {'hourlyRate': 179, 'revision': 'r1'});
      updates++;
      return {
        'id': 'job-one',
        'status': 'APPROVED',
        'hourlyRate': 179,
        'revision': 'r2',
      };
    }));
    await _tap(tester, 'Back');
    await tester.enterText(find.byType(TextField).first, 'Updated worker');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Edit');
    await _setRate(tester, 179);
    await _tap(tester, 'Update Job');
    expect(updates, 1);
    expect(find.text('Done'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await _tap(tester, 'Continue');
    expect(find.text('Verify & Continue'), findsOneWidget);
    await _tap(tester, 'Back');
    await _tap(tester, 'Back');
    expect(find.text('Updated worker'), findsOneWidget);
  });

  testWidgets('failed rate update retains the draft, including legacy jobs',
      (tester) async {
    var attempts = 0;
    await _openEditor(
        tester,
        _approvedEditorApi((request) {
          expect(request.method, 'PATCH');
          expect(request.data, {'revision': null, 'hourlyRate': 500});
          if (++attempts == 1) return null;
          return {
            'id': 'job-one',
            'hourlyRate': 500,
            'status': 'APPROVED',
            'revision': null
          };
        }, revision: null));
    await _tap(tester, 'Edit');
    await _setRate(tester, 500);
    await _tap(tester, 'Update Job');
    expect(find.text('Job details updated successfully.'), findsNothing);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 500);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await _tap(tester, 'Update Job');
    expect(find.text('₹500 / hour'), findsOneWidget);
    expect(find.text('Job details updated successfully.'), findsOneWidget);
    expect(attempts, 2);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  for (final change in ['skills', 'documents']) {
    testWidgets(
        'a staged $change change still needs verification with a new rate',
        (tester) async {
      await _openEditor(tester, _approvedEditorApi((request) {
        fail('Unexpected immediate write: ${request.path}');
      }));
      await _tap(tester, 'Edit');
      if (change == 'skills') {
        await _tap(tester, 'Cakes');
      } else {
        final remove = find.byTooltip('Remove Saved document 1');
        await tester.ensureVisible(remove);
        await tester.tap(remove);
        await tester.pumpAndSettle();
      }
      await _tap(tester, 'Update Job');
      await _tap(tester, 'Edit');
      await _setRate(tester, 250);
      await _tap(tester, 'Update Job');
      expect(find.text('Done'), findsNothing);
      await _tap(tester, 'Continue');
      expect(find.text('Verify & Continue'), findsOneWidget);
    });
  }

  testWidgets('an unapproved job on a verified profile keeps Save Job',
      (tester) async {
    await _openEditor(
        tester,
        _approvedEditorApi((request) {
          fail('Unexpected write for a pending job');
        }, status: 'PENDING'));
    await _tap(tester, 'Edit');
    await _setRate(tester, 100);
    await _tap(tester, 'Save Job');
    await _tap(tester, 'Continue');
    expect(find.text('Verify & Continue'), findsOneWidget);
  });

  testWidgets(
      'editing preserves mapped skills, job files and the selected ID proof',
      (tester) async {
    Map? posted;
    final dio = _api((request) {
      if (request.method == 'POST') {
        expect(request.path, '/talent/pro-registration');
        posted = request.data;
        return {'professionalStatus': 'PENDING', 'submitted': true};
      }
      if (request.path == '/talent/pro-registration') {
        return {
          ..._profile,
          'submitted': true,
          'professionalStatus': 'VERIFIED',
          'identityType': 'VOTER_ID',
          'identityDocumentId': 'id-one',
          'professionalSkills': [
            {
              'name': 'Baker',
              'subSkillIds': ['bread', 'retired'],
              'hourlyRate': 225,
              'documentIds': ['proof-one']
            },
          ],
        };
      }
      if (request.path == '/master-entries') {
        if (request.queryParameters['type'] == 'PRO_TRADE') {
          return [
            {'id': 'trade', 'type': 'PRO_TRADE', 'label': 'Baker'}
          ];
        }
        return [
          _skill('bread', 'Bread, buns'),
          _skill('cake', 'Cakes'),
          _skill('retired', 'Old choice', active: false)
        ];
      }
      return {};
    });
    await _openEditor(tester, dio);
    await _tap(tester, 'Edit');
    expect(find.text('Old choice'), findsNothing);
    expect(find.text('Saved document 1'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 225);
    await _tap(tester, 'Cakes');
    await _tap(tester, 'Save Job');
    await _tap(tester, 'Continue');
    expect(find.text('Voter ID'), findsOneWidget);
    await _tap(tester, 'Verify & Continue');
    expect(posted!['identityDocumentId'], 'id-one');
    expect(posted!['bio'], _profile['bio']);
    expect(posted!['professionalSkills'].single, {
      'name': 'Baker',
      'subSkillIds': ['bread', 'cake'],
      'hourlyRate': 225,
      'documentIds': ['proof-one'],
    });
  });
}
