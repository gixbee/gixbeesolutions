import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/booking/report_issue_sheet.dart';
import 'package:gixbee/repositories/booking_repository.dart';
import 'package:gixbee/theme.dart';

void main() {
  for (final worker in [false, true]) {
    final role = worker ? 'worker' : 'customer';
    testWidgets('The $role sees why a second booking report was declined',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(340, 680);
      addTearDown(tester.view.reset);
      final requests = <RequestOptions>[];
      final message = worker
          ? 'A report for this booking is already under review.'
          : 'The report for this booking was already resolved.';
      final dio = Dio()
        ..interceptors.add(InterceptorsWrapper(onRequest: (req, handler) {
          requests.add(req);
          handler.reject(DioException.badResponse(
            statusCode: 409,
            requestOptions: req,
            response: Response(
              requestOptions: req,
              statusCode: 409,
              data: {'message': message},
            ),
          ));
        }));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          bookingRepositoryProvider.overrideWithValue(BookingRepository(dio)),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: const [GxColors.light]),
          home: Scaffold(
              body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showReportIssueSheet(
                context,
                ref,
                bookingId: 'job',
                isWorker: worker,
              ),
              child: const Text('Open report'),
            ),
          )),
        ),
      ));
      Future<void> tap(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Open report');
      final reason = worker ? 'Payment concern' : 'Worker did not show up';
      await tap(reason);
      await tester.enterText(find.byType(TextField), 'Details');
      await tap('Submit report');
      expect(requests.single.path, '/bookings/job/dispute');
      expect(requests.single.data, {'reason': '$reason — Details'});
      expect(find.text(message), findsOneWidget);
      expect(find.text('Submit report'), findsNothing);
      expect(find.text('Details'), findsOneWidget);
      expect(find.textContaining('DioException'), findsNothing);
      await tap('Close');
      expect(find.text('Report an issue'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
