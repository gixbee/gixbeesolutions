import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_operators_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import 'service_subscription_fixture.dart';

const _accessPath = '/businesses/my-operator-access';
const _staffPath = '/businesses/unit/operators';

BusinessOperatorsScreen _owner(String type) => BusinessOperatorsScreen(
      business: Business(
        id: 'unit',
        ownerId: 'owner',
        name: 'Test unit',
        status: 'VERIFIED',
        type: type,
      ),
    );

Map<String, dynamic> _access(String type, String role,
        {String status = 'ACTIVE', bool verified = true}) =>
    {
      'businessId': 'unit',
      'businessName': 'Test unit',
      'businessType': type,
      'role': role,
      'status': status,
      'verified': verified,
    };

Future<List<RequestOptions>> _open(
  WidgetTester tester,
  Widget screen,
  Object Function(RequestOptions) reply, {
  double width = 420,
}) async {
  await tester.binding.setSurfaceSize(Size(width, 1000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final requests = <RequestOptions>[];
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
    if (options.path == '/businesses/unit/service-subscription') {
      return handler.resolve(Response(requestOptions: options,
          data: servicePlanFixture('PRO')..remove('expiresAt')));
    }
    requests.add(options);
    handler.resolve(Response(requestOptions: options, data: reply(options)));
  }));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      businessRepositoryProvider.overrideWithValue(BusinessRepository(dio)),
    ],
    child: MaterialApp(home: screen),
  ));
  await tester.pumpAndSettle();
  return requests;
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('operator cards pair each registered number with its own account',
      (tester) async {
    final requests = await _open(tester, _owner('SERVICE'), (request) {
      if (request.method == 'DELETE') return {'status': 'REMOVED'};
      return [
        {
          'userId': 'first',
          'name': 'Abraham Paul',
          'role': 'OPERATOR',
          'status': 'INVITED',
          'phoneNumber': '+919876543210',
        },
        {
          'userId': 'second',
          'name': 'Abraham Paul',
          'role': 'OPERATOR',
          'status': 'INVITED',
          'phoneNumber': '9847012345',
        },
        {
          'userId': 'manager',
          'name': 'Sara',
          'role': 'MANAGER',
          'status': 'ACTIVE',
          'phoneNumber': '919123456789',
        },
      ];
    }, width: 320);

    expect(requests.single.path, _staffPath);
    expect(find.text('Abraham Paul'), findsNWidgets(2));
    expect(find.text('Operator · Invited'), findsNWidgets(2));
    expect(find.text('Edit role'), findsNWidgets(3));
    expect(find.text('Cancel'), findsNWidgets(2));
    expect(find.text('Remove'), findsOneWidget);
    expect(find.byIcon(Icons.call), findsNothing);
    expect(find.byIcon(Icons.phone), findsNothing);
    expect(find.text('Call'), findsNothing);
    for (final entry in const {
      'first': '+91 98765 43210',
      'second': '+91 98470 12345',
      'manager': '+91 91234 56789',
    }.entries) {
      final card = find.byKey(ValueKey(entry.key));
      final number =
          find.descendant(of: card, matching: find.text(entry.value));
      final status = find.descendant(
        of: card,
        matching: find.text(
            entry.key == 'manager' ? 'Manager · Active' : 'Operator · Invited'),
      );
      expect(number, findsOneWidget);
      expect(tester.getTopLeft(number).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(status).dy));
    }
    expect(tester.takeException(), isNull);
    await _tap(tester, 'Cancel');
    await _tap(tester, 'Cancel invitation');
    expect(requests.singleWhere((r) => r.method == 'DELETE').path,
        '$_staffPath/second');
  });

  testWidgets('shop invites use registered mobile numbers and shop roles only',
      (tester) async {
    var invited = false;
    final requests = await _open(tester, _owner('SHOP'), (request) {
      if (request.path == '/businesses/unit/subscription') {
        return {
          'planCode': 'STARTER',
          'status': 'ACTIVE',
          'usage': {
            'liveOffers': 0,
            'dailyBatches': 0,
            'activeOperators': 0,
            'pendingOperators': invited ? 1 : 0,
          },
          'plans': [
            {
              'code': 'STARTER',
              'pricePaise': 19900,
              'validityDays': 30,
              'dailyBatches': 1,
              'couponsPerBatch': 20,
              'operators': 1,
            },
          ],
        };
      }
      if (request.method == 'POST') {
        invited = true;
        return {'status': 'INVITED'};
      }
      if (request.method == 'DELETE') {
        invited = false;
        return {'status': 'REMOVED'};
      }
      return [
        if (invited)
          {
            'userId': 'staff',
            'name': 'Sam',
            'role': 'CASHIER',
            'status': 'INVITED'
          }
      ];
    }, width: 320);
    expect(requests.map((r) => r.path), contains(_staffPath));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.text('Manager'), findsWidgets);
    expect(find.text('Operator'), findsNothing);
    expect(find.text('Trainer'), findsNothing);
    await _tap(tester, 'Cashier');
    await tester.enterText(find.byType(TextField), '+91 98765-43210');
    await _tap(tester, 'Send in-app invitation');
    final invite = requests.singleWhere((r) => r.method == 'POST');
    expect(invite.path, _staffPath);
    expect(invite.data, {'role': 'CASHIER', 'phone': '9876543210'});
    expect(find.text('Upgrade to Pro'), findsOneWidget);
    expect(find.text('Send in-app invitation'), findsNothing);
    expect(find.text('Sam'), findsOneWidget);
    expect(find.text('Mobile number unavailable'), findsOneWidget);
    expect(find.text('+91 98765 43210'), findsNothing);
    await _tap(tester, 'Cancel');
    expect(requests.any((r) => r.method == 'DELETE'), isFalse);
    await _tap(tester, 'Cancel invitation');
    expect(requests.singleWhere((r) => r.method == 'DELETE').path,
        '$_staffPath/staff');
    expect(find.text('Sam'), findsNothing);
    expect(find.text('Send in-app invitation'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'owners can change a role and revoke active access after confirmation',
      (tester) async {
    var role = 'OPERATOR';
    var active = true;
    final requests = await _open(tester, _owner('SERVICE'), (request) {
      if (request.method == 'PATCH') {
        role = request.data['role'] as String;
        return {'role': role, 'status': 'ACTIVE'};
      }
      if (request.method == 'DELETE') {
        active = false;
        return {'status': 'REMOVED'};
      }
      return [
        if (active)
          {'userId': 'staff', 'name': 'Sam', 'role': role, 'status': 'ACTIVE'}
      ];
    });
    await _tap(tester, 'Edit role');
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await _tap(tester, 'Trainer');
    await _tap(tester, 'Save changes');
    final edit = requests.singleWhere((r) => r.method == 'PATCH');
    expect(edit.path, '$_staffPath/staff');
    expect(edit.data, {'role': 'TRAINER'});
    expect(find.text('Trainer · Active'), findsOneWidget);
    await _tap(tester, 'Remove');
    await _tap(tester, 'Back');
    expect(active, isTrue);
    await _tap(tester, 'Remove');
    await _tap(tester, 'Remove operator');
    expect(requests.singleWhere((r) => r.method == 'DELETE').path,
        '$_staffPath/staff');
    expect(find.text('Sam'), findsNothing);
  });

  for (final accept in [true, false]) {
    final action = accept ? 'Accept' : 'Decline';
    testWidgets('$action refreshes access and only accepted staff get actions',
        (tester) async {
      bool? answer;
      final requests =
          await _open(tester, const OperatorAccessScreen(), (request) {
        if (request.method == 'PATCH') {
          answer = request.data['accept'] as bool;
          return {'status': answer! ? 'ACTIVE' : 'DECLINED'};
        }
        return [
          if (answer == null) _access('HIRING', 'OPERATOR', status: 'INVITED'),
          if (answer == true)
            {..._access('HIRING', 'OPERATOR'), 'canManageHiring': true},
        ];
      });
      expect(requests.single.path, _accessPath);
      expect(find.text('Hiring requests'), findsNothing);
      await _tap(tester, action);
      final edit = requests.singleWhere((r) => r.method == 'PATCH');
      expect(edit.path, '/businesses/unit/operator-invitation');
      expect(edit.data, {'accept': accept});
      expect(requests.last.path, _accessPath);
      expect(find.text('Accept'), findsNothing);
      expect(find.text('Decline'), findsNothing);
      expect(
          find.text('Hiring requests'), accept ? findsOneWidget : findsNothing);
      expect(find.text('Rental items and requests'), findsNothing);
      expect(find.text('Redeem coupon'), findsNothing);
    });
  }

  testWidgets('each assignment exposes only its delegated actions',
      (tester) async {
    await _open(
        tester,
        const OperatorAccessScreen(),
        (_) => [
              {..._access('RENTAL', 'MANAGER'), 'canManageRentals': true},
              {
                ..._access('SHOP', 'CASHIER'),
                'businessId': 'shop',
                'canRedeem': true
              },
              {
                ..._access('SERVICE', 'HALL_OPERATOR'),
                'businessId': 'venue',
                'hallId': 'hall',
                'hallName': 'Main hall',
              },
              {
                ..._access('HIRING', 'MANAGER', verified: false),
                'businessId': 'hire'
              },
            ]);
    expect(find.text('Rental items and requests'), findsOneWidget);
    expect(find.text('Redeem coupon'), findsOneWidget);
    expect(find.text('Hall calendar and enquiries'), findsOneWidget);
    expect(find.text('Calendar and bookings'), findsNothing);
    expect(find.text('Hiring requests'), findsNothing);
  });

  testWidgets('a trainer can see the schedule without calendar write controls',
      (tester) async {
    final requests =
        await _open(tester, const OperatorAccessScreen(), (request) {
      if (request.path == _accessPath) {
        return [
          {
            ..._access('SERVICE', 'TRAINER'),
            'canViewSchedule': true,
            'canManageSchedule': false,
          }
        ];
      }
      return {
        'bookings': [],
        'offlineDays': ['2099-07-01'],
        'releasableDays': ['2099-07-01'],
        'outsideBookings': true,
        'canManageSchedule': false,
      };
    }, width: 320);
    await _tap(tester, 'Calendar and bookings');
    expect(requests.last.path, '/businesses/unit/operator-schedule');
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('View only'), findsOneWidget);
    for (final label in ['Block a day', 'Release', 'Outside bookings']) {
      expect(find.text(label), findsNothing);
    }
    expect(requests.every((r) => r.method == 'GET'), isTrue);
  });

  testWidgets('refresh drops stale write permissions and back reloads access',
      (tester) async {
    var canManage = true;
    var removed = false;
    final requests =
        await _open(tester, const OperatorAccessScreen(), (request) {
      if (request.path == _accessPath) {
        return [
          if (!removed)
            {..._access('SERVICE', 'MANAGER'), 'canManageSchedule': true},
        ];
      }
      return {
        'bookings': [],
        'offlineDays': [],
        'releasableDays': [],
        'canManageSchedule': canManage,
      };
    });
    await _tap(tester, 'Calendar and bookings');
    expect(find.text('Block a day'), findsOneWidget);
    canManage = false;
    await tester.tap(find.byTooltip('Refresh schedule'));
    await tester.pumpAndSettle();
    expect(find.text('Block a day'), findsNothing);
    expect(find.text('View only'), findsOneWidget);
    removed = true;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(requests.last.path, _accessPath);
    expect(find.text('Calendar and bookings'), findsNothing);
  });
}
