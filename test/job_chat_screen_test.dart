import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/messages/chat_policies_screen.dart';
import 'package:gixbee/features/messages/job_chat_content.dart';
import 'package:gixbee/features/messages/job_chat_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/chat_repository.dart';
import 'package:gixbee/services/socket_service.dart';
import 'package:gixbee/shared/models/user.dart';

class _Socket extends SocketService {
  final incoming = StreamController<Map<String, dynamic>>.broadcast();
  final receipts = StreamController<String>.broadcast();
  @override
  Stream<String> get jobChatReceipts => receipts.stream;

  final status = StreamController<String>.broadcast();

  @override
  Stream<Map<String, dynamic>> get messages => incoming.stream;

  @override
  Stream<String> get chatStatus => status.stream;
}

class _Files extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    expect(allowedExtensions, ['txt']);
    final text = utf8.encode('Call 12345 67890');
    return FilePickerResult([
      PlatformFile(
          name: 'notes.txt', size: text.length, readStream: Stream.value(text))
    ]);
  }
}

class _ChatApi {
  final dio = Dio();
  final socket = _Socket();
  final writes = <RequestOptions>[];
  bool blocked = false;
  bool verified = true;
  String now = '2026-12-29T09:51:00Z';
  int reads = 0;

  Map<String, dynamic> message(String id, String body, String sender) => {
        'id': id,
        'jobChatId': 'app',
        'senderId': sender,
        'recipientId': sender == 'candidate' ? 'employer' : 'candidate',
        'createdAt': now,
        'body': body,
      };

  late final messages = [
    message('first', 'Candidate text', 'candidate')
      ..['createdAt'] = '2026-12-28T09:53:00Z',
    message('second', 'Employer text', 'employer'),
  ];

  _ChatApi() {
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.method == 'POST') writes.add(options);
      Object data = {};
      switch (options.path) {
        case '/messages/jobs/app':
          reads++;
          data = {
            'jobChatId': 'app',
            'employerId': 'employer',
            'candidateId': 'candidate',
            'candidateName': 'Paul Abraham',
            'employerName': 'Example Co',
            'position': 'Electrical Engineer',
            'verifiedEmployer': verified,
            'acceptedAt': '2026-12-28T09:51:00Z',
            'deleteAt': '2027-03-28T09:51:00Z',
            'serverTime': now,
            'canSend': !blocked,
            'blocked': blocked,
            'blockedByMe': blocked,
            'messages': messages,
          };
        case '/messages':
          final msg = message(
              'third',
              options.data['body'],
              options.data['recipientId'] == 'candidate'
                  ? 'employer'
                  : 'candidate');
          messages.add(msg);
          data = msg;
        case '/messages/jobs/app/block':
          blocked = options.data['blocked'];
        case '/messages/jobs/app/report':
          break;
        default:
          fail('Unexpected chat request ${options.path}');
      }
      handler.resolve(
          Response(requestOptions: options, statusCode: 200, data: data));
    }));
  }

  Future<void> open(WidgetTester tester, {String asUser = 'candidate'}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUserProvider
            .overrideWith((_) async => User(id: asUser, phone: 'hidden-phone')),
        chatRepositoryProvider.overrideWithValue(ChatRepository(dio)),
        socketServiceProvider.overrideWithValue(socket),
      ],
      child: const MaterialApp(home: JobChatScreen(jobChatId: 'app')),
    ));
    await tester.pumpAndSettle();
  }
}

