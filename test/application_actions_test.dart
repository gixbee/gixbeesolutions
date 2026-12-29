import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/application_actions.dart';
import 'package:gixbee/features/messages/chat_thread_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/chat_repository.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/shared/models/job_post.dart';

class _Chat extends ChatRepository {
  _Chat() : super(Dio());

  String? thread;

  @override
  Future<List<ChatMessage>> getThread(String userId) async {
    thread = userId;
    return [];
  }
}

class _Matching extends MatchingRepository {
  _Matching() : super(Dio());

  final actions = <(String, String, Map<String, dynamic>)>[];

  @override
  Future<void> updateApplication(
      String interestId, String action, Map<String, dynamic> body) async {
    actions.add((interestId, action, body));
  }
}

JobApplication _app({
  String status = 'UNDER_REVIEW',
  bool smart = true,
  bool canChat = true,
  bool shared = false,
  int revision = 3,
}) =>
    JobApplication.fromJson({
      'id': 'application',
      'candidateStatus': status,
      'canChat': canChat,
      'contactRequested': true,
      'contactShared': shared,
      'revision': revision,
      'jobPost': {
        'id': 'job',
        'title': 'Electrician',
        'employerId': 'employer',
        'businessName': 'GreenBuild',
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
        currentUserProvider.overrideWith((_) async => null),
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
                  application.value = _app(shared: true, revision: 4);
                }
              },
            ),
          ),
        ),
      ),
    ));
  }

  Future<void> press(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('shortlisted board applications open the employer thread',
      (tester) async {
    application.value = _app(smart: false, status: 'SHORTLISTED');
    await open(tester);
    expect(find.text('Share My Contact Number'), findsNothing);
    await press(tester, 'Open Chat');
    expect(find.byType(ChatThreadScreen), findsOneWidget);
    expect(chat.thread, 'employer');
    expect(find.text('GreenBuild'), findsOneWidget);
    expect(matching.actions, isEmpty);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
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
    expect(find.textContaining('GreenBuild will see'), findsOneWidget);
    await press(tester, 'Cancel');
    expect(matching.actions, isEmpty);
    await press(tester, 'Share My Contact Number');
    await press(tester, 'Share contact');
    final action = matching.actions.single;
    expect(action.$1, 'application');
    expect(action.$2, 'share-contact');
    expect(action.$3, {'revision': 3});
    expect(refreshes, 1);
    expect(find.text('Share My Contact Number'), findsNothing);
    expect(find.text('Open Chat'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a status update invalidates an open consent prompt',
      (tester) async {
    await open(tester);
    await press(tester, 'Share My Contact Number');
    application.value = _app(status: 'REJECTED', revision: 4);
    await tester.pump();
    await press(tester, 'Share contact');
    expect(matching.actions, isEmpty);
    expect(find.text('Share My Contact Number'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });
}
