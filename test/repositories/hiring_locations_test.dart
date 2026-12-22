import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/services/app_data_cache.dart';

void main() {
  late HttpServer server;
  late Dio dio;
  late MatchingRepository repo;
  late List<HttpRequest> calls;
  const place = {'id': 'town-1', 'name': 'Thiruvalla', 'stateName': 'Kerala'};

  setUp(() async {
    AppDataCache.instance.clearAll();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    dio = Dio(BaseOptions(baseUrl: 'http://127.0.0.1:${server.port}'));
    repo = MatchingRepository(dio);
    calls = [];
  });

  tearDown(() async {
    dio.close(force: true);
    await server.close(force: true);
    AppDataCache.instance.clearAll();
  });

  void respond(
      void Function(HttpRequest request, HttpResponse response) action) {
    server.listen((request) async {
      calls.add(request);
      final response = request.response;
      response.headers.contentType = ContentType.json;
      action(request, response);
      await response.close();
    });
  }

  test(
      'one GET per query, 304 reuses only that page and a new ETag refreshes it',
      () async {
    respond((req, res) {
      final tag = calls.length < 4 ? '"v1"' : '"v2"';
      res.headers.set('etag', tag);
      if (req.headers.value('if-none-match') == tag) {
        res.statusCode = 304;
      } else {
        res.write(jsonEncode({
          'items': [if (tag == '"v1"') place]
        }));
      }
    });
    expect(await repo.searchHiringLocations('t'), isEmpty);
    expect(await repo.searchHiringLocations(' thiru '), [place]);
    expect(await repo.searchHiringLocations('THIRU'), [place]);
    await repo.searchHiringLocations('thiru', offset: 20);
    expect(await repo.searchHiringLocations('thiru'), isEmpty);
    expect(calls, hasLength(4));
    expect(
        calls.every((r) => r.uri.path == '/hiring/locations/search'), isTrue);
    expect(calls.first.uri.queryParameters,
        {'q': 'thiru', 'limit': '20', 'offset': '0'});
    expect(calls[2].uri.queryParameters['offset'], '20');
    expect(calls.map((r) => r.headers.value('if-none-match')),
        [null, '"v1"', null, '"v1"']);
  });

  test(
      'a temporary 503 retries once and an invalid response is not a cache hit',
      () async {
    respond((req, res) {
      if (calls.length == 1) {
        res.statusCode = 503;
      } else if (calls.length == 2) {
        res.write(jsonEncode({
          'items': [place]
        }));
      } else {
        res.write(jsonEncode({'error': 'missing items'}));
      }
    });
    expect(await repo.searchHiringLocations('thiru'), [place]);
    expect(calls, hasLength(2));
    await expectLater(
        repo.searchHiringLocations('kochi'), throwsFormatException);
    expect(calls, hasLength(3));
  });

  test('a rate limit is not automatically retried', () async {
    respond((_, res) => res.statusCode = 429);
    await expectLater(
        repo.searchHiringLocations('thiru'), throwsA(isA<DioException>()));
    expect(calls, hasLength(1));
  });

  test('a receive timeout is retryable without a second silent wait', () async {
    dio.options.receiveTimeout = const Duration(milliseconds: 300);
    server.listen(calls.add);
    await expectLater(
        repo.searchHiringLocations('thiru'),
        throwsA(isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.receiveTimeout)));
    expect(calls, hasLength(1));
  });

  test('a persistent gateway error stops after one retry', () async {
    respond((_, res) => res.statusCode = 502);
    await expectLater(
        repo.searchHiringLocations('thiru'), throwsA(isA<DioException>()));
    expect(calls, hasLength(2));
  });

  test(
      'cancelling a slow HTTP request prevents retry and frees the next search',
      () async {
    final started = Completer<void>();
    server.listen((req) async {
      calls.add(req);
      if (!started.isCompleted) {
        started.complete();
        return;
      }
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'items': [place]
      }));
      await req.response.close();
    });
    final token = CancelToken();
    final first = repo.searchHiringLocations('thi', cancelToken: token);
    await started.future;
    token.cancel();
    await expectLater(
        first,
        throwsA(isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.cancel)));
    expect(await repo.searchHiringLocations('thiru'), [place]);
    expect(calls, hasLength(2));
  });
}
