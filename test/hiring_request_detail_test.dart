import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/hiring_requests_screen.dart';
import 'package:gixbee/features/jobs/hiring_progress_screen.dart';
import 'package:gixbee/theme.dart';
import 'package:gixbee/features/messages/job_chat_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/chat_repository.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/shared/models/user.dart';

class _Chat extends ChatRepository {
  _Chat() : super(Dio());

  String? thread;

  @override
  Future<JobChat> getJobChat(String id) async {
    thread = id;
    return JobChat.fromMap({
      'jobChatId': id,
      'employerId': 'employer',
      'candidateId': 'candidate',
      'candidateName': 'Candidate A',
      'employerName': 'GreenBuild',
      'position': 'Electrician',
      'canSend': true,
      'acceptedAt': '2026-12-28T09:51:00Z',
      'deleteAt': '2027-03-28T09:51:00Z',
      'serverTime': '2026-12-29T09:51:00Z',
      'messages': [],
    });
  }
}

typedef _Row = Map<String, dynamic>;

_Row _candidate(String id,
        {String decision = 'PENDING', bool started = false}) =>
    {
      'candidateId': id,
      'name': 'Candidate $id',
      'interestId': 'application-$id',
      'response': 'INTERESTED',
      'decision': decision,
      'revision': 2,
      'canChat': true,
      'jobChatId': 'application-$id',
      'chatStarted': started,
      'expectedSalary': 25000,
      'salaryPeriod': 'MONTHLY',
      'experienceYears': 3,
      'skills': ['Electrical design', 'Wiring'],
      'workSchedules': ['SHIFT'],
      'phoneLocked': true,
      'phone': 'private-number',
      'preferredLocation': 'Kochi',
    };

final _start = DateTime(2026, 12, 28, 15, 21);
final _end = _start.add(const Duration(hours: 24));

class _Hiring extends MatchingRepository {
  _Hiring() : super(Dio());
  final rows = <_Row>[];
  DateTime now = _start;
  int loads = 0;
  final decisions = <(String, String)>[];
  final contacts = <(String, String, Map<String, dynamic>)>[];
  @override
  Future<_Row> getRequestDetail(String id) async {
    expect(id, 'request-42');
    loads++;
    final finished = !now.isBefore(_end);
    final count = rows
        .where((c) =>
            c['response'] == 'INTERESTED' && c['pipelineStage'] != 'WITHDRAWN')
        .map((c) => c['candidateId'])
        .toSet()
        .length;
    return {
      'id': id,
      'jobType': 'Electrical Engineer',
      'status': finished ? 'DELIVERED' : 'COLLECTING',
      'collectionStatus': finished ? 'COINS_RETURNED' : 'COLLECTING',
      'createdAt': _start.toIso8601String(),
      'deadlineAt': _end.toIso8601String(),
      'workModes': ['ONSITE'],
      'hiringTerms': {
        'workSchedules': ['DAY', 'SHIFT', 'NIGHT']
      },
      'salaryMin': 18000,
      'salaryMax': 25000,
      'salaryPeriod': 'MONTHLY',
      'interestedCount': count,
      'targetInterested': 5,
      'hiringCoinsReserved': 40,
      'hiringCoinsUsed': count * 8,
      'hiringCoinsRefundable': finished ? 0 : 40 - count * 8,
      if (finished) ...{
        'completedAt': _end.toIso8601String(),
        'hiringCoinsReturned': 40 - count * 8
      },
      'candidates': rows.map((row) => {...row}).toList(),
    };
  }

  @override
  Future<_Row> setDecision(String interestId,
      {required String decision}) async {
    decisions.add((interestId, decision));
    rows.firstWhere((r) => r['interestId'] == interestId)['decision'] =
        decision;
    return {};
  }

  @override
  Future<_Row> applicationProgress(String interestId) async {
    final candidate = rows.singleWhere((c) => c['interestId'] == interestId);
    return {
      ...candidate,
      'isEmployer': true,
      'jobType': 'Electrical Engineer',
      'candidateName': candidate['name'],
      'canRequestContact': candidate['contactRequested'] != true,
    };
  }

