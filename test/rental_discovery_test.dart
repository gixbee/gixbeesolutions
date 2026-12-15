import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/repositories/rentals_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';

void main() {
  for (final store in <String?>[null, 'shop']) {
    test('rental ${store ?? 'stores'} pages retain location and skip duplicates',
        () async {
      final dio = Dio();
      final requests = <RequestOptions>[];
      dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        requests.add(options);
        final query = options.queryParameters;
        final count = query['limit'] as int;
        handler.resolve(Response(
          requestOptions: options,
          data: query['page'] == 1
              ? List.generate(count, (index) => {'id': '$index'})
              : [{'id': '0'}, {'id': 'extra'}],
        ));
      }));
      final container = ProviderContainer.test(overrides: [
        rentalsRepositoryProvider.overrideWithValue(RentalsRepository(dio)),
      ]);
      container.read(selectedLocationProvider.notifier).state =
          (lat: 9.1, lng: 76.2, address: 'Town');
      final provider = rentalCatalogProvider(store);
      container.listen(provider, (_, __) {});
      final first = await container.read(provider.future);
      expect(first.hasMore, isTrue);
      final notifier = container.read(provider.notifier);
      await Future.wait([notifier.loadMore(), notifier.loadMore()]);
      final result = container.read(provider).requireValue;
      expect(result.rows.length, first.rows.length + 1);
      expect(result.rows.last['id'], 'extra');
      expect(result.hasMore, isFalse);
      await notifier.loadMore();
      expect(requests.length, 2);
      expect(requests.last.path, store == null ? '/rentals/stores' : '/rentals');
      expect(requests.last.queryParameters['page'], 2);
      expect(requests.last.queryParameters['businessId'], store);
      expect(requests.last.queryParameters['lat'], 9.1);
    });
  }

  test('changing location discards a late rental page', () async {
    final dio = Dio();
    final pending = Completer<void>();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) async {
      final query = options.queryParameters;
      if (query['page'] == 2) await pending.future;
      handler.resolve(Response(
        requestOptions: options,
        data: List.generate(query['limit'] as int,
            (index) => {'id': '${query['lat']}-${query['page']}-$index'}),
      ));
    }));
    final container = ProviderContainer.test(overrides: [
      rentalsRepositoryProvider.overrideWithValue(RentalsRepository(dio)),
    ]);
    final location = container.read(selectedLocationProvider.notifier);
    location.state = (lat: 9.1, lng: 76.2, address: 'First town');
    final provider = rentalCatalogProvider(null);
    container.listen(provider, (_, __) {});
    await container.read(provider.future);
    final oldPage = container.read(provider.notifier).loadMore();
    location.state = (lat: 10.2, lng: 76.3, address: 'New town');
    await container.read(provider.future);
    pending.complete();
    await oldPage;
    final newPage = container.read(provider).requireValue;
    expect(newPage.page, 1);
    expect(newPage.rows.first['id'], '10.2-1-0');
  });
}
