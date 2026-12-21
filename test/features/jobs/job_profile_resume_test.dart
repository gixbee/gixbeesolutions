import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/job_profile_resume.dart';
import 'package:gixbee/repositories/matching_repository.dart';

const _profile = {
  'resumeSizeBytes': 1536,
  'seekerDetails': {'resumeId': 'upload-42', 'resumeName': 'CV.PDF'},
};

Widget _app(Dio dio) => ProviderScope(
      overrides: [
        matchingRepositoryProvider.overrideWithValue(MatchingRepository(dio)),
      ],
      child: const MaterialApp(
        home: Scaffold(body: JobProfileResume(profile: _profile)),
      ),
    );

void main() {
  test('only complete, supported attachments are shown', () {
    expect(JobProfileResume.hasResume(_profile), isTrue);
    for (final profile in [
      <String, dynamic>{},
      {'seekerDetails': null},
      {
        'seekerDetails': {'resumeName': 'orphan.pdf'}
      },
      {
        'seekerDetails': {'resumeId': 'id', 'resumeName': 'CV.exe'}
      },
      {..._profile, 'resumeSizeBytes': null},
    ]) {
      expect(JobProfileResume.hasResume(profile), isFalse);
    }
  });

  testWidgets('shows server size and opens the signed-in candidate’s file once',
      (tester) async {
    final requests = <RequestOptions>[];
    final download = Completer<Uint8List>();
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(
        onRequest: (request, handler) async {
          requests.add(request);
          handler.resolve(Response<List<int>>(
              requestOptions: request, data: await download.future));
        },
      ));
    final previews = <MethodCall>[];
    const channel = MethodChannel('gixbee/resume');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      previews.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(_app(dio));
    expect(find.text('CV.PDF'), findsOneWidget);
    expect(find.text('1.5 KB'), findsOneWidget);
    expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);
    expect(requests, isEmpty);
    await tester.tap(find.text('View'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.text('View'));
    final bytes = Uint8List.fromList([37, 80, 68, 70, 45, 255]);
    download.complete(bytes);
    await tester.pumpAndSettle();

    expect(requests.single.path, '/hiring/seeker-resumes/upload-42');
    expect(requests.single.responseType, ResponseType.bytes);
    expect(previews.single.method, 'preview');
    expect(previews.single.arguments, {'extension': 'pdf', 'bytes': bytes});
    expect(find.byType(CircularProgressIndicator), findsNothing);
  }, skip: kIsWeb);

  testWidgets('an unavailable file leaves View available to retry',
      (tester) async {
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(
        onRequest: (request, handler) =>
            handler.reject(DioException(requestOptions: request)),
      ));
    await tester.pumpWidget(_app(dio));
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not open your resume'), findsOneWidget);
    expect(tester.widget<TextButton>(find.bySubtype<TextButton>()).enabled,
        isTrue);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });
}
