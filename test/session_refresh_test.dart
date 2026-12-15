import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/services/auth_token_service.dart';
import 'package:gixbee/services/socket_service.dart';

class _Socket extends SocketService {
  final renewed = <String>[];

  @override
  void reconnectWithToken(String token) => renewed.add(token);
}

class _Api implements HttpClientAdapter {
  int refreshes = 0;
  int replays = 0;
  int refreshStatus = 200;
  int replayStatus = 200;
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    ResponseBody result(int code, [Object? body]) =>
        ResponseBody.fromString(jsonEncode(body ?? {'code': code}), code,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType]
            });
    if (options.path == '/auth/refresh') {
      refreshes++;
      expect(options.headers['Authorization'], isNull);
      if (!started.isCompleted) started.complete();
      await release.future;
      return result(refreshStatus, {'accessToken': 'renewed'});
    }
    if (options.headers['Authorization'] == 'Bearer old') return result(401);
    replays++;
    return result(replayStatus);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late ProviderContainer container;
  late AuthTokenService tokens;
  late _Socket socket;
  late _Api api;
  late Dio client;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    socket = _Socket();
    api = _Api();
    container = ProviderContainer(overrides: [
      socketServiceProvider.overrideWithValue(socket),
    ]);
    tokens = container.read(authTokenServiceProvider);
    await tokens.startSession('old', 'refresh');
    client = container.read(dioProvider)..httpClientAdapter = api;
  });
  tearDown(() => container.dispose());

  test('simultaneous unauthorized requests share one refresh and replay once',
      () async {
    final requests = Future.wait([client.get('/one'), client.get('/two')]);
    await api.started.future;
    api.release.complete();
    expect((await requests).map((r) => r.statusCode), [200, 200]);
    expect(api.refreshes, 1);
    expect(api.replays, 2);
    expect(socket.renewed, ['renewed']);
    expect(await tokens.getToken(), 'renewed');
  });

  for (final status in [401, 409, 500]) {
    test('replay returns $status without retrying or clearing the session',
        () async {
      api.replayStatus = status;
      api.release.complete();
      await expectLater(
          client.get('/work'),
          throwsA(isA<DioException>()
              .having((e) => e.response?.statusCode, 'status', status)));
      expect(api.refreshes, 1);
      expect(api.replays, 1);
      expect(await tokens.getToken(), 'renewed');
    });
  }

  test('temporary refresh failure keeps credentials and permits retry',
      () async {
    api.refreshStatus = 503;
    api.release.complete();
    await expectLater(
        client.get('/work'),
        throwsA(isA<DioException>()
            .having((e) => e.response?.statusCode, 'status', 503)));
    expect(await tokens.getToken(), 'old');
    expect(await tokens.getRefreshToken(), 'refresh');
    api.refreshStatus = 200;
    expect((await client.get('/work')).statusCode, 200);
    expect(api.refreshes, 2);
  });

  test('logout and new login while refreshing do not replay across accounts',
      () async {
    final pending = expectLater(
        client.get('/private'),
        throwsA(isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.cancel)));
    await api.started.future;
    await tokens.deleteToken();
    await tokens.startSession('second', 'second-refresh');
    api.release.complete();
    await pending;
    expect(api.replays, 0);
    expect(socket.renewed, isEmpty);
    expect(await tokens.getToken(), 'second');
    expect(await AuthTokenService().getToken(), 'second');
  });
}
