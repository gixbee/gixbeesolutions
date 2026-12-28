import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:gixbee/features/jobs/register_pro_screen.dart';
import 'package:gixbee/features/worker/go_live_screen.dart';
import 'package:gixbee/features/worker/go_live_services.dart';
import 'package:gixbee/features/worker/worker_instant_eligibility.dart';
import 'package:gixbee/features/worker/worker_live_presence.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/services/location_service.dart';
import 'package:gixbee/services/socket_service.dart';
import 'package:gixbee/shared/models/user.dart';
import 'package:gixbee/theme.dart';

import '../../recording_journey_tracker.dart';

const _restriction = 'This service has been temporarily disabled by Gixbee. '
    'You will be notified once it is re-enabled.';

class _Socket extends SocketService {
  final events = StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get notifications => events.stream;

  void accessChanged(List<String> jobs, {required bool enabled}) => events.add({
        '_event': 'worker_job_access',
        'enabled': enabled,
        'jobs': jobs,
      });
}

class _Location extends Fake implements LocationService {
  @override
  Future<Position?> getCurrentPosition(
          {bool fallbackToLastKnown = false}) async =>
      Position(
        latitude: 8.5,
        longitude: 76.9,
        timestamp: DateTime(2026),
        accuracy: 1,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
}

class _ProofPicker extends FilePicker {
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
            name: 'licence.pdf',
            size: 4,
            bytes: Uint8List.fromList([37, 80, 68, 70])),
      ]);
}

class _Presence implements WorkerLivePresence {
  bool online = false;
  int starts = 0;

  @override
  Future<void> start() async {
    starts++;
    online = true;
  }

  @override
  void stop() => online = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _job(String name, String status, {bool active = false}) =>
    {
      'name': name,
      'id': name.toLowerCase(),
      'status': status,
      'active': active,
      if (status == 'DOCUMENTS_REQUIRED')
        'reviewNote': 'Upload a trade licence.',
      if (status == 'REJECTED') 'reviewNote': 'Invalid identity proof.',
    };

class _Store {
  _Store(this.jobs, {this.online = false, this.disabledSkills});

  final List<Map<String, dynamic>> jobs;
  final List<String>? disabledSkills;
  final changes = <List<String>>[];
  final presence = _Presence();
  bool online;
  bool failNext = false;
  bool dashboardUnavailable = false;
  Completer<void>? delaySave;
  Completer<void>? delayToggle;
  int reads = 0;
  Map? resubmission;

  Map<String, dynamic> get dashboard => {
        'skills': [for (final job in jobs) job['name']],
        'activeSkills': [
          for (final job in jobs)
            if (job['active']) job['name']
        ],
        'serviceJobs': disabledSkills == null
            ? [
                for (final job in jobs) {...job}
              ]
            : null,
        if (disabledSkills != null) 'disabledSkills': disabledSkills,
        'verificationStatus': 'VERIFIED',
        'accountApproved': true,
        'isActive': online,
        'languages': ['English'],
        'jobCredits': 30,
      };

