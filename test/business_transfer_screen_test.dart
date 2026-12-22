import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_transfer_screen.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart'
    show myOperatorAccessProvider;
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/models/user.dart';

const _transfers = '/businesses/ownership-transfers';
const _start = '/businesses/unit/transfer';
const _transfer = '$_transfers/move';
final _unit = Business(
  id: 'unit',
  name: 'Lotus Rentals',
  type: 'RENTAL',
  ownerId: 'owner',
  status: 'VERIFIED',
);

class _TransferApi {
  _TransferApi({this.status, this.outgoing = false, this.ready = false});

  String? status;
  DateTime? resendAvailableAt =
      DateTime.now().toUtc().subtract(const Duration(minutes: 1));
  final bool outgoing;
  final bool ready;
  final requests = <RequestOptions>[];

  List<RequestOptions> get posts =>
      requests.where((r) => r.method == 'POST').toList();

  Map<String, dynamic> get row {
    final now = DateTime.now().toUtc();
    return {
      'id': 'move',
      'businessId': _unit.id,
      'businessName': _unit.name,
      'businessType': _unit.type,
      'direction': outgoing ? 'OUTGOING' : 'INCOMING',
      'status': status,
      'createdAt': now.subtract(const Duration(days: 2)).toIso8601String(),
      'expiresAt': now.add(const Duration(days: 2)).toIso8601String(),
      'updatedAt': now.toIso8601String(),
      'phoneHint': '•••• 3210',
      if (status == 'PENDING_OTP')
        'otpExpiresAt': now.add(const Duration(minutes: 5)).toIso8601String(),
      'resendAvailableAt': resendAvailableAt?.toIso8601String(),
      if (status == 'HOLD')
        'holdUntil':
            now.add(Duration(hours: ready ? -1 : 24)).toIso8601String(),
      'canComplete': status == 'HOLD' && ready && !outgoing,
    };
  }

  // Keep subsequent reads in sync with the last successful mutation.
  Object reply(RequestOptions request) {
    if (request.method == 'GET') {
      return {
        'items': [if (status != null) row],
        'hasMore': false,
        'canStart': outgoing && status == null,
      };
    }
    status = switch (request.path) {
      _start || '$_transfer/resend' => 'PENDING_OTP',
      '$_transfer/verify' => 'PENDING_ACCEPTANCE',
      '$_transfer/accept' => 'HOLD',
      '$_transfer/decline' => 'DECLINED',
      '$_transfer/cancel' => 'CANCELLED',
      '$_transfer/complete' => 'COMPLETED',
      _ => throw StateError('Unexpected request: ${request.path}'),
    };
    return row;
  }
}

