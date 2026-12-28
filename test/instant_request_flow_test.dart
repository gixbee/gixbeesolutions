import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/booking/instant_help_screen.dart';
import 'package:gixbee/features/booking/instant_request_screen.dart';
import 'package:gixbee/features/booking/location_pin_screen.dart';
import 'package:gixbee/features/jobs/pro_skill_provider.dart';
import 'package:gixbee/features/jobs/pro_skill_taxonomy.dart';
import 'package:gixbee/repositories/addresses_repository.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/booking_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/shared/widgets/gx_button.dart';
import 'package:gixbee/theme.dart';

import 'recording_journey_tracker.dart';

class _Request {
  _Request(this.tester, {this.trade = 'Electrician'});

  final WidgetTester tester;
  final String trade;
  final journey = RecordingJourneyTracker();
  final sent = <Map<String, dynamic>>[];
  final nearby = <Map<String, dynamic>>[];
  bool active = true;
  List<ProSkill> skills = const [
    ProSkill('switch-id', 'Switch repair', 'Replace a damaged switch'),
    ProSkill('light-id', 'Light fitting', 'Install a ceiling light'),
  ];

  Future<void> open({Widget? home}) async {
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
        if (request.method == 'POST' && request.path == '/bookings/instant') {
          sent.add(Map<String, dynamic>.from(request.data as Map));
          handler.resolve(
              Response(requestOptions: request, data: {'notified': 0}));
        } else {
          if (request.path == '/workers/nearby') {
            nearby.add(request.queryParameters);
          }
          handler.resolve(Response(requestOptions: request, data: <dynamic>[]));
        }
      }));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        journeyTrackerProvider.overrideWithValue(journey),
        currentUserProvider.overrideWith((ref) async => null),
        myAddressesProvider.overrideWith((ref) async => []),
        selectedLocationProvider.overrideWith(
            (ref) => (lat: 12.97, lng: 77.59, address: 'Browsing city')),
        bookingRepositoryProvider.overrideWithValue(BookingRepository(dio)),
        workerRepositoryProvider.overrideWithValue(WorkerRepository(dio)),
        nearbyCountsProvider.overrideWith((ref) async => {}),
        proTradesProvider.overrideWith((ref) async =>
            active ? [ProTrade(trade, Icons.build)] : <ProTrade>[]),
        subSkillsProvider(trade).overrideWith((ref) async => skills),
      ],
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(extensions: const [GxColors.dark]),
        home: home ?? InstantRequestScreen(skill: trade),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  NavigatorState get navigator =>
      tester.state<NavigatorState>(find.byType(Navigator).first);

  bool get canContinue =>
      tester
          .widget<GxButton>(find.widgetWithText(GxButton, 'Continue'))
          .onTap !=
      null;

  Future<void> showSkills() async {
    await tap('Continue');
    navigator.pop(const PinnedLocation(
        lat: 12.98, lng: 77.6, address: 'Home, confirmed pin'));
    await tester.pumpAndSettle();
    await tap('Continue');
    expect(find.text('Select skill(s)'), findsOneWidget);
    expect(find.text('LABOUR ONLY · HOURLY'), findsOneWidget);
    expect(canContinue, isFalse);
  }

  Future<void> review() async {
    await tap('Continue');
    await tap('English');
    await tap('Continue');
    expect(sent, isEmpty);
    await tap('Review request');
    expect(sent, isEmpty);
  }
}