  Dio client() {
    final dio = Dio();
    dio.interceptors
        .add(InterceptorsWrapper(onRequest: (request, handler) async {
      Object payload = dashboard;
      if (request.path == '/workers/me/dashboard') {
        reads++;
        if (dashboardUnavailable) {
          handler.reject(DioException.badResponse(
            statusCode: 503,
            requestOptions: request,
            response: Response(requestOptions: request, statusCode: 503),
          ));
          return;
        }
      }
      if (request.path.startsWith('/bookings')) payload = [];
      if (request.path == '/talent/pro-registration') {
        expect(request.method, 'GET');
        payload = {
          'professionalStatus': 'VERIFIED',
          'fullName': 'Registered Worker',
          'location': 'Kochi',
          'submitted': true,
          'revision': 'revision-1',
          'professionalSkills': [
            for (final job in jobs)
              {
                ...job,
                'hourlyRate': job['hourlyRate'] ?? 200,
                'subSkillIds': ['facial'],
                'documentIds': ['previous-proof'],
              }
          ],
        };
      }
      if (request.path == '/master-entries') {
        if (request.queryParameters['type'] == 'PRO_TRADE') {
          payload = [
            {'id': 'trade', 'type': 'PRO_TRADE', 'label': 'Beautician'},
          ];
        } else {
          expect(request.queryParameters['category'], 'Beautician');
          payload = [
            {
              'id': 'facial',
              'type': 'PRO_SUB_SKILL',
              'label': 'Facial',
              'category': 'Beautician'
            },
          ];
        }
      }
      if (request.path == '/talent/pro-documents') {
        expect((request.data as FormData).files.single.value.filename,
            'licence.pdf');
        payload = {'id': 'licence-id'};
      }
      if (request.path == '/talent/pro-registration/jobs/beautician/rate') {
        expect(request.method, 'PATCH');
        expect(request.data, {'revision': 'revision-1', 'hourlyRate': 279});
        jobs.single['hourlyRate'] = request.data['hourlyRate'];
        payload = {...jobs.single, 'revision': 'revision-2'};
      }
      if (request.path == '/talent/pro-registration/jobs/beautician/resubmit') {
        expect(request.method, 'POST');
        resubmission = request.data;
        jobs.last['hourlyRate'] = request.data['hourlyRate'];
        jobs.last['status'] = 'PENDING';
        payload = {'professionalStatus': 'VERIFIED'};
      }
      if (request.path == '/workers/me/active-skills') {
        expect(request.method, 'PATCH');
        final names = List<String>.from(request.data['skills']);
        changes.add(names);
        if (failNext) {
          failNext = false;
          handler.reject(DioException(requestOptions: request));
          return;
        }
        for (final job in jobs) {
          job['active'] = names.contains(job['name']);
        }
        if (names.isEmpty) online = false;
        payload = {'activeSkills': names, 'isActive': online};
        if (delaySave != null) await delaySave!.future;
      }
      if (request.path == '/workers/live-toggle') {
        expect(request.method, 'POST');
        online = request.data['active'];
        payload = {'isActive': online, 'message': 'Live toggle accepted'};
        if (delayToggle != null) await delayToggle!.future;
      }
      handler.resolve(Response(requestOptions: request, data: payload));
    }));
    return dio;
  }
}

Future<void> _settle(WidgetTester tester) async {
  // The live job feed has a continuously spinning activity indicator.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pump();
}

Future<void> _open(WidgetTester tester, _Store store,
    {Size size = const Size(390, 844), _Socket? socket}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  if (socket != null) addTearDown(socket.events.close);
  FlutterSecureStorage.setMockInitialValues({});
  await tester.pumpWidget(ProviderScope(
    retry: (_, __) => null,
    overrides: [
      dioProvider.overrideWithValue(store.client()),
      locationServiceProvider.overrideWithValue(_Location()),
      if (socket != null) socketServiceProvider.overrideWithValue(socket),
      currentUserProvider.overrideWith((_) async => User(
          id: 'pro',
          phone: '',
          name: 'Registered Worker',
          hasWorkerProfile: true)),
      workerLivePresenceProvider.overrideWithValue(store.presence),
      journeyTrackerProvider.overrideWithValue(RecordingJourneyTracker()),
    ],
    child: MaterialApp(
      theme: ThemeData(extensions: const [GxColors.light]),
      home: const GoLiveScreen(),
    ),
  ));
  await _settle(tester);
}

Future<void> _tap(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await _settle(tester);
  await tester.tap(button);
  await _settle(tester);
}

Finder _service(String id) => find.byKey(ValueKey('activate-$id'));

Finder _serviceRate(String id, int rate) => find.descendant(
      of: find.byKey(ValueKey(id)),
      matching: find.text('₹$rate / hour'),
    );

SwitchListTile _mainSwitch(WidgetTester tester) => tester
    .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Go Live'));

void main() {
  test(
      'modern profiles require an active approved job, legacy keeps all enabled',
      () {
    final legacy = {
      'skills': ['Painter'],
      'activeSkills': [],
      'canAcceptInstantJobs': true,
    };
    expect(GoLiveService.fromDashboard(legacy).single.active, isTrue);
    expect(
        GoLiveService.fromDashboard({...legacy, 'serviceJobs': null})
            .single
            .active,
        isTrue);
    expect(shouldShowAvailabilityControl(legacy), isTrue);
    final mixed = {
      ...legacy,
      'serviceJobs': [
        _job('Painter', 'APPROVED'),
        _job('Driver', 'PENDING', active: true),
      ],
    };
    expect(
        GoLiveService.fromDashboard(mixed).every((job) => !job.active), isTrue);
    expect(shouldShowAvailabilityControl(mixed), isFalse);
  });

  test(
      'legacy effective selections exclude restricted jobs even during a write',
      () {
    final legacy = {
      'serviceJobs': null,
      'skills': ['Driver', 'Carpenter'],
      'disabledSkills': ['Driver'],
      'activeSkills': <String>[],
      'canAcceptInstantJobs': true,
    };
    expect(shouldShowAvailabilityControl(legacy), isFalse);
    expect(
        GoLiveService.fromDashboard(legacy).any((job) => job.active), isFalse);
    expect(
        hasActiveService({...legacy, 'disabledSkills': <String>[]}), isFalse);
    final jobs =
        GoLiveService.fromDashboard(legacy, selected: {'Driver', 'Carpenter'});
    expect(jobs.singleWhere((job) => job.active).name, 'Carpenter');
    expect(
        shouldShowAvailabilityControl({
          ...legacy,
          'activeSkills': ['Carpenter']
        }),
        isTrue);
  });

  test('a restriction overrides stale active flags and optimistic selections',
      () {
    final dashboard = {
      'serviceJobs': [
        {..._job('Driver', 'APPROVED', active: true), 'enabled': true},
        {..._job('Carpenter', 'APPROVED', active: true), 'enabled': false},
        _job('Electrician', 'PENDING', active: true),
      ],
      'disabledSkills': ['  dRiVeR '],
      'activeSkills': ['Carpenter', 'Driver'],
      'isActive': true,
      'canAcceptInstantJobs': true,
    };
    final jobs = GoLiveService.fromDashboard(dashboard,
        selected: {'Carpenter', 'Driver', 'Electrician'});
    expect(jobs.every((job) => !job.canActivate && !job.active), isTrue);
    expect(isWorkerLive(dashboard), isFalse);
    expect(shouldShowAvailabilityControl(dashboard), isFalse);
  });

  testWidgets(
      'editing an hourly rate returns to Go Live with the service still active',
      (tester) async {
    final store = _Store([
      {..._job('Beautician', 'APPROVED', active: true), 'hourlyRate': 200},
    ], online: true);
    await _open(tester, store);
    expect(_serviceRate('beautician', 200), findsOneWidget);
    await _tap(tester, find.text('Add / Edit'));
    await _tap(tester, find.text('Edit'));
    tester.widget<Slider>(find.byType(Slider)).onChanged!(279);
    await _settle(tester);
    await _tap(tester, find.text('Update Job'));
    expect(store.jobs.single['hourlyRate'], 279);
    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);
    await _tap(tester, find.text('Done'));
    await _settle(tester);
    expect(_serviceRate('beautician', 279), findsOneWidget);
    expect(_serviceRate('beautician', 200), findsNothing);
    expect(tester.widget<Switch>(_service('beautician')).value, isTrue);
    expect(_mainSwitch(tester).value, isTrue);
    expect(store.presence.online, isTrue);
    expect(store.changes, isEmpty);
    expect(store.resubmission, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('only approved, unrestricted jobs show their own saved rates',
      (tester) async {
    final store = _Store([
      {..._job('Driver', 'APPROVED'), 'hourlyRate': 179},
      {..._job('Electrician', 'APPROVED', active: true), 'hourlyRate': 200.0},
      {..._job('Security', 'PENDING'), 'hourlyRate': 179},
      {..._job('Cleaner', 'REJECTED'), 'hourlyRate': 210},
      {..._job('Painter', 'DOCUMENTS_REQUIRED'), 'hourlyRate': 230},
      {..._job('Beautician', 'APPROVED'), 'hourlyRate': 250, 'enabled': false},
      _job('Carpenter', 'APPROVED'),
    ]);
    await _open(tester, store, size: const Size(320, 480));

    void expectRates() {
      expect(find.textContaining(' / hour'), findsNWidgets(2));
      expect(_serviceRate('driver', 179), findsOneWidget);
      expect(_serviceRate('electrician', 200), findsOneWidget);
    }

    expectRates();
    expect(find.text(_restriction), findsOneWidget);
    expect(tester.widget<Switch>(_service('driver')).value, isFalse);
    await _tap(tester, _service('driver'));
    expect(tester.widget<Switch>(_service('driver')).value, isTrue);
    await _tap(tester, _service('electrician'));
    expect(tester.widget<Switch>(_service('electrician')).value, isFalse);
    expectRates();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a restricted service stays off while other jobs remain live',
      (tester) async {
    final store = _Store([
      _job('Electrician', 'APPROVED', active: true),
      _job('Driver', 'APPROVED', active: true),
      _job('Carpenter', 'APPROVED', active: true),
      // The admin restriction wins even if stale availability says active.
      {..._job('Beautician', 'APPROVED', active: true), 'enabled': false},
    ], online: true);
    await _open(tester, store, size: const Size(320, 480));
    expect(find.text('Temporarily Disabled'), findsOneWidget);
    expect(find.text(_restriction), findsOneWidget);
    expect(find.text('Disabled'), findsOneWidget);
    final badge = find.ancestor(
      of: find.text('Temporarily Disabled'),
      matching: find.byType(Container),
    );
    final shade =
        (tester.widget<Container>(badge.first).decoration as BoxDecoration)
            .color!;
    expect(shade.r, greaterThan(shade.g));
    expect(
        find.text('You are live for 3 services. '
            'The Beautician service is temporarily disabled by Gixbee.'),
        findsOneWidget);
    final blocked = tester.widget<Switch>(_service('beautician'));
    expect(blocked.value, isFalse);
    expect(blocked.onChanged, isNull);
    await _tap(tester, _service('beautician'));
    expect(store.changes, isEmpty);
    for (final id in ['electrician', 'driver', 'carpenter']) {
      final toggle = tester.widget<Switch>(_service(id));
      expect(toggle.onChanged, isNotNull);
      expect(toggle.value, isTrue);
    }
    await _tap(tester, _service('driver'));
    expect(store.changes.single, ['Electrician', 'Carpenter']);
    expect(find.textContaining('You are live for 2 services.'), findsOneWidget);
    expect(_mainSwitch(tester).value, isTrue);
    expect(store.presence.online, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'access events refresh all restrictions without overriding worker choices',
      (tester) async {
    final socket = _Socket();
    final store = _Store([
      _job('Driver', 'APPROVED', active: true),
      {..._job('Carpenter', 'APPROVED'), 'hourlyRate': '225.00'},
    ], online: true);
    await _open(tester, store, socket: socket);
    expect(_serviceRate('carpenter', 225), findsOneWidget);
    for (final job in store.jobs) {
      job['enabled'] = false;
    }
    socket.accessChanged(['Driver', 'Carpenter'], enabled: false);
    await _settle(tester);
    expect(find.text(_restriction), findsNWidgets(2));
    expect(_serviceRate('carpenter', 225), findsNothing);
    final summary = find.textContaining('0 active services.');
    expect(summary, findsOneWidget);
    final message = tester.widget<Text>(summary).data!;
    expect(message, contains('Driver'));
    expect(message, contains('Carpenter'));
    expect(_mainSwitch(tester).value, isFalse);
    expect(_mainSwitch(tester).onChanged, isNull);
    expect(store.presence.online, isFalse);
    store.online = false;
    store.jobs.last['enabled'] = true;
    socket.accessChanged(['Carpenter'], enabled: true);
    await _settle(tester);
    expect(find.text(_restriction), findsOneWidget);
    expect(_serviceRate('carpenter', 225), findsOneWidget);
    final restored = tester.widget<Switch>(_service('carpenter'));
    expect(restored.onChanged, isNotNull);
    expect(restored.value, isFalse);
    expect(tester.widget<Switch>(_service('driver')).onChanged, isNull);
    expect(store.changes, isEmpty);
    await _tap(tester, _service('carpenter'));
    expect(store.changes.single, ['Carpenter']);
    expect(find.textContaining('1 active service.'), findsOneWidget);
    expect(_mainSwitch(tester).onChanged, isNotNull);
    expect(_mainSwitch(tester).value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('only a successful dashboard refresh can clear a restriction',
      (tester) async {
    final socket = _Socket();
    final store = _Store([
      _job('Driver', 'APPROVED', active: true),
      _job('Carpenter', 'APPROVED'),
    ], online: true);
    await _open(tester, store, socket: socket);
    store.dashboardUnavailable = true;
    for (final enabled in [false, true]) {
      final reads = store.reads;
      socket.accessChanged(['Driver'], enabled: enabled);
      await _settle(tester);
      expect(store.reads, greaterThan(reads));
      expect(find.text(_restriction), findsOneWidget);
      expect(tester.widget<Switch>(_service('driver')).onChanged, isNull);
      expect(tester.widget<Switch>(_service('carpenter')).onChanged, isNotNull);
      expect(_mainSwitch(tester).value, isFalse);
      expect(_mainSwitch(tester).onChanged, isNull);
      expect(store.presence.online, isFalse);
    }
    store.dashboardUnavailable = false;
    store.online = false;
    store.jobs.first['active'] = false;
    await _tap(tester, find.text('Could not refresh services. Retry'));
    expect(find.text(_restriction), findsNothing);
    expect(tester.widget<Switch>(_service('driver')).onChanged, isNotNull);
    expect(_mainSwitch(tester).value, isFalse);
    expect(store.changes, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final restricted in [false, true]) {
    testWidgets(
        'delayed Go Live reply respects current access (disabled: $restricted)',
        (tester) async {
      final socket = _Socket();
      final toggle = Completer<void>();
      final store = _Store([_job('Driver', 'APPROVED', active: true)])
        ..delayToggle = toggle;
      await _open(tester, store, socket: socket);
      await _tap(tester, find.widgetWithText(SwitchListTile, 'Go Live'));
      expect(store.online, isTrue, reason: 'The server accepted the toggle.');
      expect(store.presence.starts, 0);
      if (restricted) {
        store.online = false;
        store.jobs.single['enabled'] = false;
        socket.accessChanged(['Driver'], enabled: false);
        await _settle(tester);
        expect(find.text(_restriction), findsOneWidget);
      }
      toggle.complete();
      await _settle(tester);
      expect(_mainSwitch(tester).value, !restricted);
      expect(store.presence.online, !restricted);
      if (restricted) {
        expect(store.presence.starts, 0);
        expect(_mainSwitch(tester).onChanged, isNull);
        expect(find.text('Live toggle accepted'), findsNothing);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('a delayed save cannot restart presence after a restriction',
      (tester) async {
    final socket = _Socket();
    final save = Completer<void>();
    final store = _Store([
      _job('Driver', 'APPROVED', active: true),
      _job('Carpenter', 'APPROVED'),
    ], online: true)
      ..delaySave = save;
    await _open(tester, store, socket: socket);
    await _tap(tester, _service('carpenter'));
    expect(store.changes.single, ['Driver', 'Carpenter']);
    store.online = false;
    for (final job in store.jobs) {
      job['enabled'] = false;
    }
    socket.accessChanged(['Driver', 'Carpenter'], enabled: false);
    await _settle(tester);
    expect(store.presence.online, isFalse);
    final starts = store.presence.starts;
    // The request was accepted before the restriction and still says online.
    save.complete();
    await _settle(tester);
    expect(store.presence.starts, starts);
    expect(store.presence.online, isFalse);
    expect(_mainSwitch(tester).onChanged, isNull);
    expect(_mainSwitch(tester).value, isFalse);
    expect(find.text(_restriction), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('admin restrictions do not change approval or document actions',
      (tester) async {
    final store = _Store([
      {..._job('Driver', 'APPROVED', active: true), 'enabled': false},
      {..._job('Beautician', 'DOCUMENTS_REQUIRED'), 'enabled': false},
      _job('Carpenter', 'APPROVED'),
    ]);
    await _open(tester, store, size: const Size(320, 480));
    expect(find.text('Temporarily Disabled'), findsNWidgets(2));
    expect(find.text('Approved'), findsOneWidget);
    expect(find.text('Additional documents required'), findsOneWidget);
    expect(find.text('Edit & Resubmit Documents'), findsOneWidget);
    expect(_mainSwitch(tester).onChanged, isNull);
    final restricted = tester.widget<Switch>(_service('driver'));
    expect(restricted.value, isFalse);
    expect(restricted.onChanged, isNull);
    await _tap(tester, _service('carpenter'));
    expect(store.changes.single, ['Carpenter']);
    expect(_mainSwitch(tester).onChanged, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('disabling the last active job stops presence until re-enabled',
      (tester) async {
    final store =
        _Store([_job('Driver', 'APPROVED', active: true)], online: true);
    await _open(tester, store);
    expect(store.presence.online, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    store.jobs.single['enabled'] = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(shouldShowAvailabilityControl(store.dashboard), isFalse);
    expect(_mainSwitch(tester).value, isFalse);
    expect(_mainSwitch(tester).onChanged, isNull);
    expect(store.presence.online, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    store.online = false;
    store.jobs.single['enabled'] = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(tester.widget<Switch>(_service('driver')).value, isTrue);
    expect(_mainSwitch(tester).onChanged, isNotNull);
    expect(_mainSwitch(tester).value, isFalse);
    expect(store.changes, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('legacy workers cannot go live when all services are disabled',
      (tester) async {
    final store =
        _Store([_job('Driver', 'APPROVED')], disabledSkills: ['Driver']);
    await _open(tester, store);
    expect(find.text('Temporarily Disabled'), findsOneWidget);
    expect(find.text(_restriction), findsOneWidget);
    expect(tester.widget<Switch>(_service('Driver')).onChanged, isNull);
    expect(_mainSwitch(tester).onChanged, isNull);
    expect(shouldShowAvailabilityControl(store.dashboard), isFalse);
    store.disabledSkills!.clear();
    store.jobs.single['active'] = true;
    await tester.pump(const Duration(minutes: 1));
    await _settle(tester);
    expect(find.text('Temporarily Disabled'), findsNothing);
    expect(find.text(_restriction), findsNothing);
    expect(tester.widget<Switch>(_service('Driver')).value, isTrue);
    expect(_mainSwitch(tester).onChanged, isNotNull);
    await _tap(tester, _service('Driver'));
    expect(store.changes, isEmpty);
    expect(tester.widget<Switch>(_service('Driver')).value, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'only approved switches work and a failed activation rolls back at 320 × 480',
      (tester) async {
    final store = _Store([
      _job('Driver', 'APPROVED'),
      _job('Cleaner', 'REJECTED'),
      _job('Carpenter', 'PENDING'),
      _job('Beautician', 'DOCUMENTS_REQUIRED'),
    ]);
    await _open(tester, store, size: const Size(320, 480));
    expect(_mainSwitch(tester).onChanged, isNull);
    for (final name in ['cleaner', 'carpenter', 'beautician']) {
      expect(tester.widget<Switch>(_service(name)).onChanged, isNull);
    }
    expect(find.text('Invalid identity proof.'), findsOneWidget);
    expect(find.text('Verification in Progress'), findsOneWidget);
    expect(find.text('Additional documents required'), findsOneWidget);
    expect(find.text('Upload a trade licence.'), findsOneWidget);
    store.failNext = true;
    await _tap(tester, _service('driver'));
    expect(_mainSwitch(tester).onChanged, isNull);
    expect(tester.widget<Switch>(_service('driver')).value, isFalse);
    await _tap(tester, _service('driver'));
    expect(store.changes, [
      ['Driver'],
      ['Driver']
    ]);
    expect(tester.widget<Switch>(_service('driver')).value, isTrue);
    expect(_mainSwitch(tester).onChanged, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'three services stay live through document resubmission and later approval',
      (tester) async {
    final store = _Store([
      _job('Electrician', 'APPROVED', active: true),
      _job('Driver', 'APPROVED', active: true),
      _job('Carpenter', 'APPROVED', active: true),
      _job('Beautician', 'DOCUMENTS_REQUIRED'),
    ], online: true);
    await _open(tester, store);
    expect(_mainSwitch(tester).value, isTrue);
    expect(find.textContaining('You are live for 3 services.'), findsOneWidget);
    expect(store.presence.online, isTrue);
    FilePicker.platform = _ProofPicker();
    await _tap(tester, find.text('Edit & Resubmit Documents'));
    final route = find.byType(RegisterProScreen);
    expect(tester.widget<RegisterProScreen>(route).resubmitJobId, 'beautician');
    expect(find.text('Saved document 1'), findsOneWidget);
    await _tap(tester, find.text('Upload File'));
    expect(find.text('licence.pdf'), findsOneWidget);
    tester.widget<Slider>(find.byType(Slider)).onChanged!(250);
    await _settle(tester);
    await _tap(tester, find.text('Resubmit Documents'));
    expect(store.resubmission, {
      'revision': 'revision-1',
      'name': 'Beautician',
      'hourlyRate': 250,
      'documentIds': ['previous-proof', 'licence-id'],
      'subSkillIds': ['facial'],
    });
    await _settle(tester);
    expect(find.text('Pending Review'), findsNothing);
    expect(find.text('Verification in Progress'), findsOneWidget);
    expect(_serviceRate('beautician', 250), findsNothing);
    expect(tester.widget<Switch>(_service('beautician')).onChanged, isNull);
    expect(_mainSwitch(tester).value, isTrue);
    expect(store.presence.online, isTrue);
    final previous = store.reads;
    store.jobs.last['status'] = 'APPROVED';
    await tester.pump(const Duration(minutes: 1));
    await _settle(tester);
    expect(store.reads, previous + 1);
    final approved = tester.widget<Switch>(_service('beautician'));
    expect(_serviceRate('beautician', 250), findsOneWidget);
    expect(approved.value, isFalse);
    expect(approved.onChanged, isNotNull);
    await _tap(tester, _service('beautician'));
    expect(store.changes.single,
        ['Electrician', 'Driver', 'Carpenter', 'Beautician']);
    expect(find.text('You are live for 4 services.'), findsOneWidget);
    expect(store.presence.online, isTrue);

    // A reviewer can ask for new documents even with no pending jobs.
    store.jobs.last['status'] = 'DOCUMENTS_REQUIRED';
    await tester.pump(const Duration(minutes: 1));
    await _settle(tester);
    expect(find.text('Additional documents required'), findsOneWidget);
    expect(_serviceRate('beautician', 250), findsNothing);
    expect(tester.widget<Switch>(_service('beautician')).onChanged, isNull);
    expect(find.textContaining('You are live for 3 services.'), findsOneWidget);
    expect(store.presence.online, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'returning to the app applies new review decisions without starting services',
      (tester) async {
    final store = _Store([
      _job('Driver', 'APPROVED', active: true),
      _job('Electrician', 'PENDING'),
    ]);
    await _open(tester, store);
    expect(tester.widget<Switch>(_service('electrician')).onChanged, isNull);
    final before = store.reads;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    store.jobs.last['status'] = 'APPROVED';
    await tester.pump(const Duration(minutes: 1));
    expect(store.reads, before);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(store.reads, before + 1);
    final next = tester.widget<Switch>(_service('electrician'));
    expect(next.onChanged, isNotNull);
    expect(next.value, isFalse);
    expect(tester.widget<Switch>(_service('driver')).value, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'turning off the last service stops presence until another is enabled',
      (tester) async {
    final store = _Store([
      _job('Driver', 'APPROVED', active: true),
      _job('Electrician', 'APPROVED'),
    ], online: true);
    await _open(tester, store);
    await _tap(tester, _service('driver'));
    expect(store.changes.single, isEmpty);
    expect(store.presence.online, isFalse);
    expect(_mainSwitch(tester).value, isFalse);
    expect(_mainSwitch(tester).onChanged, isNull);
    await _tap(tester, _service('electrician'));
    expect(store.changes.last, ['Electrician']);
    expect(_mainSwitch(tester).onChanged, isNotNull);
    expect(_mainSwitch(tester).value, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
