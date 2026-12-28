import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/pro_skill_provider.dart';
import 'package:gixbee/features/jobs/register_pro_screen.dart';
import 'package:gixbee/features/profile/strikes_screen.dart';
import 'package:gixbee/features/profile/worker_profile_card.dart';
import 'package:gixbee/features/worker/go_live_screen_widgets.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/talent_repository.dart';
import 'package:gixbee/repositories/worker_repository.dart';
import 'package:gixbee/shared/models/worker.dart';

class _Talent extends TalentRepository {
  _Talent(this.status) : super(Dio());
  final Map<String, dynamic> status;

  @override
  Future<Map<String, dynamic>> getProfile() async => {};

  @override
  Future<Map<String, dynamic>> getProRegistration() async => status;
}

void main() {
  for (final review in [
    ({'professionalStatus': 'PENDING', 'submitted': true}, 'Pending Review'),
    ({'professionalStatus': 'REJECTED', 'submitted': true}, 'Changes required'),
  ]) {
    testWidgets('Register Pro reports manual review only for ${review.$1}',
        (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          talentRepositoryProvider.overrideWithValue(_Talent(review.$1)),
          currentUserProvider.overrideWith((_) async => null),
          proTradesProvider.overrideWith((_) async => []),
        ],
        child: const MaterialApp(home: RegisterProScreen()),
      ));
      await tester.pumpAndSettle();
      expect(find.text(review.$2), findsOneWidget);
      expect(find.textContaining('Aadhaar'), findsNothing);
      expect(find.textContaining('OTP'), findsNothing);
    });
  }

  testWidgets('Go Live uses the professional review label', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: GoLiveVerificationBadge(status: 'VERIFIED')),
    ));
    expect(find.text('Profile approved'), findsOneWidget);
    expect(find.textContaining('Aadhaar'), findsNothing);
  });

  testWidgets(
      'The ledger shows a pending appeal without a second submit action',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        myStrikesProvider.overrideWith((_) async => {
              'strikeCount': 3,
              'suspended': true,
              'threshold': 3,
              'strikes': [
                {
                  'id': 's1',
                  'type': 'GPS_FORFEIT',
                  'status': 'APPEALED',
                  'reason': 'No progress',
                  'appealMessage': 'Lost GPS'
                },
              ],
            }),
      ],
      child: const MaterialApp(home: StrikesScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Suspended from going live'), findsOneWidget);
    expect(find.text('Appeal under review'), findsOneWidget);
    expect(find.text('Lost GPS'), findsOneWidget);
    expect(find.text('Appeal this strike'), findsNothing);
  });

  testWidgets(
      'A missing worker photo uses the name initial without a network image',
      (tester) async {
    final worker = Worker.fromMap({
      'id': 'test',
      'name': 'Arun',
      'title': 'Electrician',
      'bio': '',
      'rating': 4,
      'hourly_rate': 100,
      'image_url': null,
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: WorkerProfileCard(worker: worker)),
    ));
    expect(find.text('A'), findsOneWidget);
    expect(find.text('₹100/hr'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('directory cards show saved job rates instead of their average',
      (tester) async {
    final worker = Worker.fromMap({
      'id': 'worker',
      'name': 'Arun',
      'title': 'Electrician',
      'bio': '',
      'rating': 4,
      'hourly_rate': 229,
      'skills': ['Driver', 'Electrician'],
      'hourlyRates': {'Driver': 179, 'Electrician': 279.0},
    });
    expect(Worker.fromMap(worker.toMap()).hourlyRates, worker.hourlyRates);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: SizedBox(width: 320, child: WorkerProfileCard(worker: worker))),
    ));
    expect(find.textContaining('Electrician ₹279/hr'), findsOneWidget);
    expect(find.textContaining('Driver ₹179/hr'), findsOneWidget);
    expect(find.textContaining('₹229'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
