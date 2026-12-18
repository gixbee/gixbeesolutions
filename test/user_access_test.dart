import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/auth/signed_in_gate.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/services/auth_token_service.dart';
import 'package:gixbee/services/socket_service.dart';
import 'package:gixbee/services/user_access.dart';
import 'package:gixbee/shared/widgets/access_guard.dart';

class _Socket extends SocketService {
  final events = StreamController<Map<String, dynamic>>.broadcast();
  int stops = 0;
  String? connected;

  @override
  Stream<Map<String, dynamic>> get notifications => events.stream;

  @override
  void connect(String token) => connected = token;

  @override
  void stopLocationStream() => stops++;
}

class _Api implements HttpClientAdapter {
  final paths = <String>[];
  final credentials = <String?>[];
  String? blocked;
  DateTime? expiry;
  int status = 200;
  Completer<void>? hold;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    paths.add(options.path);
    credentials.add(options.headers['Authorization'] as String?);
    ResponseBody json(int code, Object data) =>
        ResponseBody.fromString(jsonEncode(data), code, headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        });
    if (options.path == '/users/me/access') {
      final snapshot = {
        'restrictions': [
          if (blocked != null)
            {
              'scope': blocked,
              'expiresAt': expiry?.toUtc().toIso8601String(),
              'remarks': 'private note'
            }
        ]
      };
      final signal = hold;
      hold = null;
      await signal?.future;
      return json(status, snapshot);
    }
    if (options.path == '/support/my') return json(200, []);
    if (options.path == '/private') {
      return json(403, {
        'code': 'ACCESS_RESTRICTED',
        'scope': blocked,
        'message': 'private note',
        'remarks': 'secret'
      });
    }
    return json(403, {'message': 'not allowed'});
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late _Api api;
  late _Socket socket;
  late AuthTokenService tokens;
  late Dio client;

  void setup() {
    FlutterSecureStorage.setMockInitialValues({});
    api = _Api();
    socket = _Socket();
    container = ProviderContainer(
        overrides: [socketServiceProvider.overrideWithValue(socket)]);
    tokens = container.read(authTokenServiceProvider);
    client = container.read(dioProvider)..httpClientAdapter = api;
    addTearDown(() async {
      container.dispose();
      await socket.events.close();
    });
  }

  Widget host(Widget screen) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: screen),
      );

  test('each restriction leaves the other modules available', () {
    for (final scope in accessModules.keys) {
      final access = UserAccess(restrictions: {scope: null});
      expect(access.allows('account'), true);
      for (final key in accessModules.keys) {
        expect(access.allows(key), key != scope);
      }
    }
    const suspended = UserAccess(restrictions: {'account': null});
    expect(accessModules.keys.any(suspended.allows), false);
  });

  testWidgets(
      'signed-in startup waits for access and fails closed before the profile request',
      (tester) async {
    setup();
    await tokens.startSession('member', null);
    api.status = 503;
    await tester.pumpWidget(host(const SignedInGate()));
    await tester.pumpAndSettle();
    expect(find.text('Could not check access'), findsOneWidget);
    expect(api.paths, ['/users/me/access']);
    api.status = 200;
    api.blocked = 'account';
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Account suspended'), findsOneWidget);
    expect(find.textContaining('private note'), findsNothing);
    expect(find.text('Sign out'), findsOneWidget);
    expect(api.paths, ['/users/me/access', '/users/me/access']);
    await tester.tap(find.text('Contact support'));
    await tester.pumpAndSettle();
    expect(api.paths.last, '/support/my');
    expect(find.text('Support tickets'), findsOneWidget);
  });

  testWidgets(
      'cached credentials trigger a cold-start check and socket updates reconcile the account',
      (tester) async {
    setup();
    FlutterSecureStorage.setMockInitialValues({'gixbee_auth_token': 'member'});
    api.blocked = 'account';
    container.read(accessLifecycleProvider);
    await tester.pump(const Duration(milliseconds: 10));
    expect(container.read(userAccessProvider).suspended, true);
    expect(socket.connected, 'member');
    expect(socket.stops, greaterThan(0));
    expect(api.credentials.single, 'Bearer member');
    api.blocked = null;
    socket.events.add(
        {'_event': 'access_changed', 'scope': 'account', 'enabled': false});
    await tester.pump(const Duration(milliseconds: 10));
    expect(container.read(userAccessProvider).suspended, false);
    expect(api.paths.length, 2);
  });

  testWidgets(
      'restricted route never mounts its child until the server confirms expiry',
      (tester) async {
    setup();
    api.blocked = 'business';
    api.expiry = DateTime.now().add(const Duration(minutes: 10));
    await tokens.startSession('member', null);
    var builds = 0;
    await tester.pumpWidget(host(AccessGuard(
      scope: 'business',
      child: Builder(builder: (_) {
        builds++;
        return const Text('Private dashboard');
      }),
    )));
    await tester.pumpAndSettle();
    expect(builds, 0);
    expect(find.text('Access restricted'), findsOneWidget);
    expect(find.textContaining('List My Business'), findsOneWidget);
    expect(find.textContaining('Until'), findsOneWidget);
    api.blocked = null;
    await tester.pump(const Duration(minutes: 11));
    await tester.pumpAndSettle();
    expect(find.text('Private dashboard'), findsOneWidget);
    expect(api.paths, ['/users/me/access', '/users/me/access']);
  });

  testWidgets(
      'a restriction hint closes the live form and a failed refresh cannot unlock it',
      (tester) async {
    setup();
    await tokens.startSession('member', null);
    container.read(accessLifecycleProvider);
    await tester.pumpWidget(
        host(const AccessGuard(scope: 'find_job', child: Text('Job form'))));
    await tester.pumpAndSettle();
    expect(find.text('Job form'), findsOneWidget);
    api.blocked = 'find_job';
    socket.events.add({'_event': 'access_changed', 'scope': 'business'});
    await tester.pumpAndSettle();
    expect(find.text('Job form'), findsNothing);
    expect(container.read(userAccessProvider).allows('business'), true);
    api.status = 503;
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Job form'), findsNothing);
    api.status = 200;
    api.blocked = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Job form'), findsOneWidget);
  });

  test('API 403 is scope-specific, sanitised and never logs the user out',
      () async {
    setup();
    await tokens.startSession('member', null);
    container.read(userAccessProvider);
    await container.read(userAccessProvider.notifier).refresh();
    await expectLater(client.get('/unrelated'), throwsA(isA<DioException>()));
    expect(container.read(userAccessProvider).restrictions, isEmpty);
    api.blocked = 'hire_service';
    await expectLater(
        client.get('/private'),
        throwsA(isA<DioException>()
            .having((e) => e.response?.data, 'public response', {
          'code': 'ACCESS_RESTRICTED',
          'scope': 'hire_service',
          'message': 'Access restricted. Contact support for help.',
        })));
    await container.read(userAccessProvider.notifier).refresh();
    expect(container.read(userAccessProvider).allows('hire_service'), false);
    expect(container.read(userAccessProvider).allows('earn_hourly'), true);
    expect(await tokens.getToken(), 'member');
    expect(api.paths.where((p) => p == '/private'), hasLength(1));
  });

  testWidgets('late account response cannot restrict a different login',
      (tester) async {
    setup();
    container.read(accessLifecycleProvider);
    await tester.pump(const Duration(milliseconds: 10));
    final hold = api.hold = Completer<void>();
    api.blocked = 'account';
    await tokens.startSession('first', null);
    await tester.pump(const Duration(milliseconds: 10));
    expect(container.read(userAccessProvider).checking, true);
    await tokens.deleteToken();
    api.blocked = 'instant_help';
    await tokens.startSession('second', null);
    await tester.pump(const Duration(milliseconds: 10));
    hold.complete();
    await tester.pump(const Duration(milliseconds: 10));
    final access = container.read(userAccessProvider);
    expect(access.suspended, false);
    expect(access.allows('instant_help'), false);
    expect(api.credentials, ['Bearer first', 'Bearer second']);
  });
}
