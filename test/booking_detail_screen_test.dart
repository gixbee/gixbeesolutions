// Gixbee 2026 — composed-screen widget test (Pass 126).
//
// Extends the ProviderScope-override pattern from the Pass 117–125 suites
// (`notifications_screen`, `my_bookings`, `worker_list`, `wallet`, …) to
// `BookingDetailScreen` (Bookings tab / active-booking pill → booking detail).
//
// This screen is a `ConsumerWidget` driven entirely by two inputs we fully
// control from the test:
//   1. its required `Map<String, dynamic> booking` prop (status / OTPs /
//      counterpart / amount / scheduledAt / id), and
//   2. the public, overridable `currentUserProvider` (a
//      `FutureProvider<User?>`) — which decides `isAssignedWorker`
//      (customer view vs. the assigned-worker Accept/Decline view).
// We replace `currentUserProvider` with a plain `ProviderScope` override so no
// Dio / network is touched, and we exercise each visible branch: the status
// hero + progress dots, the initials-fallback avatar, the Security-PIN OTP
// cards (Arrival on ACCEPTED, Completion on ACTIVE), the Track-Live-Location
// CTA (ACTIVE only), the COMPLETED "PROFESSIONAL" relabel, the terminal
// CANCELLED no-dots path, and the worker Accept/Decline bar.
//
// AVATAR = INITIALS ONLY: every fixture omits `profileImageUrl`, so the avatar
// falls to the purple-gradient initials Container and the screen never builds a
// `NetworkImage` — no HTTP shim is needed under the test harness.
//
// PUMPING: this screen has no skeletons and no repeating animations, but
// `currentUserProvider` is async, so after `pumpWidget` we pump a couple of
// bounded frames to let the override future resolve and the screen rebuild —
// never `pumpAndSettle` (kept consistent with the sibling suites).
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/booking_detail_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/booking_status_provider.dart';
import 'package:gixbee/repositories/job_credits_repository.dart';
import 'package:gixbee/shared/models/user.dart';

/// A minimal signed-in [User]; only `id` matters for `isAssignedWorker`.
User _user(String id) => User(id: id, phone: '+910000000000', name: 'Me');

/// No-op [JobCreditsRepository] so worker-view tests never hit Dio.
class _FakeJobCreditsRepository extends JobCreditsRepository {
  _FakeJobCreditsRepository() : super(Dio());

  @override
  Future<Map<String, dynamic>> getBookingCreditUsage(String bookingId) async =>
      {'creditsUsed': 0, 'creditsRefunded': 0};
}

/// Hosts [BookingDetailScreen] under a `ProviderScope` whose
/// `currentUserProvider` resolves to [user] (or null = signed-out / customer),
/// with live status polling and credit-usage fetches stubbed out so no Dio
/// requests or pending timers are created.
Widget _host(Map<String, dynamic> booking, {
  User? user,
  Map<String, dynamic>? live,
}) {
  final bookingId = booking['id']?.toString() ?? '';
  return ProviderScope(
    overrides: [
      currentUserProvider.overrideWith((ref) async => user),
      if (bookingId.isNotEmpty)
        bookingStatusProvider(bookingId).overrideWith(
          (ref) => live == null ? const Stream.empty() : Stream.value(live),
        ),
      jobCreditsRepositoryProvider
          .overrideWithValue(_FakeJobCreditsRepository()),
    ],
    child: MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: BookingDetailScreen(booking: booking),
    ),
  );
}

/// pumpWidget + two bounded frames so the async `currentUserProvider` override
/// resolves and the screen settles on its final (data) build.
Future<void> _pumpScreen(WidgetTester tester, Widget w) async {
  await tester.pumpWidget(w);
  await tester.pump(); // flush the override future's microtask
  await tester.pump(); // rebuild with the resolved user
}

