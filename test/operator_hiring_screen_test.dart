import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/operator_hiring_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';

const _base = '/businesses/unit/operator-hiring';

Future<void> _openHiring(
  WidgetTester tester,
  Map<String, dynamic> Function(RequestOptions) reply,
) async {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    handler.resolve(Response(requestOptions: request, data: reply(request)));
  }));
  await tester.pumpWidget(ProviderScope(
    overrides: [dioProvider.overrideWithValue(dio)],
    child: const MaterialApp(
        home: OperatorHiringScreen(
      businessId: 'unit',
      businessName: 'Test firm',
    )),
  ));
  await tester.pumpAndSettle();
}

Map<String, dynamic> _page(Map<String, dynamic> item) => {
      'items': [item],
      'hasMore': false
    };

void main() {
  testWidgets('operators can shortlist and undo with the latest revision',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final changes = <Object>[];
    await _openHiring(tester, (request) {
      if (request.path == _base) {
        return _page({
          'kind': 'request',
          'id': 'opening',
          'title': 'Electrician',
          'status': 'DELIVERED',
          'count': 1,
        });
      }
      if (request.method == 'PATCH') {
        expect(request.path, '$_base/shortlist/abc123');
        changes.add(request.data as Object);
        return {};
      }
      expect(request.path, '$_base/request/opening');
      return _page({
        'id': 'abc123',
        'revision': 2 + changes.length,
        'shortlistAction': changes.length.isEven,
        'status': changes.length.isEven ? 'INTERESTED' : 'SHORTLISTED',
        'experienceYears': 4,
        'matchedSkills': ['Installation'],
      });
    });
    await tester.tap(find.text('Electrician'));
    await tester.pumpAndSettle();
    expect(find.text('Matching skills: Installation'), findsOneWidget);
    for (final action in ['Shortlist', 'Undo shortlist']) {
      await tester.ensureVisible(find.text(action));
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(changes, [
      {'shortlisted': true, 'revision': 2},
      {'shortlisted': false, 'revision': 3},
    ]);
    expect(find.text('Shortlist'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('board applicant details are read-only and omit contacts',
      (tester) async {
    await _openHiring(tester, (request) {
      expect(request.method, 'GET');
      if (request.path == _base) {
        return _page({
          'kind': 'board',
          'id': 'job',
          'title': 'Technician',
          'status': 'PUBLISHED',
          'count': 1,
        });
      }
      expect(request.path, '$_base/board/job');
      return _page({
        'id': 'a123-def',
        'status': 'APPLIED',
        'phone': '9876543210',
        'shortlistAction': true,
      });
    });
    await tester.tap(find.text('Technician'));
    await tester.pumpAndSettle();
    expect(find.text('Applicant #A123'), findsOneWidget);
    expect(find.text('Applied'), findsOneWidget);
    expect(find.textContaining('9876543210'), findsNothing);
    expect(find.text('Shortlist'), findsNothing);
  });
}
