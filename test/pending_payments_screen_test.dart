import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/pending_payments_screen.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/theme.dart';

import 'recording_journey_tracker.dart';

class _Orders extends MatchingRepository {
  _Orders(this.status, {this.purpose = 'PLATFORM_PLAN', this.renewal = false})
      : super(Dio());
  final String status;
  final String purpose;
  final bool renewal;
  int loads = 0;
  @override
  Future<List<Map<String, dynamic>>> pendingPayments() async => ++loads > 1
      ? []
      : [
          {
            'orderId': 'order1',
            'amount': 15000,
            'purpose': purpose,
            'createdAt': '2026-12-01T00:00:00Z',
            'meta': {
              'planName': 'Trial',
              'days': 30,
              if (renewal) 'renewPreferenceId': 'previous-profile'
            }
          }
        ];
  @override
  Future<Map<String, dynamic>> paymentStatusDetails(String orderId) async => {
        'status': status,
        if (purpose == 'HIRING_MATCH_FEE') 'hiringRequestId': 'request-1',
      };
}

void main() {
  for (final (purpose, renewal, expected) in [
    ('PLATFORM_PLAN', false, <String>[]),
    ('EXTRA_JOB_TYPE_FEE', true, <String>[]),
    ('EXTRA_JOB_TYPE_FEE', false, ['profile_saved']),
    ('HIRING_MATCH_FEE', false, ['request_submitted', 'search_started']),
  ]) {
    testWidgets('explicit confirmation records $purpose (renewal $renewal)',
        (tester) async {
      final log = RecordingJourneyTracker();
      final orders = _Orders('CREDITED', purpose: purpose, renewal: renewal);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          matchingRepositoryProvider.overrideWithValue(orders),
          journeyTrackerProvider.overrideWithValue(log),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: const [GxColors.dark]),
          home: const PendingPaymentsScreen(),
        ),
      ));
      await tester.pumpAndSettle();
      expect(log.calls, isEmpty);
      await tester.tap(find.text('Check confirmation'));
      await tester.pumpAndSettle();
      expect(log.calls.map((call) => call.event), expected);
      if (purpose == 'HIRING_MATCH_FEE') {
        expect(
            log.calls.every((call) => call.selection == 'request-1'), isTrue);
      }
    });
  }
  for (final state in [
    'EXPIRED',
    'CREDITED',
    'REFUND_REQUIRED',
    'REFUND_PENDING',
    'REFUNDED',
    'PROCESSING',
    'UNKNOWN'
  ]) {
    testWidgets('resume refreshes the list without opening checkout for $state',
        (tester) async {
      final orders = _Orders(state);
      await tester.pumpWidget(ProviderScope(
        overrides: [matchingRepositoryProvider.overrideWithValue(orders)],
        child: MaterialApp(
          theme: ThemeData(extensions: const [GxColors.dark]),
          home: const PendingPaymentsScreen(),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume payment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      expect(orders.loads, 2);
      expect(find.text('No pending payments.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