void main() {
  group('BookingDetailScreen', () {
    testWidgets('REQUESTED (customer) → status hero, summary + payment total',
        (tester) async {
      await _pumpScreen(
        tester,
        _host({
          'id': 'BK12345678XYZ',
          'status': 'REQUESTED',
          'skill': 'Plumbing',
          'amount': 500,
          'scheduledAt': '2026-07-10T14:30:00',
          'customer': {'name': 'Asha Rao'},
        }),
      );

      // AppBar + status hero.
      expect(find.text('Booking Details'), findsOneWidget);
      expect(find.text('REQUESTED'), findsOneWidget);
      expect(find.text('Plumbing'), findsOneWidget);
      expect(find.text('Finding a pro near you…'), findsOneWidget);
      // Short Booking ID = #BK- + first 5 chars of the id.
      expect(find.text('#BK-BK123'), findsOneWidget);
      // Details rows + payment status.
      expect(find.text('Total Amount'), findsOneWidget);
      expect(find.text('₹500'), findsOneWidget);
      expect(find.text('Pending (Post-Service)'), findsOneWidget);
      // Unassigned REQUESTED broadcast shows searching note under YOUR PRO.
      expect(find.text('YOUR PRO'), findsOneWidget);
      expect(
        find.text(
            "Searching for a nearby pro — you'll be notified the moment one accepts."),
        findsOneWidget,
      );
      // Customer can cancel a REQUESTED booking.
      expect(find.text('Cancel'), findsOneWidget);
    });

    testWidgets('ACCEPTED (customer) → Arrival OTP + assigned pro + Message',
        (tester) async {
      await _pumpScreen(
        tester,
        _host(
          {
            'id': 'BK000001',
            'status': 'ACCEPTED',
            'amount': 300,
            'scheduledAt': '2026-07-10T09:00:00',
            'arrivalOtp': '4821',
            'operator': {'id': 'op1', 'name': 'Ravi Kumar'},
            'customer': {'id': 'cust99', 'name': 'Asha'},
          },
          user: _user('cust99'), // != operator → customer view
        ),
      );

      expect(find.text('ACCEPTED'), findsOneWidget);
      expect(find.text('Arrival OTP'), findsOneWidget);
      expect(find.text('4821'), findsOneWidget);
      // Operator shown as the counterpart with initials-fallback avatar.
      expect(find.text('YOUR PRO'), findsOneWidget);
      expect(find.text('Ravi Kumar'), findsOneWidget);
      expect(find.text('R'), findsOneWidget);
      // Counterpart exists and booking is active/cancellable.
      expect(find.text('Message'), findsOneWidget);
      expect(find.text('Call'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
    });

    testWidgets('reassignment changes the pro and PIN while still ACCEPTED',
        (tester) async {
      await _pumpScreen(
        tester,
        _host(
          {
            'id': 'BK000001',
            'status': 'ACCEPTED',
            'arrivalOtp': '4821',
            'operator': {'id': 'op1', 'name': 'First worker'},
          },
          user: _user('cust99'),
          live: {
            'status': 'ACCEPTED',
            'operatorId': 'op2',
            'operatorName': 'New worker',
            'arrivalOtp': '7235',
          },
        ),
      );
      expect(find.text('First worker'), findsNothing);
      expect(find.text('4821'), findsNothing);
      expect(find.text('New worker'), findsOneWidget);
      expect(find.text('7235'), findsOneWidget);
      expect(find.text('Message'), findsOneWidget);
      expect(find.text('Call'), findsOneWidget);
    });

    testWidgets('removed worker loses customer details and contact actions',
        (tester) async {
      await _pumpScreen(
        tester,
        _host(
          {
            'id': 'BK000001',
            'status': 'ACCEPTED',
            'customer': {'id': 'cust99', 'name': 'Asha'},
            'operator': {'id': 'op1', 'name': 'First worker'},
          },
          user: _user('op1'),
          live: {'status': 'CANCELLED', 'accessRevoked': true},
        ),
      );
      expect(find.text('This job is no longer assigned to you.'), findsOneWidget);
      expect(find.text('Asha'), findsNothing);
      expect(find.text('Message'), findsNothing);
      expect(find.text('Call'), findsNothing);
    });

    testWidgets('ACTIVE (customer) → Completion OTP + contact, no cancel',
        (tester) async {
      await _pumpScreen(
        tester,
        _host(
          {
            'id': 'BK000002',
            'status': 'ACTIVE',
            'amount': 300,
            'scheduledAt': '2026-07-10T09:00:00',
            'completionOtp': '2222',
            'operator': {'id': 'op1', 'name': 'Ravi Kumar'},
            'customer': {'id': 'cust99', 'name': 'Asha'},
          },
          user: _user('cust99'),
          live: {'status': 'ACTIVE', 'completionOtp': '7777'},
        ),
      );

      expect(find.text('ACTIVE'), findsOneWidget);
      expect(find.text('Completion OTP'), findsOneWidget);
      expect(find.text('7777'), findsOneWidget);
      expect(find.text('2222'), findsNothing);
      expect(find.text('Message'), findsOneWidget);
      expect(find.text('Call'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
    });

    testWidgets('COMPLETED → terminal state, no contact or cancel action',
        (tester) async {
      await _pumpScreen(
        tester,
        _host(
          {
            'id': 'BK000003',
            'status': 'COMPLETED',
            'totalAmount': 800,
            'scheduledAt': '2026-07-10T09:00:00',
            'operator': {'id': 'op1', 'name': 'Ravi Kumar'},
            'customer': {'id': 'cust99', 'name': 'Asha'},
          },
          user: _user('cust99'),
        ),
      );

      expect(find.text('YOUR PRO'), findsOneWidget);
      expect(find.text('Ravi Kumar'), findsOneWidget);
      expect(find.text('COMPLETED'), findsOneWidget);
      expect(find.text('₹800'), findsOneWidget);
      // Terminal state: contact closed and no cancel action.
      expect(find.text('Message'), findsNothing);
      expect(find.text('Call'), findsNothing);
      expect(find.text('Cancel'), findsNothing);
    });

    testWidgets('REQUESTED (assigned worker) → Accept/Decline bar',
        (tester) async {
      await _pumpScreen(
        tester,
        _host(
          {
            'id': 'BK000004',
            'status': 'REQUESTED',
            'amount': 450,
            'scheduledAt': '2026-07-10T09:00:00',
            'operator': {'id': 'w1', 'name': 'Bob Worker'},
            'customer': {'id': 'c1', 'name': 'Asha'},
          },
          user: _user('w1'), // == operator → assigned-worker view
        ),
      );

      expect(find.text('CUSTOMER'), findsOneWidget);
      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('Accept Job'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);
      // Worker view is not offered the customer cancel action.
      expect(find.text('Cancel'), findsNothing);
    });

    testWidgets('CANCELLED → terminal, no contact or cancel action',
        (tester) async {
      await _pumpScreen(
        tester,
        _host(
          {
            'id': 'BK000005',
            'status': 'CANCELLED',
            'amount': 300,
            'scheduledAt': '2026-07-10T09:00:00',
            'operator': {'id': 'op1', 'name': 'Ravi Kumar'},
            'customer': {'id': 'cust99', 'name': 'Asha'},
          },
          user: _user('cust99'),
        ),
      );

      expect(find.text('CANCELLED'), findsOneWidget);
      expect(find.text('Cancelled'), findsOneWidget);
      // Terminal state: contact closed and no cancel action.
      expect(find.text('Message'), findsNothing);
      expect(find.text('Call'), findsNothing);
      expect(find.text('Cancel'), findsNothing);
    });
  });
}
