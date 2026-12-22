import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/business/list_business_type_screen.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/shared/models/business.dart';

import '../../recording_journey_tracker.dart';

final _owned = Business(
  id: 'venue',
  name: 'Town Convention Centre',
  type: 'SERVICE',
  serviceType: 'HALL',
  ownerId: 'me',
  address: 'Thiruvalla, Kerala',
  status: 'VERIFIED',
);

Map<String, dynamic> _access(String id, String name, {bool pending = false}) =>
    {
      'businessId': id,
      'businessName': name,
      'businessType': 'SERVICE',
      'role': 'OPERATOR',
      'status': pending ? 'INVITED' : 'ACTIVE',
      'verified': true,
      'canManageSchedule': !pending,
      'canViewSchedule': !pending,
    };

class _Directory extends BusinessRepository {
  _Directory(this.access) : super(Dio());

  final List<Map<String, dynamic>> access;
  final answers = <(String, bool)>[];

  @override
  Future<List<Map<String, dynamic>>> listOperators(
          {String? businessId}) async =>
      [
        for (final row in access) {...row}
      ];

  @override
  Future<void> respondToOperatorInvite(String businessId,
      {required bool accept}) async {
    final row = access.singleWhere((item) => item['businessId'] == businessId);
    expect(row['status'], 'INVITED');
    answers.add((businessId, accept));
    access.remove(row);
    if (accept) access.add(_access(businessId, row['businessName'] as String));
  }
}

Future<ProviderContainer> _open(WidgetTester tester, _Directory directory,
    {bool owner = false,
    Size size = const Size(390, 1350),
    double scale = 1}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      businessRepositoryProvider.overrideWithValue(directory),
      myBusinessesProvider.overrideWith((ref) async => [if (owner) _owned]),
      myOperatorAccessProvider.overrideWith((ref) => directory.listOperators()),
      hasUnreadNotificationsProvider.overrideWith((ref) async => false),
      journeyTrackerProvider.overrideWithValue(RecordingJourneyTracker()),
    ],
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: const BusinessUnitDashboard(),
    ),
  ));
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)),
      listen: false);
}

final _all = find.byKey(const Key('business-tab-all'));
final _mine = find.byKey(const Key('business-tab-owned'));
final _operator = find.byKey(const Key('business-tab-operator'));
final _add = find.text('Add Business');
final _addMore = find.text('Add more businesses');

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void _noOwnerActions() {
  expect(find.byTooltip('Ownership transfers'), findsNothing);
  for (final label in ['Manage', 'Requests', 'Operators']) {
    expect(find.text(label), findsNothing, reason: label);
  }
}

