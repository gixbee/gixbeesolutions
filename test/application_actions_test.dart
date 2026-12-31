import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/application_actions.dart';
import 'package:gixbee/features/messages/chat_policies_screen.dart';
import 'package:gixbee/features/messages/job_chat_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/chat_repository.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/shared/models/job_post.dart';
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

class _Matching extends MatchingRepository {
  _Matching() : super(Dio());

  final actions = <(String, String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> updateApplication(
      String interestId, String action, Map<String, dynamic> body) async {
    actions.add((interestId, action, body));
    return {};
  }
}

JobApplication _app({
  String status = 'UNDER_REVIEW',
  bool smart = true,
  bool canChat = true,
  bool shared = false,
  bool requested = true,
  String company = 'GreenBuild',
  String employerId = 'employer',
  int revision = 3,
}) =>
    JobApplication.fromJson({
      'id': 'application',
      'candidateStatus': status,
      'canChat': canChat,
      if (canChat) 'jobChatId': 'application',
      'contactRequested': requested,
      'contactShared': shared,
      'revision': revision,
      'jobPost': {
        'id': 'job',
        'title': 'Electrician',
        'employerId': employerId,
        'businessName': company,
        if (smart) 'requestId': 'request',
      },
    });

void main() {
  late _Chat chat;
  late _Matching matching;
  late ValueNotifier<JobApplication> application;
  late int refreshes;

  setUp(() {
    chat = _Chat();
    matching = _Matching();
    application = ValueNotifier(_app());
    refreshes = 0;
  });
  tearDown(() => application.dispose());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        chatRepositoryProvider.overrideWithValue(chat),
        matchingRepositoryProvider.overrideWithValue(matching),
        currentUserProvider
            .overrideWith((_) async => User(id: 'candidate', phone: 'hidden')),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<JobApplication>(
            valueListenable: application,
            builder: (_, app, __) => ApplicationActions(
              application: app,
              onRefresh: () async {
                refreshes++;
                if (matching.actions.isNotEmpty) {
                  application.value = _app(
                      requested: false,
                      shared: matching.actions.last.$2 == 'share-contact',
                      revision: 4);
                }
              },
            ),
          ),
        ),
      ),
    ));
  }

  Future<void> press(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('shortlisted board applications open the employer thread',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    application.value = _app(smart: false, status: 'SHORTLISTED');
    await open(tester);
    expect(find.text('Share My Contact Number'), findsNothing);
    await press(tester, 'Open Chat');
    expect(find.byType(JobChatScreen), findsOneWidget);
    expect(chat.thread, 'application');
    expect(find.text('GreenBuild'), findsOneWidget);
    expect(find.text('Job: Electrician'), findsOneWidget);
    expect(find.text('Verified Employer'), findsNothing);
    expect(find.text('Secure Chat').hitTestable(), findsOneWidget);
    expect(find.text('Auto delete: 28 Mar 2027, 3:21 PM IST'), findsOneWidget);
    expect(find.text('Stay safe on Gixbee').hitTestable(), findsOneWidget);
    expect(matching.actions, isEmpty);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(refreshes, 1);
  });

  testWidgets('chat permission and contact consent are independent',
      (tester) async {
    application.value = _app(status: 'REJECTED', canChat: false);
    await open(tester);
    expect(find.text('Chat unavailable for this application'), findsOneWidget);
    expect(find.text('Open Chat'), findsNothing);
    application.value = _app(status: 'REJECTED');
    await tester.pump();
    expect(find.text('Open Chat'), findsOneWidget);
    expect(find.text('Share My Contact Number'), findsNothing);
    expect(chat.thread, isNull);
    expect(matching.actions, isEmpty);
  });

  testWidgets('only explicit consent shares the requested application phone',
      (tester) async {
    await open(tester);
    await press(tester, 'Share My Contact Number');
    expect(find.text('Share your contact number?'), findsOneWidget);
    expect(find.textContaining('The employer, GreenBuild', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('only after you confirm'), findsOneWidget);
    expect(find.textContaining('hidden'), findsNothing);
    await press(tester, 'Cancel');
    expect(matching.actions, isEmpty);
    await press(tester, 'Share My Contact Number');
    await press(tester, 'Confirm & Share');
    final action = matching.actions.single;
    expect(action.$1, 'application');
    expect(action.$2, 'share-contact');
    expect(action.$3, {'revision': 3});
    expect(refreshes, 1);
    expect(find.text('Share My Contact Number'), findsNothing);
    expect(find.text('Open Chat'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('declining records the decision without sharing the number',
      (tester) async {
    await open(tester);
    await press(tester, 'Share My Contact Number');
    await press(tester, 'Decline request');
    final action = matching.actions.single;
    expect(action.$1, 'application');
    expect(action.$2, 'decline-contact');
    expect(action.$3, {'revision': 3});
    expect(refreshes, 1);
    expect(find.text('Share My Contact Number'), findsNothing);
    expect(find.text('Open Chat'), findsOneWidget);
  });

  testWidgets('a status update invalidates an open consent prompt',
      (tester) async {
    await open(tester);
    await press(tester, 'Share My Contact Number');
    application.value = _app(status: 'REJECTED', revision: 4);
    await tester.pump();
    await press(tester, 'Confirm & Share');
    expect(matching.actions, isEmpty);
    expect(find.text('Share My Contact Number'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
      'reading privacy, closing the sheet or going back never shares a number',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await open(tester);
    await press(tester, 'Share My Contact Number');
    await press(tester, 'Privacy Policy');
    expect(find.byType(ChatPoliciesScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Confirm & Share'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Close'));
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await press(tester, 'Share My Contact Number');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Confirm & Share'), findsNothing);
    expect(matching.actions, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new request cannot inherit consent from the previous sheet',
      (tester) async {
    await open(tester);
    await press(tester, 'Share My Contact Number');
    application.value = _app(company: 'Different employer', revision: 4);
    await tester.pump();
    await press(tester, 'Confirm & Share');
    expect(matching.actions, isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('consent is bound to the employer ID even for identical names',
      (tester) async {
    await open(tester);
    await press(tester, 'Share My Contact Number');
    application.value = _app(employerId: 'different-owner');
    await tester.pump();
    await press(tester, 'Confirm & Share');
    expect(matching.actions, isEmpty);
    expect(refreshes, 0);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('chat remains available when contact has not been requested',
      (tester) async {
    application.value = _app(requested: false);
    await open(tester);
    expect(find.text('Open Chat'), findsOneWidget);
    expect(find.text('Share My Contact Number'), findsNothing);
  });
}
