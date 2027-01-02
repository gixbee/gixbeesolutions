import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/booking/instant_help_screen.dart';
import 'package:gixbee/features/home/home_sections.dart';
import 'package:gixbee/features/jobs/pro_skill_provider.dart';
import 'package:gixbee/features/messages/chat_thread_screen.dart';
import 'package:gixbee/features/messages/messages_list_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'pro_trade_fixtures.dart';

// Exercise the real repositories. A null response denotes a dropped connection.
Widget _screen(Widget child, Object? Function(String path) reply) {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    final data = reply(request.path);
    if (data == null) {
      handler.reject(DioException(
          requestOptions: request, type: DioExceptionType.connectionError));
    } else {
      handler.resolve(Response(requestOptions: request, data: data));
    }
  }));
  return ProviderScope(
    retry: (_, __) => null,
    overrides: [
      dioProvider.overrideWithValue(dio),
      currentUserProvider.overrideWith((_) async => null),
    ],
    child: MaterialApp(home: Scaffold(body: child)),
  );
}

void main() {
  testWidgets('Instant Help shows checking, zero, live and unknown separately',
      (tester) async {
    final counts = Completer<Map<String, int>>();
    await tester.pumpWidget(ProviderScope(
      retry: (_, __) => null,
      overrides: [
        proTradesProvider.overrideWith((_) async => kProTrades.take(3).toList()),
        nearbyCountsProvider.overrideWith((_) => counts.future),
      ],
      child: const MaterialApp(home: InstantHelpScreen()),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('Checking availability…'), findsNWidgets(3));
    counts.complete({kProTrades.first.name: 0, kProTrades[1].name: 2});
    await tester.pumpAndSettle();
    expect(find.text('No live pros nearby'), findsOneWidget);
    expect(find.text('~2 live nearby'), findsOneWidget);
    expect(find.text('Availability unknown'), findsOneWidget);
    expect(find.textContaining('15–45'), findsNothing);
  });

  testWidgets('offers are empty only after both sources succeed',
      (tester) async {
    await tester.pumpWidget(_screen(const DealsStrip(),
        (path) => path == '/businesses/shop-discovery' ? {'shops': []} : []));
    await tester.pumpAndSettle();
    expect(find.text('No offers yet.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_screen(const DealsStrip(),
        (path) => path == '/master-entries' ? [] : null));
    await tester.pumpAndSettle();
    expect(find.text('Could not load offers.'), findsOneWidget);
    expect(find.text('No offers yet.'), findsNothing);
  });

  testWidgets('a failed offer source preserves the offers that loaded',
      (tester) async {
    await tester.pumpWidget(_screen(
      const DealsStrip(),
      (path) => path == '/master-entries'
          ? [
              {'id': '1', 'label': 'Test deal', 'type': 'DEAL'},
            ]
          : null,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Some offers could not be loaded.'), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(DealsStrip)));
    final feed = container.read(dealsProvider).requireValue;
    expect(feed.items.single.title, 'Test deal');
  });

  testWidgets('a failed conversation refresh keeps the previous results',
      (tester) async {
    var online = true;
    await tester.pumpWidget(_screen(
      const MessagesListScreen(),
      (_) => online
          ? [
              {'userId': 'test', 'name': 'Test contact'},
            ]
          : null,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Test contact'), findsOneWidget);
    online = false;
    await tester.tap(find.byIcon(Icons.refresh_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Test contact'), findsOneWidget);
    expect(find.textContaining('Could not refresh messages'), findsOneWidget);
    expect(find.text('No messages yet'), findsNothing);
  });

  testWidgets('a failed thread can recover without a false empty state',
      (tester) async {
    var online = false;
    await tester.pumpWidget(_screen(
      const ChatThreadScreen(otherUserId: 'test', otherUserName: 'Contact'),
      (_) => online ? [] : null,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Could not load messages'), findsOneWidget);
    expect(find.textContaining('Say hello'), findsNothing);
    online = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Say hello'), findsOneWidget);
  });
}