void main() {
  testWidgets(
      'business header keeps Back, centred Gixbee, notifications and help',
      (tester) async {
    await _open(tester, _Directory([]),
        owner: true, size: const Size(320, 680));
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
        MaterialPageRoute<void>(builder: (_) => const BusinessUnitDashboard()));
    await tester.pumpAndSettle();

    final header = find.byType(AppBar);
    expect(find.byType(BackButton).hitTestable(), findsOneWidget);
    expect(
        tester.getCenter(find.text('Gixbee')).dx, tester.getCenter(header).dx);
    expect(tester.widget<AppBar>(header).actions, hasLength(2));
    final notifications = find.byTooltip('Notifications').hitTestable();
    final help = find.byTooltip('Help and support').hitTestable();
    expect(tester.getCenter(notifications).dy, tester.getCenter(help).dy);
    expect(tester.getCenter(notifications).dx,
        lessThan(tester.getCenter(help).dx));
    expect(find.byIcon(Icons.badge_outlined), findsNothing);
    expect(find.byTooltip('Operator access'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(navigator.canPop(), isFalse);
  });

  for (final size in [const Size(320, 568), const Size(390, 900)]) {
    testWidgets('All and My Business share the owner prompt at $size',
        (tester) async {
      await _open(tester, _Directory([]), owner: true, size: size);
      final description = find.text(
          'Register another business and manage all your bookings in one place.');
      final button = tester.getRect(_add);
      final scrollable = find.byType(Scrollable).first;

      Future<Rect> showPrompt() async {
        await tester.scrollUntilVisible(description, 150,
            scrollable: scrollable);
        await tester.pumpAndSettle();
        expect(_addMore.hitTestable(), findsOneWidget);
        expect(tester.getBottomLeft(description).dy, lessThan(button.top));
        expect(tester.getRect(_add), button);
        expect(_add.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        return tester.getRect(_addMore);
      }

      final allHeading = await showPrompt();
      await tester.scrollUntilVisible(_mine, -150, scrollable: scrollable);
      await _tap(tester, _mine);
      expect(await showPrompt(), allHeading);
    });
  }

  testWidgets('an invitation received on the entry picker opens All',
      (tester) async {
    final directory = _Directory([]);
    final container = await _open(tester, directory);
    expect(find.byType(ListBusinessTypeScreen), findsOneWidget);
    directory.access.add(_access('new', 'Catering', pending: true));
    container.invalidate(myOperatorAccessProvider);
    await tester.pumpAndSettle();
    expect(find.byType(ListBusinessTypeScreen), findsNothing);
    expect(_all, findsOneWidget);
    expect(_operator, findsOneWidget);
    expect(_mine, findsNothing);
    expect(_addMore, findsNothing);
    expect(find.text('1 Pending'), findsOneWidget);
    await _tap(tester, find.text('Decline'));
    expect(find.byType(ListBusinessTypeScreen), findsOneWidget);
    expect(_operator, findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('staff without a schedule grant cannot open a calendar',
      (tester) async {
    final directory = _Directory([
      {
        ..._access('shop', 'Stationery'),
        'businessType': 'SHOP',
        'role': 'CASHIER',
        'canManageSchedule': false,
        'canViewSchedule': false,
        'canRedeem': true,
      },
      {..._access('hall', 'Unverified hall'), 'verified': false},
    ]);
    await _open(tester, directory);
    await _tap(tester, _operator);
    expect(find.text('Accepted Operator Businesses (2)'), findsOneWidget);
    expect(find.text('Calendar'), findsNothing);
    expect(find.text('Bookings'), findsNothing);
    expect(find.byTooltip('Operator access'), findsNothing);
    expect(find.textContaining('in the top bar'), findsNothing);
    expect(find.text('Staff access starts once the business is verified.'),
        findsOneWidget);
    _noOwnerActions();
    await _tap(tester, find.text('Redeem coupon'));
    expect(find.text('Redeem coupon at Stationery'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
  });

  testWidgets('All groups distinct records and each tab keeps Add Business',
      (tester) async {
    final active = _access('city', 'City Events');
    final directory = _Directory([
      _access('caterer', 'David Catering', pending: true),
      active,
      {...active},
    ]);
    await _open(tester, directory, owner: true);
    final y = tester.getTopLeft(_add).dy;
    expect(find.text('1 Pending'), findsOneWidget);
    expect(find.text('City Events'), findsOneWidget);
    expect(find.text('Calendar'), findsNWidgets(2));
    expect(find.text('Bookings'), findsOneWidget);
    expect(tester.getTopLeft(_addMore).dy,
        greaterThan(tester.getBottomLeft(find.text('Bookings')).dy));
    final headings = [
      'Operator Requests',
      'My Businesses (1)',
      'Operator Businesses (1)',
    ].map((name) => tester.getTopLeft(find.text(name)).dy).toList();
    expect(headings[0], lessThan(headings[1]));
    expect(headings[1], lessThan(headings[2]));

    for (final tab in [_mine, _operator, _all]) {
      await _tap(tester, tab);
      expect(_addMore, tab == _operator ? findsNothing : findsOneWidget);
      expect(tester.getTopLeft(_add).dy, y);
      expect(_add.hitTestable(), findsOneWidget);
      await _tap(tester, _add);
      expect(find.byType(ListBusinessTypeScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(_owned.name),
          tab == _operator ? findsNothing : findsOneWidget);
      for (final text in [
        'David Catering',
        'Operator Requests',
        'City Events'
      ]) {
        expect(find.text(text), tab == _mine ? findsNothing : findsOneWidget);
      }
      if (tab == _operator) {
        _noOwnerActions();
        expect(find.text('Accepted Operator Businesses (1)'), findsOneWidget);
      } else {
        expect(find.byTooltip('Ownership transfers'), findsOneWidget);
        expect(find.text('Manage'), findsOneWidget);
        expect(find.text('Requests'), findsOneWidget);
      }
    }
    expect(directory.answers, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invitation alone opens All and can be accepted inline',
      (tester) async {
    final directory = _Directory([_access('one', 'First', pending: true)]);
    await _open(tester, directory);
    expect(_all, findsOneWidget);
    expect(_mine, findsNothing);
    _noOwnerActions();
    expect(find.descendant(of: _operator, matching: find.text('1')),
        findsOneWidget);
    expect(find.text('Calendar'), findsNothing);
    expect(find.text('Bookings'), findsNothing);
    await _tap(tester, find.text('Accept'));
    expect(directory.answers, [('one', true)]);
    expect(find.text('Invitation accepted.'), findsOneWidget);
    expect(find.text('Operator Requests'), findsNothing);
    expect(
        find.descendant(of: _operator, matching: find.text('1')), findsNothing);
    expect(find.text('Operator Businesses (1)'), findsOneWidget);
    await _tap(tester, _operator);
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Calendar'), findsOneWidget);
    expect(find.text('Bookings'), findsOneWidget);
    _noOwnerActions();
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('declining requests updates the count and removes the last tab',
      (tester) async {
    final directory = _Directory([
      _access('one', 'First', pending: true),
      _access('two', 'Second', pending: true),
    ]);
    await _open(tester, directory);
    await _tap(tester, _operator);
    expect(find.text('2 Pending'), findsOneWidget);
    await _tap(tester, find.text('Decline').last);
    expect(directory.answers, [('two', false)]);
    expect(find.text('1 Pending'), findsOneWidget);
    expect(find.text('Second'), findsNothing);
    expect(find.text('Bookings'), findsNothing);
    await _tap(tester, find.text('Decline'));
    expect(directory.answers, [('two', false), ('one', false)]);
    expect(_operator, findsNothing);
    expect(find.byType(ListBusinessTypeScreen), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('incoming invites and revocations update an open owner dashboard',
      (tester) async {
    final directory = _Directory([]);
    final container = await _open(tester, directory, owner: true);
    expect(_operator, findsNothing);
    directory.access.add(_access('new', 'New invitation', pending: true));
    container.invalidate(myOperatorAccessProvider);
    await tester.pumpAndSettle();
    await _tap(tester, _operator);
    await _tap(tester, find.text('Accept'));
    expect(find.text('Accepted Operator Businesses (1)'), findsOneWidget);
    directory.access.clear();
    container.invalidate(myOperatorAccessProvider);
    await tester.pumpAndSettle();
    expect(_operator, findsNothing);
    expect(find.text('New invitation'), findsNothing);
    expect(find.text(_owned.name), findsOneWidget);
    expect(_add.hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
      'refresh drops revoked and declined records without hiding owners',
      (tester) async {
    final directory = _Directory([
      _access('active', 'Former assignment'),
      _access('request', 'Pending assignment', pending: true),
    ]);
    await _open(tester, directory, owner: true);
    await _tap(tester, _operator);
    expect(find.text('Bookings'), findsOneWidget);
    expect(find.text('Accept'), findsOneWidget);
    directory.access[0]['status'] = 'REVOKED';
    directory.access[1]['status'] = 'DECLINED';
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    await refresh;
    expect(_operator, findsNothing);
    expect(find.text('Bookings'), findsNothing);
    expect(find.text('Accept'), findsNothing);
    expect(find.text(_owned.name), findsOneWidget);
    expect(_add.hitTestable(), findsOneWidget);
  });

  testWidgets('active access alone keeps every card reachable on small screens',
      (tester) async {
    final directory = _Directory([
      for (var i = 1; i <= 4; i++)
        _access('venue-$i', 'Regional wedding and catering centre $i'),
    ]);
    await _open(tester, directory, size: const Size(320, 680), scale: 1.5);
    expect(_mine, findsNothing);
    await _tap(tester, _operator);
    expect(find.text('Accepted Operator Businesses (4)'), findsOneWidget);
    expect(find.text('Operator Requests'), findsNothing);
    final y = tester.getTopLeft(_add).dy;
    final last = find.text('Regional wedding and catering centre 4');
    await tester.scrollUntilVisible(last, 250,
        scrollable: find
            .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down)
            .first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Bookings').last);
    await tester.pumpAndSettle();
    expect(find.text('Bookings').last.hitTestable(), findsOneWidget);
    expect(_add.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(_add).dy, y);
    _noOwnerActions();
    expect(tester.takeException(), isNull);
  });
}