  @override
  Future<_Row> updateApplication(
      String interestId, String action, _Row body) async {
    contacts.add((interestId, action, body));
    rows.firstWhere((r) => r['interestId'] == interestId)['contactRequested'] =
        true;
    return {};
  }
}

void main() {
  late _Hiring api;
  late _Chat chat;
  setUp(() {
    api = _Hiring();
    chat = _Chat();
  });

  Future<void> open(WidgetTester tester,
      {Size size = const Size(390, 890), double scale = 1}) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        matchingRepositoryProvider.overrideWithValue(api),
        chatRepositoryProvider.overrideWithValue(chat),
        currentUserProvider
            .overrideWith((_) async => User(id: 'employer', phone: 'hidden')),
      ],
      child: MaterialApp(
          theme: GixbeeTheme.lightTheme(null),
          home: MediaQuery(
              data: MediaQueryData(
                  size: size, textScaler: TextScaler.linear(scale)),
              child: HiringRequestDetailScreen(
                  requestId: 'request-42', now: () => api.now))),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String label) async {
    final f = find.text(label).first;
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> refresh(WidgetTester tester) async {
    final context = tester.element(find.byType(HiringRequestDetailScreen));
    final container = ProviderScope.containerOf(context, listen: false);
    final provider = hiringRequestDetailProvider('request-42');
    container.invalidate(provider);
    await container.read(provider.future);
    await tester.pump();
    await tester.pumpAndSettle();
  }

  testWidgets('empty, live and settled use the same request and deadline',
      (tester) async {
    api.now = _end.subtract(const Duration(minutes: 2));
    api.rows.add({..._candidate('Not shared'), 'response': 'PENDING'});
    await open(tester);
    expect(find.text('Collecting Responses'), findsOneWidget);
    expect(find.text('0 of 5 responses'), findsOneWidget);
    expect(find.text('40'), findsOneWidget);
    expect(find.text('2 minutes left'), findsOneWidget);
    expect(find.text('No interested candidates yet'), findsOneWidget);
    expect(find.text('Candidate Not shared'), findsNothing);
    expect(find.text('View Profile'), findsNothing);
    expect(find.text('Close this job'), findsNothing);
    expect(find.text('Recommended candidates'), findsNothing);
    expect(find.textContaining('₹18,000'), findsOneWidget);
    api.now = api.now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('1 minute left'), findsOneWidget);
    expect(api.loads, 1);
    api.rows.addAll([_candidate('A'), _candidate('B'), _candidate('C')]);
    await refresh(tester);
    expect(find.text('3 of 5 responses'), findsOneWidget);
    expect(find.text('Coins Refundable'), findsOneWidget);
    expect(find.text('16'), findsOneWidget);
    expect(find.text('24'), findsOneWidget);
    api.now = _end;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(api.loads, 3);
    expect(find.text('COINS RETURNED'), findsOneWidget);
    expect(find.text('16 Hiring Coins Returned'), findsOneWidget);
    expect(find.textContaining('Requested on 28 Dec'), findsOneWidget);
    expect(find.textContaining('Completed on 29 Dec'), findsOneWidget);
    expect(find.text('Collection period: 24 hours'), findsOneWidget);
    expect(find.text('Coins Refundable'), findsNothing);
    expect(find.text('All (3)'), findsOneWidget);
    final firstCard = find.byKey(const ValueKey('candidate-application-A'));
    await tester.scrollUntilVisible(firstCard, 220);
    await tester.pumpAndSettle();
    await press(tester, 'Shortlist');
    expect(find.text('Shortlisted'), findsOneWidget);
    await press(tester, 'Select');
    expect(find.text('Selected'), findsOneWidget);
    final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
    list.position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('16 Hiring Coins Returned'), findsOneWidget);
    expect(find.text('Shortlisted (0)'), findsOneWidget);
    expect(find.text('Selected (1)'), findsOneWidget);
    await press(tester, 'Selected (1)');
    await tester.scrollUntilVisible(firstCard, 220);
    await tester.pumpAndSettle();
    expect(find.text('Request Contact'), findsNothing);
    expect(find.text('Open Chat'), findsOneWidget);
    expect(api.decisions,
        [('application-A', 'SHORTLISTED'), ('application-A', 'SELECTED')]);
  },
      variant:
          TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));

  testWidgets(
      'one shared row per candidate, independent name and decision filters',
      (tester) async {
    api.rows.addAll([
      _candidate('A'),
      _candidate('A'),
      _candidate('B', decision: 'SHORTLISTED', started: true),
      _candidate('C', decision: 'SELECTED'),
      _candidate('D', decision: 'REJECTED'),
      {..._candidate('E'), 'pipelineStage': 'WITHDRAWN'}
    ]);
    await open(tester, size: const Size(780, 1100));
    expect(find.text('All (4)'), findsOneWidget);
    expect(find.text('Selected (1)'), findsOneWidget);
    expect(find.text('Shortlisted (1)'), findsOneWidget);
    expect(find.text('Rejected (1)'), findsOneWidget);
    expect(find.text('Candidate A'), findsOneWidget);
    await tester.tap(find.byTooltip('Search candidates'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'candidate b');
    await tester.pumpAndSettle();
    expect(find.text('Candidate A'), findsNothing);
    expect(find.text('Candidate B'), findsOneWidget);
    expect(find.text('Chat Started'), findsOneWidget);
    await press(tester, 'Reject');
    expect(api.decisions.single, ('application-B', 'REJECTED'));
    expect(find.text('Rejected (2)'), findsOneWidget);
    expect(find.text('Shortlisted (0)'), findsOneWidget);
    expect(find.text('Request Contact'), findsNothing);
    expect(find.text('Open Chat'), findsOneWidget);
    await tester.tap(find.byTooltip('Close search'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filter candidates'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Selected'));
    await tester.pumpAndSettle();
    expect(find.text('Candidate C'), findsOneWidget);
    expect(find.text('Candidates (1)'), findsOneWidget);
    expect(find.text('Request Contact'), findsOneWidget);
    expect(find.text('Select'), findsNothing);
  });

  for (final (width, scale) in [
    (320.0, 1.0),
    (320.0, 1.45),
    (390.0, 1.0),
    (430.0, 1.0),
  ]) {
    testWidgets(
        'chat and contact share a centered row at $width (scale $scale)',
        (tester) async {
      api.rows.add(_candidate('A'));
      await open(tester, size: Size(width, 890), scale: scale);
      await tester.scrollUntilVisible(find.text('Request Contact'), 250);
      await tester.pumpAndSettle();

      Rect checkButton(String label) {
        final button = find.widgetWithText(OutlinedButton, label);
        final bounds = tester.getRect(button);
        final icon = tester
            .getRect(find.descendant(of: button, matching: find.byType(Icon)));
        final text = tester.getRect(find.text(label));
        expect(icon.center.dy, closeTo(bounds.center.dy, .01));
        expect(text.center.dy, closeTo(bounds.center.dy, .01));
        expect((icon.left + text.right) / 2, closeTo(bounds.center.dx, .01));
        expect(text.height, lessThanOrEqualTo(bounds.height));
        return bounds;
      }

      final chatButton = checkButton('Open Chat');
      final contactButton = checkButton('Request Contact');
      expect(chatButton.size, contactButton.size);
      expect(chatButton.top, contactButton.top);
      expect(contactButton.left - chatButton.right, closeTo(6, .01));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('opening chat alone leaves No Chat Yet and phone private',
      (tester) async {
    api.rows.add(_candidate('A'));
    await open(tester, size: const Size(430, 1100));
    expect(find.text('No Chat Yet'), findsOneWidget);
    expect(find.text('Select'), findsNothing);
    expect(find.text('private-number'), findsNothing);
    await press(tester, 'Open Chat');
    expect(chat.thread, 'application-A');
    expect(find.byType(JobChatScreen), findsOneWidget);
    expect(find.text('Candidate A'), findsOneWidget);
    expect(find.text('Candidate'), findsOneWidget);
    expect(find.text('Applied for: Electrician'), findsOneWidget);
    expect(find.text('GreenBuild'), findsNothing);
    expect(find.text('private-number'), findsNothing);
    expect(find.textContaining('90 days'), findsWidgets);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('No Chat Yet'), findsOneWidget);
    expect(api.contacts, isEmpty);
    await press(tester, 'View Profile');
    expect(find.text('private-number'), findsNothing);
    expect(find.text('Experience'), findsOneWidget);
    expect(find.text('Phone number hidden'), findsOneWidget);
    await tester.tap(find.byType(CloseButton).first);
    await tester.pumpAndSettle();
    await press(tester, 'Request Contact');
    expect(find.text('Request contact number?'), findsOneWidget);
    expect(find.textContaining('Ask Candidate A'), findsOneWidget);
    expect(find.textContaining('unless they approve'), findsOneWidget);
    expect(find.text('private-number'), findsNothing);
    expect(api.contacts, isEmpty);
    await press(tester, 'Cancel');
    expect(api.contacts, isEmpty);
    await press(tester, 'Request Contact');
    await press(tester, 'Send Request');
    final contact = api.contacts.single;
    expect(contact.$1, 'application-A');
    expect(contact.$2, 'request-contact');
    expect(contact.$3, {'revision': 2});
    expect(find.text('Contact requested'), findsOneWidget);
    expect(find.text('private-number'), findsNothing);
    api.rows.single.addAll({
      'chatStarted': true,
      'contactShared': true,
      'phoneLocked': false,
      'contactRequested': false
    });
    await refresh(tester);
    expect(find.text('Chat Started'), findsOneWidget);
    expect(find.text('private-number'), findsOneWidget);
    expect(find.text('Request Contact'), findsNothing);
  });

  testWidgets('a stale confirmation cannot send a new contact request',
      (tester) async {
    api.rows.add(_candidate('A'));
    await open(tester, size: const Size(430, 1100));
    await press(tester, 'Request Contact');
    api.rows.single.addAll({'revision': 3, 'contactRequested': true});
    await refresh(tester);
    await press(tester, 'Send Request');
    expect(api.contacts, isEmpty);
    expect(find.text('Contact requested'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('employer progress also confirms before requesting a number',
      (tester) async {
    api.rows.add(_candidate('A'));
    await tester.pumpWidget(ProviderScope(
      overrides: [matchingRepositoryProvider.overrideWithValue(api)],
      child: MaterialApp(
        theme: GixbeeTheme.lightTheme(null),
        home: const HiringProgressScreen(interestId: 'application-A'),
      ),
    ));
    await tester.pumpAndSettle();
    await press(tester, 'Request contact');
    expect(find.text('Request contact number?'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(api.contacts, isEmpty);
    await press(tester, 'Request contact');
    await press(tester, 'Send Request');
    expect(api.contacts.single.$1, 'application-A');
    expect(api.contacts.single.$2, 'request-contact');
    expect(api.contacts.single.$3, {'revision': 2});
    expect(find.text('Contact requested'), findsOneWidget);
    expect(find.text('Candidate phone number hidden'), findsOneWidget);
  });

  testWidgets('narrow layout and completed rejection only offer profile',
      (tester) async {
    api.now = _end;
    api.rows.add(
        _candidate('Long full name with many words', decision: 'REJECTED'));
    await open(tester, size: const Size(320, 640), scale: 1.45);
    await tester.scrollUntilVisible(find.text('View Profile'), 250);
    await tester.pumpAndSettle();
    expect(find.text('Open Chat'), findsNothing);
    expect(find.text('Request Contact'), findsNothing);
    expect(find.text('Select'), findsNothing);
    expect(find.text('Reject'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