Future<void> _open(
  WidgetTester tester,
  _TransferApi api, {
  Widget screen = const BusinessTransferScreen(),
  List<Business> owned = const [],
  String? postError,
  String? userId,
  List<AppNotification> inbox = const [],
  VoidCallback? onDashboardLoad,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
    api.requests.add(request);
    if (request.method == 'POST' && postError != null) {
      handler.reject(DioException(
        requestOptions: request,
        type: DioExceptionType.badResponse,
        response: Response(
          requestOptions: request,
          statusCode: 409,
          data: {'message': postError},
        ),
      ));
      return;
    }
    handler
        .resolve(Response(requestOptions: request, data: api.reply(request)));
  }));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(dio),
      myOperatorAccessProvider.overrideWith((ref) async => []),
      currentUserProvider.overrideWith(
          (_) => userId == null ? null : User(id: userId, phone: 'test')),
      notificationsProvider.overrideWith((_) async => inbox),
      myBusinessesProvider.overrideWith((ref) async {
        onDashboardLoad?.call();
        return owned;
      }),
      hasUnreadNotificationsProvider.overrideWith((ref) async => false),
    ],
    child: MaterialApp(home: screen),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a transfer alert opens incoming requests from the inbox',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = _TransferApi(status: 'PENDING_ACCEPTANCE');
    await _open(tester, api,
        screen: const NotificationsScreen(),
        userId: 'recipient',
        inbox: [
          AppNotification(
            id: 'alert',
            title: 'Business ownership transfer',
            type: 'business_transfer',
            body: 'Review a new ownership transfer in Business.',
            timestamp: DateTime.now(),
          ),
        ]);
    await _tap(tester, 'Business ownership transfer');
    expect(api.requests.single.path, _transfers);
    expect(
        api.requests.single.queryParameters.containsKey('businessId'), isFalse);
    expect(find.text('Accept'), findsOneWidget);
    expect(find.text('Send OTP'), findsNothing);
    expect(api.posts, isEmpty);
  });

  testWidgets(
      'a push tap filters by business and foreground updates reload '
      'the dashboard and open list without navigating', (tester) async {
    final api = _TransferApi(status: 'PENDING_ACCEPTANCE');
    var loads = 0;
    late VoidCallback deliver;
    await _open(tester, api,
        userId: 'recipient',
        onDashboardLoad: () => loads++,
        screen: Consumer(builder: (context, ref, _) {
          ref.watch(myBusinessesProvider);
          Future<void> push(bool tap) => handleBusinessTransferNotification(
                context,
                ref,
                fromUserGesture: tap,
                businessId: _unit.id,
              );
          deliver = () => push(false);
          return Scaffold(
            body: TextButton(
              onPressed: () => push(true),
              child: const Text('Open push'),
            ),
          );
        }));
    expect(loads, 1);
    await _tap(tester, 'Open push');
    expect(api.requests.single.queryParameters['businessId'], _unit.id);
    expect(find.text('Accept'), findsOneWidget);
    expect(loads, 2);
    api.status = 'CANCELLED';
    deliver();
    await tester.pumpAndSettle();
    expect(api.requests, hasLength(2));
    expect(api.requests.last.queryParameters['businessId'], _unit.id);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);
    expect(api.posts, isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Open push'), findsOneWidget);
    // Riverpod pauses the dashboard's subscription while the list covers it.
    expect(loads, 3);
  });

  testWidgets(
      'verified owner starts and verifies a transfer from the unit menu',
      (tester) async {
    final api = _TransferApi(outgoing: true);
    await _open(tester, api,
        screen: const BusinessUnitDashboard(), owned: [_unit]);
    await tester.tap(find.byTooltip('More actions for Lotus Rentals'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Transfer ownership');
    expect(api.requests.single.path, _transfers);
    expect(api.requests.single.queryParameters['businessId'], _unit.id);

    final input = find.byType(TextField);
    await tester.enterText(input, '123');
    await _tap(tester, 'Send OTP');
    expect(find.text('Enter a valid 10-digit Indian mobile number.'),
        findsOneWidget);
    expect(api.posts, isEmpty);
    await tester.enterText(input, '+91 98765-43210');
    await _tap(tester, 'Send OTP');
    expect(api.posts.single.path, _start);
    expect(api.posts.single.data, {'phone': '9876543210'});
    expect(find.text('Verify ownership'), findsOneWidget);
    expect(find.textContaining('•••• 3210'), findsOneWidget);
    expect(find.textContaining('9876543210'), findsNothing);
    expect(find.textContaining('+91 98765-43210'), findsNothing);

    expect(tester.widget<TextField>(input).obscureText, isTrue);
    await tester.enterText(input, '123');
    await _tap(tester, 'Verify OTP');
    expect(find.text('Enter the 6-digit OTP.'), findsOneWidget);
    expect(api.posts, hasLength(1));
    await tester.enterText(input, '012345');
    await _tap(tester, 'Verify OTP');
    expect(find.text('Confirm that you understand what will change.'),
        findsOneWidget);
    expect(api.posts, hasLength(1));
    await _tap(tester, 'I understand what will change');
    await _tap(tester, 'Verify OTP');
    expect(api.posts.last.path, '$_transfer/verify');
    expect(api.posts.last.data, {'otp': '012345'});
    expect(find.text('Awaiting acceptance'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);
    expect(find.text('Cancel transfer'), findsOneWidget);
    expect(input, findsNothing);
  });

  testWidgets('owner can request another OTP on a pending transfer',
      (tester) async {
    final api = _TransferApi(status: 'PENDING_OTP', outgoing: true);
    await _open(tester, api, screen: BusinessTransferScreen(business: _unit));
    expect(find.text('Send OTP'), findsNothing);
    await _tap(tester, 'Resend OTP');
    expect(api.posts.single.path, '$_transfer/resend');
    expect(find.text('Verify ownership'), findsOneWidget);
  });

  testWidgets('no more codes can be requested after the last send',
      (tester) async {
    final api = _TransferApi(status: 'PENDING_OTP', outgoing: true)
      ..resendAvailableAt = null;
    await _open(tester, api, screen: BusinessTransferScreen(business: _unit));
    final resend = find.widgetWithText(OutlinedButton, 'Resend OTP');
    expect(tester.widget<OutlinedButton>(resend).onPressed, isNull);
    expect(find.textContaining('All three codes'), findsOneWidget);
    expect(find.text('Cancel transfer'), findsOneWidget);
  });

  testWidgets('resend stays disabled until the server cooldown ends',
      (tester) async {
    final api = _TransferApi(status: 'PENDING_OTP', outgoing: true)
      ..resendAvailableAt =
          DateTime.now().toUtc().add(const Duration(minutes: 2));
    await _open(tester, api, screen: BusinessTransferScreen(business: _unit));
    final resend = find.widgetWithText(OutlinedButton, 'Resend OTP');
    expect(tester.widget<OutlinedButton>(resend).onPressed, isNull);
    await _tap(tester, 'Resend OTP');
    expect(api.posts, isEmpty);
    await tester.pump(const Duration(minutes: 3));
    expect(tester.widget<OutlinedButton>(resend).onPressed, isNotNull);
  });

  testWidgets(
      'failed completion reloads the server state without changing ownership',
      (tester) async {
    final api = _TransferApi(status: 'HOLD', ready: true);
    const message = 'The owner already cancelled this transfer.';
    var changes = 0;
    await _open(tester, api,
        screen: BusinessTransferScreen(onChanged: () => changes++),
        postError: message);
    await _tap(tester, 'Complete transfer');
    api.status = 'CANCELLED';
    await _tap(tester, 'Confirm');
    expect(api.posts.single.path, '$_transfer/complete');
    expect(api.requests.last.method, 'GET');
    expect(changes, 0);
    expect(find.text(message), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Complete transfer'), findsNothing);
    await tester.tap(find.byTooltip('Refresh transfers'));
    await tester.pumpAndSettle();
    expect(find.text(message), findsNothing);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(api.posts, hasLength(1));
  });

  testWidgets(
      'recipient without a business can accept and cancel during the hold',
      (tester) async {
    final api = _TransferApi(status: 'PENDING_ACCEPTANCE');
    await _open(tester, api, screen: const BusinessUnitDashboard());
    expect(find.text('Choose your business type'), findsOneWidget);
    await _tap(tester, 'Ownership transfers');
    expect(api.requests.single.path, _transfers);
    expect(
        api.requests.single.queryParameters.containsKey('businessId'), isFalse);
    expect(find.text(_unit.name), findsOneWidget);
    expect(find.text('Send OTP'), findsNothing);
    await _tap(tester, 'Accept');
    expect(api.posts, isEmpty);
    await _tap(tester, 'Confirm');
    expect(api.posts.single.path, '$_transfer/accept');
    expect(find.text('24-hour hold'), findsOneWidget);
    expect(find.textContaining('Hold ends '), findsOneWidget);
    expect(find.text('Complete transfer'), findsNothing);
    await _tap(tester, 'Cancel transfer');
    expect(api.posts, hasLength(1));
    await _tap(tester, 'Confirm');
    expect(api.posts.last.path, '$_transfer/cancel');
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Cancel transfer'), findsNothing);
  });

  testWidgets('declining moves the invitation to read-only history',
      (tester) async {
    final api = _TransferApi(status: 'PENDING_ACCEPTANCE');
    await _open(tester, api);
    await _tap(tester, 'Decline');
    expect(api.posts, isEmpty);
    await _tap(tester, 'Confirm');
    expect(api.posts.single.path, '$_transfer/decline');
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Declined'), findsOneWidget);
    expect(find.text('Accept'), findsNothing);
    expect(find.text('Decline'), findsNothing);
  });

  testWidgets('current owner cannot complete even when the hold has elapsed',
      (tester) async {
    final api = _TransferApi(status: 'HOLD', outgoing: true, ready: true);
    await _open(tester, api, screen: BusinessTransferScreen(business: _unit));
    expect(find.text('Complete transfer'), findsNothing);
    await _tap(tester, 'Cancel transfer');
    await _tap(tester, 'Confirm');
    expect(api.posts.single.path, '$_transfer/cancel');
    expect(find.text('Cancelled'), findsOneWidget);
  });

  testWidgets('recipient must confirm completion and the dashboard is notified',
      (tester) async {
    final api = _TransferApi(status: 'HOLD', ready: true);
    var changes = 0;
    await _open(tester, api,
        screen: BusinessTransferScreen(onChanged: () => changes++));
    expect(find.text('Ready to complete'), findsOneWidget);
    await _tap(tester, 'Complete transfer');
    await _tap(tester, 'Back');
    expect(api.posts, isEmpty);
    expect(changes, 0);
    await _tap(tester, 'Complete transfer');
    await _tap(tester, 'Confirm');
    expect(api.posts.single.path, '$_transfer/complete');
    expect(changes, 1);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Complete transfer'), findsNothing);
    expect(find.text('Cancel transfer'), findsNothing);
  });
}