void main() {
  late _ChatApi api;

  setUp(() {
    api = _ChatApi();
  });

  tearDown(() async {
    await api.socket.incoming.close();
    await api.socket.status.close();
    await api.socket.receipts.close();
    api.dio.close();
  });

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  for (final role in ['candidate', 'employer']) {
    testWidgets(
        '$role sees the same dates and their outgoing messages on the right',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await api.open(tester, asUser: role);
      final employer = role == 'employer';
      expect(
          find.text(employer ? 'Paul Abraham' : 'Example Co'), findsOneWidget);
      expect(find.text('Verified Employer'),
          employer ? findsNothing : findsOneWidget);
      expect(find.text('Candidate'), employer ? findsOneWidget : findsNothing);
      expect(
          find.text(employer
              ? 'Applied for: Electrical Engineer'
              : 'Job: Electrical Engineer'),
          findsOneWidget);
      expect(
          find.textContaining(
              employer
                  ? 'Phone number isn’t shared automatically'
                  : 'Your phone number',
              findRichText: true),
          findsOneWidget);
      expect(
          find.textContaining('28 Dec 2026, 3:21 PM IST', findRichText: true),
          findsOneWidget);
      expect(
          find.textContaining('28 Mar 2027, 3:21 PM IST', findRichText: true),
          findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(
          tester.getCenter(find.text('Candidate text')).dx,
          employer
              ? lessThan(tester.getCenter(find.text('Employer text')).dx)
              : greaterThan(tester.getCenter(find.text('Employer text')).dx));
      expect(find.byTooltip('Sent'), findsOneWidget);
      expect(find.textContaining('hidden-phone'), findsNothing);
      expect(find.byIcon(Icons.phone), findsNothing);
      expect(find.byIcon(Icons.videocam), findsNothing);
      await tester.enterText(find.byType(TextField), 'Hello');
      await tap(tester, find.byTooltip('Send message'));
      expect(api.writes.single.data, {
        'body': 'Hello',
        'jobChatId': 'app',
        'recipientId': role == 'candidate' ? 'employer' : 'candidate',
      });
      expect(find.text('Hello'), findsOneWidget);
      expect(tester.getCenter(find.text('Hello')).dx, greaterThan(480));
      await tester.pumpWidget(const SizedBox.shrink());
    },
        variant: TargetPlatformVariant(
            {TargetPlatform.android, TargetPlatform.iOS}));

    testWidgets(
        '$role sees both notices on a phone and the same deadline on return',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await api.open(tester, asUser: role);
      expect(find.text(role == 'employer' ? 'P' : 'E'), findsOneWidget);
      expect(
          find.text(role == 'employer'
              ? 'Phone number isn’t shared automatically. Request contact details with their consent.'
              : 'Your phone number isn’t shared automatically. Share it only with your consent.'),
          findsOneWidget);
      expect(find.text('Secure Chat').hitTestable(), findsOneWidget);
      expect(find.text('Chat will be cleared in 90 days').hitTestable(),
          findsOneWidget);
      expect(find.text('From: 28 Dec 2026, 3:21 PM IST'), findsOneWidget);
      expect(
          find.text('Auto delete: 28 Mar 2027, 3:21 PM IST'), findsOneWidget);
      // Even with the wide test font, messages get more room than both notices.
      final available = tester.getSize(find.byType(JobChatHistory)).height;
      expect(tester.getSize(find.byType(ListView)).height,
          greaterThan(available / 2));
      expect(find.byType(SingleChildScrollView), findsNothing);
      expect(find.byTooltip('Send message').hitTestable(), findsOneWidget);
      expect(find.text('Employer text').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      // The date must come from the accepted request even after reopening.
      await tester.binding.setSurfaceSize(const Size(360, 720));
      api.now = '2027-01-10T15:35:00Z';
      await api.open(tester, asUser: role);
      expect(find.byTooltip('Send message').hitTestable(), findsOneWidget);
      expect(find.text('Secure Chat'), findsOneWidget);
      await tap(tester, find.byIcon(Icons.info_outline_rounded));
      final sheet = find.byType(BottomSheet);
      expect(
          find.descendant(
              of: sheet, matching: find.text('Chat on Gixbee is secure.')),
          findsOneWidget);
      expect(
          find.descendant(
              of: sheet,
              matching: find.textContaining(
                  role == 'employer'
                      ? 'The candidate’s phone number'
                      : 'Your phone number',
                  findRichText: true)),
          findsOneWidget);
      expect(
          find.descendant(
              of: sheet,
              matching: find.text('This chat will be cleared in 90 days.')),
          findsOneWidget);
      expect(
          find.descendant(
              of: sheet,
              matching: find.textContaining('28 Dec 2026, 3:21 PM IST',
                  findRichText: true)),
          findsOneWidget);
      expect(
          find.descendant(
              of: sheet,
              matching: find.textContaining('28 Mar 2027, 3:21 PM IST',
                  findRichText: true)),
          findsOneWidget);
      expect(api.writes, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('$role expands safety, reads policy and keeps the draft',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await api.open(tester, asUser: role);
      final history = find.byType(ListView);
      final initial = tester.getSize(history).height;
      final safety = find.text('Stay safe on Gixbee');
      final guidance = find.textContaining('Do not send money');
      expect(find.text('Don’t share OTPs, passwords or banking details.'),
          findsOneWidget);
      expect(guidance, findsNothing);
      await tester.enterText(find.byType(TextField), 'Draft');
      await tap(tester, safety);
      expect(guidance, findsOneWidget);
      expect(tester.getSize(history).height, lessThan(initial));
      expect(find.byTooltip('Send message').hitTestable(), findsOneWidget);
      await tap(tester, find.text('Read Policy'));
      expect(
          tester
              .widget<ChatPoliciesScreen>(find.byType(ChatPoliciesScreen))
              .chatOnly,
          isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, safety);
      expect(guidance, findsNothing);
      expect(tester.getSize(history).height, initial);
      await tap(tester, find.text('Chat Policy'));
      expect(
          tester
              .widget<ChatPoliciesScreen>(find.byType(ChatPoliciesScreen))
              .chatOnly,
          isTrue);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Draft'), findsOneWidget);
      expect(api.writes, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        '$role history fits above the keyboard and follows new messages only at the end',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      final start = DateTime.parse(api.now);
      void reply(int i) {
        api.now = start.add(Duration(seconds: i)).toIso8601String();
        api.messages.add(api.message('message-$i', 'Reply $i',
            role == 'candidate' ? 'employer' : 'candidate'));
      }

      for (var i = 1; i <= 40; i++) {
        reply(i);
      }
      await api.open(tester, asUser: role);
      await tester.showKeyboard(find.byType(TextField));
      tester.view.viewInsets = const FakeViewPadding(bottom: 330);
      await tester.pumpAndSettle();
      final history = find.byType(ListView);
      expect(tester.getBottomLeft(history).dy,
          lessThanOrEqualTo(tester.getTopLeft(find.byType(TextField)).dy));
      expect(tester.getBottomRight(find.byTooltip('Send message')).dy,
          lessThan(514));
      expect(find.text('Reply 40').hitTestable(), findsOneWidget);
      reply(41);
      api.socket.incoming.add({'jobChatId': 'app'});
      await tester.pumpAndSettle();
      expect(find.text('Reply 41').hitTestable(), findsOneWidget);
      await tester.drag(history, const Offset(0, 330));
      await tester.pumpAndSettle();
      reply(42);
      api.socket.incoming.add({'jobChatId': 'app'});
      await tester.pumpAndSettle();
      expect(find.text('Reply 42').hitTestable(), findsNothing);
      api.now = start.add(const Duration(seconds: 43)).toIso8601String();
      await tester.enterText(find.byType(TextField), 'Sending');
      await tap(tester, find.byTooltip('Send message'));
      expect(find.text('Sending').hitTestable(), findsOneWidget);
      expect(find.text('Block User').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
        variant: TargetPlatformVariant(
            {TargetPlatform.android, TargetPlatform.iOS}));

    testWidgets('small $role viewport retains conversation and menu actions',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 480);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      await api.open(tester, asUser: role);
      expect(find.text('Report User').hitTestable(), findsOneWidget);
      await tester.showKeyboard(find.byType(TextField));
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.pumpAndSettle();
      expect(find.text(role == 'candidate' ? 'Verified Employer' : 'Candidate'),
          findsOneWidget);
      expect(
          find.text(role == 'candidate'
              ? 'Job: Electrical Engineer'
              : 'Applied for: Electrical Engineer'),
          findsOneWidget);
      expect(find.text('Employer text').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Send message').hitTestable(), findsOneWidget);
      await tap(tester, find.byIcon(Icons.more_vert));
      for (final label in [
        'Chat privacy & retention',
        'Report User',
        'Block User',
        'Privacy & Terms'
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('only the matching outgoing message shows its actual receipt',
      (tester) async {
    api.messages.first['isRead'] = true;
    await api.open(tester, asUser: 'employer');
    expect(find.byTooltip('Sent'), findsOneWidget);
    expect(find.byTooltip('Read'), findsNothing);
    api.socket.receipts.add('other');
    await tester.pumpAndSettle();
    expect(api.reads, 1);
    api.messages.last['isDelivered'] = true;
    api.socket.receipts.add('app');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Delivered'), findsOneWidget);
    api.messages.last['isRead'] = true;
    api.socket.receipts.add('app');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Read'), findsOneWidget);
    expect(find.byTooltip('Delivered'), findsNothing);
    expect(api.writes, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'incoming messages wait for the employer to return from the policy',
      (tester) async {
    await api.open(tester, asUser: 'employer');
    await tap(tester, find.text('Privacy & Terms'));
    api.messages.add(
        api.message('next', 'New reply', 'candidate')..['createdAt'] = api.now);
    api.socket.incoming.add({'jobChatId': 'app'});
    api.socket.receipts.add('app');
    await tester.pumpAndSettle();
    expect(api.reads, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(api.reads, 2);
    expect(find.text('New reply'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final role in ['candidate', 'employer']) {
    testWidgets('$role can insert emoji and review plain text before sharing',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      FilePicker.platform = _Files();
      await api.open(tester, asUser: role);
      await tap(tester, find.byTooltip('Insert emoji'));
      await tap(tester, find.text('👍'));
      await tap(tester, find.byTooltip('Attach text from a .txt file'));
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '👍Call 12345 67890');
      expect(api.writes, isEmpty);
      await tap(tester, find.byTooltip('Send message'));
      await tap(tester, find.text('Cancel'));
      expect(api.writes, isEmpty);
      await tap(tester, find.byTooltip('Send message'));
      await tap(tester, find.text('Share and send'));
      expect(api.writes.single.data, {
        'body': '👍Call 12345 67890',
        'recipientId': role == 'candidate' ? 'employer' : 'candidate',
        'jobChatId': 'app',
        'sharePhoneConfirmed': true
      });
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test('chat history rejects unrelated rows and keeps the server tie-breaker',
      () async {
    api.messages
      ..clear()
      ..addAll([
        api.message('z', 'Last', 'employer'),
        api.message('x', 'Different job', 'employer')..['jobChatId'] = 'other',
        api.message('y', 'Unrelated sender', 'outsider'),
        api.message('c', 'Unrelated recipient', 'employer')
          ..['recipientId'] = 'outsider',
        api.message('a', 'First', 'employer'),
      ]);
    final chat = await ChatRepository(api.dio).getJobChat('app');
    expect(chat.messages.map((m) => m.body), ['First', 'Last']);
  });

  testWidgets('long conversations keep privacy and retention above the history',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1050));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final start = DateTime.parse(api.now);
    for (var i = 1; i <= 80; i++) {
      api.messages.add(api.message('m$i', 'Reply $i', 'employer')
        ..['createdAt'] = start.add(Duration(seconds: i)).toIso8601String());
    }
    await api.open(tester);
    final security = find.text('Secure Chat');
    final retention = find.text('Chat will be cleared in 90 days');
    expect(security.hitTestable(), findsOneWidget);
    expect(retention.hitTestable(), findsOneWidget);
    expect(find.text('Reply 80').hitTestable(), findsOneWidget);
    final top = tester.getTopLeft(security);
    await tester.drag(find.byType(ListView), const Offset(0, 280));
    await tester.pumpAndSettle();
    expect(find.text('Reply 80').hitTestable(), findsNothing);
    expect(tester.getTopLeft(security), top);
    expect(retention.hitTestable(), findsOneWidget);
    await tap(tester, security);
    expect(
        tester
            .widget<ChatPoliciesScreen>(find.byType(ChatPoliciesScreen))
            .chatOnly,
        isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the newest reply stays visible with a compact keyboard viewport',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    await api.open(tester);
    await tester.showKeyboard(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await tester.pumpAndSettle();
    expect(find.text('Employer text').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Send message').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('phone-like text requires affirmative consent on every send',
      (tester) async {
    await api.open(tester);
    await tester.enterText(find.byType(TextField), 'Call 12345 67890');
    await tap(tester, find.byTooltip('Send message'));
    await tap(tester, find.text('Cancel'));
    expect(api.writes, isEmpty);
    await tap(tester, find.byTooltip('Send message'));
    await tap(tester, find.text('Share and send'));
    expect(api.writes.single.data['sharePhoneConfirmed'], true);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'the safety card opens the chat policy and the footer opens all terms',
      (tester) async {
    await api.open(tester);
    await tap(tester, find.text('Stay safe on Gixbee'));
    await tap(tester, find.text('Read Policy'));
    expect(
        tester
            .widget<ChatPoliciesScreen>(find.byType(ChatPoliciesScreen))
            .chatOnly,
        true);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Privacy & Terms'));
    expect(
        tester
            .widget<ChatPoliciesScreen>(find.byType(ChatPoliciesScreen))
            .chatOnly,
        false);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a new message cannot extend the deletion deadline',
      (tester) async {
    api.now = '2027-03-28T09:50:55Z';
    await api.open(tester);
    await tester.pump(const Duration(seconds: 2));
    api.socket.incoming.add({'jobChatId': 'another'});
    await tester.pump();
    expect(api.reads, 1);
    api.messages.add(api.message('next', 'New message', 'employer'));
    api.socket.incoming.add({'jobChatId': 'app'});
    await tester.pumpAndSettle();
    expect(find.text('New message'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.textContaining('expired'), findsOneWidget);
    expect(find.text('New message'), findsNothing);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('reporting and confirmed blocking work without sending a message',
      (tester) async {
    await api.open(tester, asUser: 'employer');
    await tap(tester, find.text('Report User'));
    await tap(tester, find.byType(DropdownButtonFormField<String>));
    await tap(tester, find.text('Spam').last);
    await tap(tester, find.text('Submit report'));
    expect(api.writes.single.path, '/messages/jobs/app/report');
    expect(api.writes.single.data, {'reason': 'SPAM'});
    await tester.pump(const Duration(seconds: 4));
    await tap(tester, find.text('Block User'));
    await tap(tester, find.text('Cancel'));
    expect(api.writes.length, 1);
    await tap(tester, find.text('Block User'));
    await tap(tester, find.text('Block'));
    expect(api.writes.last.path, '/messages/jobs/app/block');
    expect(api.writes.last.data, {'blocked': true});
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Unblock User'), findsOneWidget);
    api.blocked = false;
    api.socket.status.add('candidate');
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a narrow phone keeps the composer and safety actions usable',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    api.verified = false;
    await api.open(tester);
    expect(find.text('Verified Employer'), findsNothing);
    expect(find.byTooltip('Send message'), findsOneWidget);
    await tap(tester, find.text('Chat privacy & retention'));
    expect(find.text('Chat on Gixbee is secure.'), findsOneWidget);
    // Verify the date inside the sheet independently of the compact header.
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching:
            find.textContaining('28 Mar 2027, 3:21 PM IST', findRichText: true),
      ),
      findsOneWidget,
    );
    Navigator.of(tester.element(find.text('Chat on Gixbee is secure.'))).pop();
    await tester.pumpAndSettle();
    await tap(tester, find.byIcon(Icons.more_vert));
    expect(find.text('Privacy & Terms'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
