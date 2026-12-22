import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/hiring_master_picker.dart';
import 'package:gixbee/repositories/matching_repository.dart';

typedef _Page = List<Map<String, dynamic>>;

class _Search extends MatchingRepository {
  _Search() : super(Dio());

  final calls = <({
    String query,
    int offset,
    CancelToken token,
    Completer<_Page> result
  })>[];

  @override
  Future<_Page> searchHiringLocations(String query,
      {int offset = 0, CancelToken? cancelToken}) {
    // Deliberately let even cancelled calls finish to test out-of-order replies.
    final result = Completer<_Page>();
    calls.add(
        (query: query, offset: offset, token: cancelToken!, result: result));
    return result.future;
  }
}

void main() {
  const place = {
    'id': 'town',
    'name': 'Thiruvalla',
    'districtName': 'Pathanamthitta'
  };
  const debounce = Duration(milliseconds: 300);
  late _Search repo;
  late List<String> picks;
  final field = find.byType(TextField);

  Future<void> open(WidgetTester tester) async {
    repo = _Search();
    picks = [];
    await tester.pumpWidget(ProviderScope(
      overrides: [matchingRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
          home: Scaffold(
              body: ListView(children: [
        HiringLocationSearch(onPick: (item) => picks.add(item.id)),
      ]))),
    ));
  }

  testWidgets('rapid typing debounces and earlier replies cannot replace thiru',
      (tester) async {
    await open(tester);
    for (final query in ['t', 'th', 'thi']) {
      await tester.enterText(field, query);
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(repo.calls, isEmpty);
    await tester.pump(debounce);
    await tester.enterText(field, 'thir');
    expect(repo.calls.first.token.isCancelled, isTrue);
    await tester.pump(debounce);
    await tester.enterText(field, 'thiru');
    expect(repo.calls.last.token.isCancelled, isTrue);
    await tester.pump(debounce);
    expect(repo.calls.map((c) => c.query), ['thi', 'thir', 'thiru']);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    repo.calls.last.result.complete([place]);
    await tester.pump();
    repo.calls[0].result.completeError(Exception('Late failure'));
    repo.calls[1].result.complete([
      {'id': 'old', 'name': 'Old suggestion'}
    ]);
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Old suggestion'), findsNothing);
    expect(find.text('Thiruvalla'), findsOneWidget);
    expect(picks, isEmpty);
    await tester.tap(find.text('Thiruvalla'));
    await tester.pumpAndSettle();
    expect(picks, ['town']);
  });

  testWidgets('a timeout stops loading and Retry uses the same text',
      (tester) async {
    await open(tester);
    await tester.enterText(field, 'thiru');
    await tester.pump(debounce);
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(repo.calls.single.token.isCancelled, isTrue);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('timed out'), findsOneWidget);
    expect(find.text('No locations match'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(repo.calls.last.query, 'thiru');
    expect(repo.calls.last.token.isCancelled, isFalse);
    repo.calls.last.result.complete([]);
    repo.calls.first.result.complete([place]);
    await tester.pumpAndSettle();
    expect(find.text('No locations match'), findsOneWidget);
    expect(find.text('Thiruvalla'), findsNothing);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('clearing the field and leaving the step cancel pending work',
      (tester) async {
    await open(tester);
    await tester.enterText(field, 'thiru');
    await tester.pump(debounce);
    await tester.enterText(field, '');
    expect(repo.calls.first.token.isCancelled, isTrue);
    repo.calls.first.result.complete([place]);
    await tester.pumpAndSettle();
    expect(find.text('Thiruvalla'), findsNothing);
    await tester.enterText(field, 'thiru');
    await tester.pump(debounce);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(repo.calls.last.token.isCancelled, isTrue);
    repo.calls.last.result.completeError(Exception('Disposed'));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'a failed next page retries the same offset without losing page one',
      (tester) async {
    await open(tester);
    await tester.enterText(field, 'Kerala');
    await tester.pump(debounce);
    repo.calls.first.result
        .complete(List.generate(20, (i) => {'id': '$i', 'name': 'Town $i'}));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more'));
    repo.calls.last.result.completeError(Exception('Network unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('Town 0'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
    await tester.tap(find.text('Retry'));
    expect(repo.calls.map((c) => c.offset), [0, 20, 20]);
    repo.calls.last.result.complete([place]);
    await tester.pumpAndSettle();
    expect(find.text('Town 0'), findsOneWidget);
    expect(find.text('Thiruvalla'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });
}
