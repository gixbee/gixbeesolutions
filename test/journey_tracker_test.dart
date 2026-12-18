import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/services/auth_token_service.dart';
import 'package:gixbee/services/journey_tracker.dart';

class _Api implements HttpClientAdapter {
  final sent = <RequestOptions>[];
  bool enabled = true;
  bool module = true;
  int reads = 0;
  int result = 200;
  Completer<void>? pending;
  final started = Completer<void>();

  @override
  Future<ResponseBody> fetch(RequestOptions request,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    ResponseBody json(Object body, [int code = 200]) =>
        ResponseBody.fromString(jsonEncode(body), code, headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType]
        });
    if (request.path == '/journeys/config') {
      reads++;
      return json({
        'enabled': enabled,
        'modules': [
          {
            'key': 'find_job',
            'enabled': module,
            'events': [
              for (final name in [
                'entered',
                'sector_selected',
                'profile_saved',
                'profile_failed',
                'hidden'
              ])
                {'key': name, 'enabled': name != 'hidden'},
            ],
          }
        ],
      });
    }
    sent.add(request);
    if (!started.isCompleted) started.complete();
    await pending?.future;
    if (result != 200) return json({'error': 'issue'}, result);
    return json({
      'accepted': true,
      'journeyId': '39af54c2-5265-4d9d-af5d-2e75160e7c36',
      'status': request.data['event'] == 'profile_saved'
          ? 'COMPLETED'
          : 'IN_PROGRESS',
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late AuthTokenService auth;
  late _Api api;
  late JourneyReporter tracker;
  late DateTime now;
  JourneyReporter reporter() =>
      JourneyReporter(auth, Dio()..httpClientAdapter = api, clock: () => now);

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    now = DateTime.utc(2026, 12, 15);
    api = _Api();
    auth = AuthTokenService();
    tracker = reporter();
  });
  tearDown(() => tracker.dispose());

  test(
      'configuration gates master, modules, and events and refreshes during use',
      () async {
    api.enabled = false;
    tracker.track('find_job', 'entered');
    await tracker.idle;
    api.enabled = true;
    api.module = false;
    now = now.add(const Duration(minutes: 2));
    tracker.track('find_job', 'entered');
    await tracker.idle;
    api.module = true;
    now = now.add(const Duration(minutes: 2));
    tracker.track('find_job', 'hidden');
    tracker.track('find_job', 'unknown');
    tracker.track('other', 'entered');
    tracker.track('find_job', 'entered');
    await tracker.idle;
    expect(api.reads, 3);
    expect(api.sent.single.data['event'], 'entered');
  });

  test(
      'events are ordered, deduplicated and rotate journeys only after success',
      () async {
    await auth.startSession('abc', null);
    tracker.track('find_job', 'entered');
    tracker.track('find_job', 'entered');
    tracker.track('find_job', 'sector_selected', selection: 'Electrical');
    tracker.track('find_job', 'sector_selected', selection: 'Electrical');
    tracker.track('find_job', 'profile_failed', failed: true);
    tracker.track('find_job', 'profile_saved');
    tracker.track('find_job', 'entered');
    await tracker.idle;
    final events = api.sent.map((r) => r.data as Map).toList();
    expect(events.map((e) => e['event']), [
      'entered',
      'sector_selected',
      'profile_failed',
      'profile_saved',
      'entered'
    ]);
    expect(events.map((e) => e['eventId']).toSet(), hasLength(5));
    expect(events.map((e) => e['sessionId']).toSet(), hasLength(1));
    expect(events[1]['selection'], 'Electrical');
    expect(events[2]['failed'], true);
    expect(events[2]['journeyId'], '39af54c2-5265-4d9d-af5d-2e75160e7c36');
    expect(events[3]['journeyId'], events[2]['journeyId']);
    expect(events[4]['journeyId'], isNot(events[3]['journeyId']));
    expect(events.first['occurredAt'], now.toIso8601String());
    expect(events.first['platform'], isNotEmpty);
    expect(events.first['device'], isNotEmpty);
    expect(
        api.sent.every((r) =>
            r.headers['Authorization'] == 'Bearer abc' &&
            r.path == '/journeys/events'),
        true);
  });

  test('login claims the anonymous key even with no more enabled events',
      () async {
    tracker.track('find_job', 'entered');
    await tracker.idle;
    final guest = api.sent.single;
    expect(guest.path, '/journeys/anonymous');
    expect(guest.data['anonymousKey'], isNotEmpty);
    expect(guest.headers['Authorization'], isNull);
    await auth.startSession('abc', null);
    tracker.track('find_job', 'hidden');
    await tracker.idle;
    expect(api.sent, hasLength(2));
    expect(api.sent.last.path, '/journeys/claim');
    expect(api.sent.last.data, {'anonymousKey': guest.data['anonymousKey']});
    expect(api.sent.last.headers['Authorization'], 'Bearer abc');
    await auth.deleteToken();
    tracker.track('find_job', 'entered');
    await tracker.idle;
    expect(api.sent.last.data['sessionId'], isNot(guest.data['sessionId']));
    expect(
        api.sent.last.data['anonymousKey'], isNot(guest.data['anonymousKey']));
  });

  test('disabled collection forgets unclaimed guest on login', () async {
    tracker.track('find_job', 'entered');
    await tracker.idle;
    api.enabled = false;
    await auth.startSession('new', null);
    await tracker.idle;
    tracker.dispose();
    api.enabled = true;
    tracker = reporter();
    tracker.track('find_job', 'entered');
    await tracker.idle;
    expect(api.sent.map((r) => r.path),
        ['/journeys/anonymous', '/journeys/events']);
  });

  test(
      'analytics authentication failures preserve app login and retry idempotently',
      () async {
    await auth.startSession('abc', null);
    api.result = 401;
    tracker.track('find_job', 'sector_selected',
        selection: 'private@example.com');
    await tracker.idle;
    expect(await auth.getToken(), 'abc');
    expect(api.sent.single.data.containsKey('selection'), false);
    api.result = 200;
    tracker.resume();
    await tracker.idle;
    expect(api.sent, hasLength(2));
    expect(api.sent[0].data, api.sent[1].data);
  });

  test('ownership conflict retries once with a fresh journey only', () async {
    await auth.startSession('abc', null);
    api.result = 409;
    tracker.track('find_job', 'entered');
    await tracker.idle;
    expect(api.sent, hasLength(2));
    expect(api.sent[0].data['journeyId'], isNot(api.sent[1].data['journeyId']));
    expect(api.sent[0].data['eventId'], api.sent[1].data['eventId']);
  });

  test('backoff stops, keeps recent deliveries, and discards expired retries',
      () async {
    await auth.startSession('abc', null);
    api.result = 503;
    tracker.track('find_job', 'entered');
    await tracker.idle;
    for (int retry = 0; retry < 4; retry++) {
      tracker.resume();
      await tracker.idle;
    }
    expect(api.sent, hasLength(5));
    api.result = 200;
    now = now.add(const Duration(minutes: 10));
    tracker.track('find_job', 'sector_selected', selection: 'Developer');
    await tracker.idle;
    expect(api.sent[5].data, api.sent.first.data);
    expect(api.sent.last.data['selection'], 'Developer');

    api.result = 503;
    tracker.track('find_job', 'profile_failed', failed: true);
    await tracker.idle;
    now = now.add(const Duration(hours: 24));
    api.result = 200;
    tracker.resume();
    await tracker.idle;
    expect(api.sent, hasLength(8));
  });

  test('a late response and queued events cannot follow an account change',
      () async {
    await auth.startSession('old', null);
    api.pending = Completer<void>();
    tracker.track('find_job', 'entered');
    tracker.track('find_job', 'sector_selected', selection: 'Teacher');
    await api.started.future;
    await auth.deleteToken();
    await auth.startSession('new', null);
    tracker.track('find_job', 'entered');
    api.pending!.complete();
    await tracker.idle;
    expect(api.sent.map((r) => r.headers['Authorization']),
        ['Bearer old', 'Bearer new']);
    expect(api.sent.last.data['event'], 'entered');
    expect(api.sent.last.data['sessionId'],
        isNot(api.sent.first.data['sessionId']));
    expect(api.sent.last.data['journeyId'],
        isNot('39af54c2-5265-4d9d-af5d-2e75160e7c36'));
  });
}
