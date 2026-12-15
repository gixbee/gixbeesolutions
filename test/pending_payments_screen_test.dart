import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/pending_payments_screen.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/theme.dart';

class _Orders extends MatchingRepository {
  _Orders(this.status) : super(Dio());
  final String status;
  int loads = 0;
  @override
  Future<List<Map<String, dynamic>>> pendingPayments() async => ++loads > 1
      ? []
      : [
          {
            'orderId': 'order1',
            'amount': 15000,
            'purpose': 'PLATFORM_PLAN',
            'createdAt': '2026-12-01T00:00:00Z',
            'meta': {'planName': 'Trial', 'days': 30}
          }
        ];
  @override
  Future<String> paymentStatus(String orderId) async => status;
}

void main() {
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
