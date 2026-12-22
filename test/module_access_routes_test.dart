import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/activity/activity_navigation.dart';
import 'package:gixbee/features/business/business_unit_dashboard.dart';
import 'package:gixbee/features/notifications/notifications_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/repositories/booking_repository.dart';
import 'package:gixbee/services/user_access.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/widgets/module_route.dart';

class _Restrictions extends UserAccessController {
  _Restrictions(this.initial);
  final Set<String> initial;
  @override
  UserAccess build() =>
      UserAccess(restrictions: {for (final key in initial) key: null});
  void blockOnly(String scope) =>
      state = UserAccess(restrictions: {scope: null});
}

void main() {
  testWidgets(
      'Activity links cannot bypass restrictions or mount protected pages',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        userAccessProvider
            .overrideWith(() => _Restrictions(accessModules.keys.toSet())),
        bookingRepositoryProvider
            .overrideWith((ref) => throw StateError('No booking lookup')),
      ],
      child: MaterialApp(
        home: Consumer(
            builder: (context, ref, _) => Scaffold(
                    body: Column(children: [
                  for (final (kind, extra) in [
                    ('job_application', <String, dynamic>{}),
                    ('hiring_request', <String, dynamic>{}),
                    ('rental_reservation', {'asOwner': true}),
                    ('event_quote', {'businessId': 'owner'}),
                    ('booking', {'asWorker': true}),
                    ('booking', {'asWorker': false}),
                  ])
                    TextButton(
                      onPressed: () => openActivityDetail(context, ref, {
                        'detail': {'kind': kind, 'id': 'id', 'extra': extra}
                      }),
                      child: Text('$kind ${extra['asWorker'] ?? ''}'.trim()),
                    )
                ]))),
      ),
    ));
    for (final (title, scope) in [
      ('job_application', 'find_job'),
      ('hiring_request', 'hire_service'),
      ('rental_reservation', 'business'),
      ('event_quote', 'business'),
      ('booking true', 'earn_hourly'),
      ('booking false', 'instant_help'),
    ]) {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.text('Access restricted'), findsOneWidget);
      expect(find.textContaining(accessModules[scope]!), findsOneWidget);
      expect(find.text('Contact support'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('revoking a worker route leaves the customer route available',
      (tester) async {
    final controller = _Restrictions({'instant_help'});
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(ProviderScope(
      overrides: [userAccessProvider.overrideWith(() => controller)],
      child: MaterialApp(navigatorKey: navigator, home: const Scaffold()),
    ));
    navigator.currentState!.push(ModuleRoute.booking(
        isWorker: true, builder: (_) => const Scaffold(body: Text('Working'))));
    await tester.pumpAndSettle();
    expect(find.text('Working'), findsOneWidget);
    controller.blockOnly('earn_hourly');
    await tester.pumpAndSettle();
    expect(find.text('Working'), findsNothing);
    expect(find.text('Access restricted'), findsOneWidget);
    navigator.currentState!.push(ModuleRoute.booking(
        isWorker: false,
        builder: (_) => const Scaffold(body: Text('Booking'))));
    await tester.pumpAndSettle();
    expect(find.text('Booking'), findsOneWidget);
  });

  testWidgets('Hire Service works independently of business management',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        userAccessProvider.overrideWith(() => _Restrictions({'business'})),
        hasUnreadNotificationsProvider.overrideWith((ref) async => false),
        myBusinessesProvider
            .overrideWith((ref) => throw StateError('No dashboard lookup')),
        hiringBusinessesProvider.overrideWith((ref) async => [
              Business(
                  id: 'one',
                  name: 'Example',
                  type: 'HIRING',
                  hiringProfile: const {'employerKind': 'DIRECT'},
                  ownerId: 'test',
                  status: 'VERIFIED'),
            ]),
      ],
      child: const MaterialApp(home: BusinessUnitDashboard.hiring()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Hire Employee'), findsOneWidget);
    expect(find.text('Hire Employee Status'), findsOneWidget);
    expect(find.text('Operators'), findsNothing);
    expect(find.text('Add more businesses'), findsNothing);
    expect(find.text('Add Business'), findsNothing);
    expect(find.text('Ownership transfers'), findsNothing);
  });
}
