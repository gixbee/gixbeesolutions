import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/business/hiring_application_status_screen.dart';
import 'package:gixbee/features/business/hiring_application_submitted_screen.dart';
import 'package:gixbee/features/business/hiring_business_details_screen.dart';
import 'package:gixbee/features/business/hiring_business_verification_screen.dart';
import 'package:gixbee/features/business/hiring_employer_type_screen.dart';
import 'package:gixbee/features/business/hiring_listing.dart';
import 'package:gixbee/features/business/list_business_type_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/services/journey_tracker.dart';
import 'package:gixbee/shared/models/business.dart';

import 'recording_journey_tracker.dart';

Widget _host(Widget child) => MaterialApp(
      theme: ThemeData(brightness: Brightness.light),
      home: child,
    );

Business _hiringBiz({
  String status = 'PENDING',
  Map<String, dynamic>? hiringProfile = const {'employerKind': 'DIRECT'},
  String? documentUrl,
}) =>
    Business(
      id: 'biz_1',
      name: 'Acme',
      type: 'HIRING',
      ownerId: 'owner_1',
      status: status,
      documentUrl: documentUrl,
      hiringProfile: hiringProfile,
    );

void main() {
  test('hiringOtpPhone normalises Indian mobiles', () {
    expect(hiringOtpPhone('9876543210'), '+919876543210');
    expect(hiringOtpPhone('+91 98765 43210'), '+919876543210');
  });

  test('sameHiringPhone matches last 10 digits', () {
    expect(sameHiringPhone('+919876543210', '9876543210'), isTrue);
    expect(sameHiringPhone('1111111111', '2222222222'), isFalse);
  });

  test('hiringDomainMatched requires the same non-consumer domain', () {
    expect(hiringDomainMatched('hr@acme.com', 'jobs@acme.com'), isTrue);
    expect(hiringDomainMatched('hr@gmail.com', 'jobs@gmail.com'), isFalse);
    expect(hiringDomainMatched('hr@acme.com', 'jobs@other.com'), isFalse);
    expect(hiringDomainMatched('not-an-email', 'jobs@acme.com'), isFalse);
  });

  test('HiringListingDraft profile json keeps employer kind and pin', () {
    final draft = HiringListingDraft(
      employerKind: HiringEmployerKind.staffing,
      industries: const ['Healthcare'],
      roleInBusiness: 'Recruiter',
      authorised: true,
      lat: 8.52,
      lng: 76.94,
      pinLabel: 'Technopark Phase 1',
      pinSub: 'Thiruvananthapuram, Kerala',
      otherDocumentType: 'Shop Act',
      documentName: 'shop-act.pdf',
    );
    final json = draft.toProfileJson();
    expect(json['employerKind'], 'STAFFING');
    expect(json['industries'], ['Healthcare']);
    expect(json['lat'], 8.52);
    expect(json['pinLabel'], 'Technopark Phase 1');
    expect(json['otherDocumentType'], 'Shop Act');
    expect(json['documentName'], 'shop-act.pdf');
    expect(json.containsKey('reviewNote'), isFalse);
  });

  test('fromBusiness rebuilds a resubmit draft and requires a fresh tick', () {
    final draft = HiringListingDraft.fromBusiness(_hiringBiz(
      status: 'NEEDS_CHANGES',
      documentUrl: '/uploads/gst.pdf',
      hiringProfile: {
        'employerKind': 'DIRECT',
        'industries': ['Retail'],
        'roleInBusiness': 'Owner',
        'registrationType': 'GST Certificate',
        'workEmail': 'hr@shop.com',
        'reviewNote': 'Business registration document is unclear.',
        'phoneVerified': true,
        'lat': 8.4,
        'lng': 76.9,
      },
    ));
    expect(draft.isResubmit, isTrue);
    expect(draft.employerKind, HiringEmployerKind.direct);
    expect(draft.roleInBusiness, 'Owner');
    expect(draft.registrationType, 'GST Certificate');
    expect(draft.documentUrl, '/uploads/gst.pdf');
    expect(draft.authorised, isFalse);
    expect(draft.reviewNote, 'Business registration document is unclear.');
  });

  test('missing, unrecognised and agency kinds cannot register or resubmit',
      () async {
    final repository = BusinessRepository(Dio());
    for (final kind in [null, 'AGENCY', 'STAFFING', 'direct']) {
      final business = _hiringBiz(
        status: 'VERIFIED',
        hiringProfile: kind == null ? null : {'employerKind': kind},
      );
      expect(business.canHire, isFalse);
      await expectLater(repository.registerBusiness(business), throwsStateError);
      await expectLater(
        repository.updateBusiness(business.id, {
          'hiringProfile': business.hiringProfile,
        }),
        throwsStateError,
      );
      if (kind != 'STAFFING') {
        expect(() => HiringListingDraft.fromBusiness(business), throwsStateError);
      }
    }
    expect(_hiringBiz().canHire, isFalse);
    expect(_hiringBiz(status: 'VERIFIED').canHire, isTrue);
  });

  testWidgets('Add Business carries the workspace style into hiring setup',
      (tester) async {
    final journey = RecordingJourneyTracker();
    await tester.pumpWidget(ProviderScope(
      overrides: [journeyTrackerProvider.overrideWithValue(journey)],
      child: _host(const ListBusinessTypeScreen()),
    ));
    await tester.pump();
    expect(find.text('Add Business'), findsOneWidget);
    expect(find.text('Hiring Business'), findsOneWidget);
    expect(find.textContaining('Staffing'), findsNothing);
    expect(find.text('Hiring Agency'), findsNothing);
    expect(find.text('Service Business'), findsOneWidget);
    expect(find.text('Rental Business'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    final selectType = tester.element(find.text('Add Business'));
    final workspacePrimary = Theme.of(selectType).colorScheme.primary;
    await tester.tap(find.text('Hiring Business'));
    await tester.pump();
    expect(journey.calls.single.event, 'category_selected');
    expect(journey.calls.single.selection, 'HIRING');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(HiringEmployerTypeScreen), findsOneWidget);
    final nextStep = tester.element(find.text('Direct Employer'));
    expect(Theme.of(nextStep).colorScheme.primary, workspacePrimary);
  });

  testWidgets('Continue opens direct employer details without a selection',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentUserProvider.overrideWith((ref) async => null),
        journeyTrackerProvider.overrideWithValue(RecordingJourneyTracker()),
      ],
      child: _host(const HiringEmployerTypeScreen()),
    ));
    await tester.pump();
    expect(find.text('Hiring Business'), findsOneWidget);
    expect(find.text('Step 1 of 2'), findsOneWidget);
    expect(find.text('Direct Employer'), findsOneWidget);
    expect(find.textContaining('Agency'), findsNothing);
    expect(find.textContaining('Staffing'), findsNothing);
    expect(find.text('Continue').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    final screen = tester.widget<HiringBusinessDetailsScreen>(
        find.byType(HiringBusinessDetailsScreen));
    expect(screen.employerKind, HiringEmployerKind.direct);
    expect(find.text('Step 2 of 2'), findsOneWidget);
    expect(find.text('Continue to Verification'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(HiringEmployerTypeScreen), findsOneWidget);
  });

  testWidgets('old agency routes cannot start, resubmit, or open hiring',
      (tester) async {
    final business = _hiringBiz(
      status: 'VERIFIED',
      hiringProfile: const {'employerKind': 'STAFFING'},
    );
    final draft = HiringListingDraft.fromBusiness(business);
    expect(draft.employerKind, HiringEmployerKind.staffing);
    for (final screen in [
      HiringBusinessDetailsScreen(employerKind: draft.employerKind),
      HiringBusinessVerificationScreen(draft: draft),
      HiringApplicationStatusScreen(business: business),
    ]) {
      await tester.pumpWidget(ProviderScope(child: _host(screen)));
      await tester.pump();
      expect(find.text(directHiringNotice), findsOneWidget);
      expect(find.text('Continue to Verification'), findsNothing);
      expect(find.text('Submit Application'), findsNothing);
      expect(find.text('Open Hiring Dashboard'), findsNothing);
    }
  });

  testWidgets('under-review screen shows submitted status and Go to Home',
      (tester) async {
    await tester.pumpWidget(_host(const HiringApplicationSubmittedScreen()));
    await tester.pump();
    expect(find.text('Application Submitted'), findsOneWidget);
    expect(find.text("We're reviewing your business details."), findsOneWidget);
    expect(find.text('UNDER REVIEW'), findsOneWidget);
    expect(find.text("We'll notify you when verification is complete."),
        findsOneWidget);
    expect(find.text('Go to Home'), findsOneWidget);
    expect(find.text('View Application'), findsNothing);
  });

  testWidgets('submitted screen offers View Application when business is known',
      (tester) async {
    await tester.pumpWidget(
        _host(HiringApplicationSubmittedScreen(business: _hiringBiz())));
    await tester.pump();
    expect(find.text('View Application'), findsOneWidget);
  });

  testWidgets('verification follows registration without a third numbered step',
      (tester) async {
    final journey = RecordingJourneyTracker();
    await tester.pumpWidget(ProviderScope(
      overrides: [journeyTrackerProvider.overrideWithValue(journey)],
      child: _host(HiringBusinessVerificationScreen(
        draft: HiringListingDraft(
          employerKind: HiringEmployerKind.direct,
          name: 'Acme',
          industries: const ['Retail'],
          phoneVerified: true,
          lat: 8.52,
          lng: 76.94,
        ),
      )),
    ));
    await tester.pump();
    expect(find.text('Verify Your Business'), findsOneWidget);
    expect(journey.calls.single.event, 'verification_viewed');
    expect(find.text('Step 3 of 3'), findsNothing);
    expect(find.text('HIRING'), findsOneWidget);
    expect(find.text('Verify your business'), findsOneWidget);
    expect(find.text('YOUR ROLE'), findsOneWidget);
    expect(find.text('BUSINESS REGISTRATION'), findsOneWidget);
    expect(find.text('Upload Registration Document'), findsOneWidget);
    expect(find.text('JPG, PNG or PDF up to 5MB'), findsOneWidget);
    expect(find.text('WORK EMAIL'), findsOneWidget);
    expect(find.text('Verification Summary'), findsOneWidget);
    expect(find.text('Phone Verified'), findsOneWidget);
    expect(find.text('Business Details'), findsOneWidget);
    expect(find.text('Location Added'), findsOneWidget);
    expect(find.text('Registration Document'), findsOneWidget);
    expect(find.text('Business Verified'), findsNothing);
    expect(find.text('Business Verified ✓'), findsNothing);
    expect(find.text('Registration Number'), findsNothing);
    expect(find.text('Submit Application'), findsOneWidget);
    expect(
      find.text(
          'Your uploaded documents are used only for verification and are not shown publicly to candidates.'),
      findsOneWidget,
    );
  });

  testWidgets('needs-changes status shows requested edits and resubmit',
      (tester) async {
    await tester.pumpWidget(_host(HiringApplicationStatusScreen(
      business: _hiringBiz(
        status: 'NEEDS_CHANGES',
        hiringProfile: {
          'employerKind': 'DIRECT',
          'reviewNote': 'Business registration document is unclear.',
        },
      ),
    )));
    await tester.pump();
    expect(find.text('Verification Needs Changes'), findsOneWidget);
    expect(find.text('Business registration document is unclear.'),
        findsOneWidget);
    expect(find.text('NEEDS CHANGES'), findsOneWidget);
    expect(find.text('Update & Resubmit'), findsOneWidget);
  });

  testWidgets('direct verification sends the company and consent for review',
      (tester) async {
    final requests = <RequestOptions>[];
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        requests.add(options);
        handler.resolve(Response(
          requestOptions: options,
          data: {...options.data as Map<String, dynamic>, 'id': 'company-1'},
        ));
      }));
    final draft = HiringListingDraft(
      employerKind: HiringEmployerKind.direct,
      name: 'Acme',
      industries: const ['Retail'],
      roleInBusiness: 'Owner',
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        journeyTrackerProvider.overrideWithValue(RecordingJourneyTracker()),
        businessRepositoryProvider.overrideWithValue(BusinessRepository(dio)),
      ],
      child: _host(HiringBusinessVerificationScreen(draft: draft)),
    ));
    final confirm = find.textContaining('authorised to hire directly');
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit Application'));
    await tester.pumpAndSettle();
    final request = requests.single;
    expect(request.path, '/businesses');
    expect(request.method, 'POST');
    expect(request.data['name'], 'Acme');
    expect(request.data['type'], 'HIRING');
    expect(request.data['hiringProfile']['employerKind'], 'DIRECT');
    expect(request.data['hiringProfile']['authorised'], isTrue);
    expect(find.text('UNDER REVIEW'), findsOneWidget);
  });

  testWidgets('verified status unlocks the hiring dashboard', (tester) async {
    await tester.pumpWidget(_host(HiringApplicationStatusScreen(
      business: _hiringBiz(status: 'VERIFIED'),
    )));
    await tester.pump();
    expect(find.text('Business Verified ✓'), findsOneWidget);
    expect(find.text('Your business is now verified. You can start posting jobs.'),
        findsOneWidget);
    expect(find.text('Open Hiring Dashboard'), findsOneWidget);
  });
}