void main() {
  testWidgets(
      'Instant Help ends once at skill confirmation and omits issue text',
      (tester) async {
    final form = _Request(tester);
    await form.open(home: const InstantHelpScreen());
    await form.tap('Electrician');
    await form.showSkills();
    await form.tap('Other');
    expect(form.canContinue, isFalse);
    await tester.enterText(find.byType(TextField), 'Private description');
    await tester.pump();
    await form.tap('Continue');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await form.tap('Switch repair');
    await form.tap('Continue');
    final calls = form.journey.calls;
    expect(calls.every((e) => e.module == 'instant_help' && !e.failed), isTrue);
    expect(calls.map((e) => e.event), [
      'entered',
      'registration_started',
      'skills_viewed',
      'skill_selected',
      'skills_completed',
    ]);
    expect(calls.map((e) => e.selection).whereType<String>(),
        ['Electrician', 'OTHER']);
  });

  test('a lost response reuses the request key, a changed or new form does not',
      () {
    final form = InstantRequestAttempt();
    final request = {
      'skill': 'Mechanic',
      'amount': 200,
      'subSkillIds': ['a']
    };
    final id = form.keyFor(request);
    expect(form.keyFor({...request}), id);
    expect(InstantRequestAttempt().keyFor(request), isNot(id));
    expect(
        form.keyFor({
          ...request,
          'subSkillIds': ['b']
        }),
        isNot(id));
    expect(form.keyFor({...request, 'amount': 250}), isNot(id));
  });

  testWidgets('mapped skills filter nearby pros and are sent after review',
      (tester) async {
    final form = _Request(tester);
    await form.open();
    await form.tap('Continue');
    expect(find.byType(LocationPinScreen), findsOneWidget);
    form.navigator.pop();
    await tester.pumpAndSettle();
    expect(form.sent, isEmpty);
    await form.showSkills();
    expect(find.text('No skill selected yet'), findsOneWidget);
    expect(find.text('Replace a damaged switch'), findsOneWidget);
    await form.tap('Switch repair');
    await form.tap('Light fitting');
    expect(find.text('2 selected'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '  Back room  ');
    await form.review();
    expect(form.journey.calls.map((e) => e.selection).whereType<String>(),
        ['Electrician', 'switch-id', 'light-id']);
    expect(form.nearby.single['subSkillIds'], 'switch-id,light-id');
    expect(find.text('Your offered rate: ₹250 / hour'), findsOneWidget);
    expect(find.text('Home, confirmed pin'), findsOneWidget);
    expect(
        find.text('Switch repair, Light fitting\nBack room'), findsOneWidget);
    await form.tap('Confirm and find a professional');
    final sent = form.sent.single;
    expect(sent['clientRequestId'], isNotEmpty);
    expect(sent, containsPair('serviceLat', 12.98));
    expect(sent, containsPair('serviceLng', 77.6));
    expect(sent, containsPair('amount', 250.0));
    expect(sent, containsPair('skill', 'Electrician'));
    expect(sent, containsPair('subSkillIds', ['switch-id', 'light-id']));
    expect(sent, isNot(contains('otherIssue')));
    expect(sent, containsPair('description', 'Back room'));
    expect(sent, containsPair('preferredLanguages', ['English']));
    expect(find.text('No pros available right now'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Other clears skills, needs issue text and matches the whole trade',
      (tester) async {
    final form = _Request(tester, trade: 'Cleaner');
    await form.open(home: const InstantHelpScreen());
    await form.tap('Cleaning');
    await form.showSkills();
    expect(find.textContaining('Type your issue'), findsOneWidget);
    await form.tap('Switch repair');
    await form.tap('Light fitting');
    await tester.enterText(find.byType(TextField), 'old note');
    await form.tap('Other');
    expect(form.canContinue, isFalse);
    expect(find.text('Describe your issue (required)'), findsOneWidget);
    expect(find.byIcon(Icons.check_box_rounded), findsOneWidget);
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    expect(form.canContinue, isFalse);
    await form.tap('Light fitting');
    expect(find.text('1 selected'), findsOneWidget);
    await form.tap('Other');
    await tester.enterText(find.byType(TextField), '  Clean balcony  ');
    await tester.pump();
    expect(form.canContinue, isTrue);
    await form.review();
    expect(form.nearby.single, isNot(contains('subSkillIds')));
    expect(find.text('Other: Clean balcony'), findsOneWidget);
    await form.tap('Confirm and find a professional');
    final sent = form.sent.single;
    expect(sent, containsPair('skill', 'Cleaner'));
    expect(sent, containsPair('subSkillIds', isEmpty));
    expect(sent, containsPair('otherIssue', 'Clean balcony'));
    expect(sent, isNot(contains('description')));
  });

  testWidgets(
      'Driver special requirements replace vehicle skills and reach the whole trade',
      (tester) async {
    const option = 'Other Vehicle / Special Requirement';
    const prompt = 'Enter vehicle type or special driving requirement...';
    const requirement = 'Drive a wheelchair-accessible van';
    final form = _Request(tester, trade: 'Driver')
      ..skills = const [
        ProSkill('van', 'Van / Tempo Traveller', 'Group / staff van'),
        ProSkill('bus', 'Bus / mini-bus', 'School / staff bus'),
      ];
    await form.open();
    await form.showSkills();
    expect(find.text(option), findsOneWidget);
    expect(
        find.text(
            'Your request will be shared with all nearby Driver professionals.'),
        findsOneWidget);
    expect(find.textContaining('issue'), findsNothing);
    await form.tap('Van / Tempo Traveller');
    await form.tap('Bus / mini-bus');
    expect(find.text('2 selected'), findsOneWidget);
    await form.tap(option);
    expect(find.byIcon(Icons.check_box_rounded), findsOneWidget);
    expect(find.text('Special requirement selected'), findsOneWidget);
    expect(find.text(prompt), findsOneWidget);
    expect(find.textContaining('issue'), findsNothing);
    expect(form.canContinue, isFalse);
    final input = find.byType(TextField);
    await tester.enterText(input, '   ');
    await tester.pump();
    expect(form.canContinue, isFalse);
    await form.tap('Bus / mini-bus');
    expect(find.text('1 selected'), findsOneWidget);
    await form.tap(prompt);
    await tester.ensureVisible(input);
    await tester.tap(input);
    await tester.pumpAndSettle();
    await tester.enterText(input, '  $requirement  ');
    await tester.pump();
    expect(form.canContinue, isTrue);
    await form.review();
    expect(find.text('$option: $requirement'), findsOneWidget);
    expect(form.nearby.single, isNot(contains('subSkillIds')));
    await form.tap('Confirm and find a professional');
    final sent = form.sent.single;
    expect(sent['skill'], 'Driver');
    expect(sent['subSkillIds'], isEmpty);
    expect(sent['otherIssue'], requirement);
    expect(sent, isNot(contains('description')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the matched profile service supplies the suggested rate',
      (tester) async {
    final form = _Request(tester);
    await form.open(
        home: const InstantHelpScreen(
      tradeHints: ['Driver', 'Electrician'],
      suggestedRate: 229,
      serviceRates: {'Driver': 179, 'Electrician': 279},
    ));
    final request =
        tester.widget<InstantRequestScreen>(find.byType(InstantRequestScreen));
    expect(request.skill, 'Electrician');
    expect(request.suggestedRate, 279);
  });

  testWidgets('new categories can select six skills and reject retired options',
      (tester) async {
    final form = _Request(tester, trade: 'Solar maintenance')
      ..skills =
          List.generate(6, (i) => ProSkill('id-$i', 'Task $i', 'Detail $i'));
    await form.open(
        home: const InstantHelpScreen(
            tradeHints: ['Solar maintenance: installation']));
    await form.showSkills();
    for (final skill in form.skills) {
      await form.tap(skill.label);
    }
    expect(find.text('6 selected'), findsOneWidget);
    await form.review();
    expect(form.nearby.single['subSkillIds'], 'id-0,id-1,id-2,id-3,id-4,id-5');
    form.skills = form.skills.skip(1).toList();
    await form.tap('Confirm and find a professional');
    expect(form.sent, isEmpty);
    expect(find.text('Task 0'), findsNothing);
    expect(find.text('5 selected'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a deactivated service cannot submit even via Other',
      (tester) async {
    final form = _Request(tester, trade: 'Driver')..skills = [];
    await form.open();
    await form.showSkills();
    expect(find.textContaining('You provide the vehicle.'), findsOneWidget);
    await form.tap('Other Vehicle / Special Requirement');
    await tester.enterText(find.byType(TextField), 'Drive to market');
    await tester.pump();
    await form.review();
    form.active = false;
    await form.tap('Confirm and find a professional');
    expect(form.sent, isEmpty);
    expect(find.text('No services are available right now.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a partial profile title cannot silently choose a service',
      (tester) async {
    final form = _Request(tester, trade: 'Nurse');
    await form.open(home: const InstantHelpScreen(tradeHints: ['Nurse tutor']));
    expect(find.text('What do you need help with?'), findsOneWidget);
    await form.tap('Nurse');
    await form.showSkills();
    expect(find.textContaining('hospital emergency'), findsOneWidget);
  });
}
