import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/pro_job_steps.dart';
import 'package:gixbee/features/jobs/pro_skill_provider.dart';
import 'package:gixbee/features/jobs/pro_skill_taxonomy.dart';
import 'package:gixbee/theme.dart';

const _electrician = ProTrade('Electrician', Icons.bolt);
const _plumber = ProTrade('Plumber', Icons.plumbing);
const _fan = ProSkill('s1', 'Fan installation', '');
const _light = ProSkill('s2', 'Light installation', '');

Future<void> _show(WidgetTester tester, Widget child) async {
  await tester.binding.setSurfaceSize(const Size(320, 480));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(extensions: const [GxColors.light]),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: child,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test('a remap never silently converts a job into general requests', () {
    const job = ProJob(trade: _electrician, skills: [_fan]);
    expect(job.valid, isTrue);
    expect(job.matches([_fan, _light]), isTrue);
    expect(job.matches([]), isFalse);
    expect(job.matches([_light]), isFalse);
    expect(job.matches([const ProSkill('s1', 'Wiring', '')]), isFalse);
    expect(job.copyWith(hourlyRate: 99).valid, isFalse);
    expect(job.copyWith(hourlyRate: 501).valid, isFalse);
    expect(job.copyWith(skills: [_fan, _fan]).valid, isFalse);
    const general = ProJob(trade: _plumber, general: true);
    expect(general.matches([]), isTrue);
    expect(general.matches([_fan]), isFalse);
  });

  testWidgets('search only offers master categories not already added',
      (tester) async {
    const newTrade = ProTrade('Tailor', Icons.cut);
    ProTrade? selected;
    await _show(
        tester,
        ProviderScope(
          overrides: [
            proTradesProvider
                .overrideWith((_) async => [_electrician, _plumber, newTrade]),
          ],
          child: ProJobPicker(
            existing: const {'Electrician'},
            selected: null,
            onSelect: (trade) => selected = trade,
          ),
        ));
    expect(find.text('Electrician'), findsNothing);
    expect(find.text('Plumber'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'TAIL');
    await tester.pumpAndSettle();
    expect(find.text('Plumber'), findsNothing);
    await _tap(tester, find.text('Tailor'));
    expect(selected, newTrade);
  });

  testWidgets('mapped skills, slider limits and job-specific file removal',
      (tester) async {
    var job = const ProJob(trade: _electrician, hourlyRate: 740);
    var uploads = 0;
    await _show(
        tester,
        ProviderScope(
          overrides: [
            subSkillsProvider('Electrician')
                .overrideWith((_) async => [_fan, _light]),
          ],
          child: StatefulBuilder(
              builder: (_, update) => ProJobEditor(
                    job: job,
                    uploading: false,
                    onChanged: (next) => update(() => job = next),
                    onUpload: () async {
                      uploads++;
                      return ProDocument(
                          id: 'file$uploads', name: 'Proof $uploads.pdf');
                    },
                  )),
        ));
    await _tap(tester, find.byKey(const ValueKey('s1')));
    await _tap(tester, find.byKey(const ValueKey('s2')));
    expect(job.hourlyRate, 740);
    expect(job.valid, isFalse);
    await _tap(tester, find.text('Use ₹500 / hour'));
    expect(job.valid, isTrue);
    final slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.min, 100);
    expect(slider.max, 500);
    expect(slider.divisions, 400);
    slider.onChanged!(100);
    await tester.pumpAndSettle();
    expect(find.text('₹100 / hour'), findsOneWidget);
    await _tap(tester, find.text('Upload File'));
    await _tap(tester, find.text('Upload File'));
    await _tap(tester, find.byTooltip('Remove Proof 1.pdf'));
    expect(job.toJson(), {
      'name': 'Electrician',
      'hourlyRate': 100,
      'subSkillIds': ['s1', 's2'],
      'documentIds': ['file2'],
    });
    expect(find.text('Proof 2.pdf'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed skill requests require retry before general opt-in',
      (tester) async {
    var attempts = 0;
    var job = const ProJob(trade: _plumber);
    await _show(
        tester,
        ProviderScope(
          retry: (_, __) => null,
          overrides: [
            subSkillsProvider('Plumber').overrideWith((_) async {
              if (++attempts == 1) throw StateError('Offline');
              return <ProSkill>[];
            }),
          ],
          child: ProJobEditor(
            job: job,
            onChanged: (next) => job = next,
            uploading: false,
            onUpload: () async => null,
          ),
        ));
    expect(find.text('Accept general requests'), findsNothing);
    await _tap(tester, find.text('Retry'));
    await _tap(tester, find.text('Accept general requests'));
    expect(job.valid, isTrue);
    expect(job.general, isTrue);
  });

  testWidgets('summary actions target the chosen job and require confirmation',
      (tester) async {
    const jobs = [
      ProJob(trade: _electrician, skills: [_fan]),
      ProJob(trade: _plumber, general: true, hourlyRate: 250),
    ];
    ProJob? edited;
    ProJob? deleted;
    await _show(
        tester,
        ProJobsSummary(
          jobs: jobs,
          onAdd: () {},
          onEdit: (job) => edited = job,
          onDelete: (job) => deleted = job,
        ));
    expect(find.text('Selected Jobs (2)'), findsOneWidget);
    expect(find.text('₹250 / hour'), findsOneWidget);
    await _tap(tester, find.text('Edit').last);
    expect(edited, jobs.last);
    await _tap(tester, find.text('Delete').last);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(deleted, isNull);
    await _tap(tester, find.text('Delete').last);
    expect(find.text('Delete Plumber?'), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Delete')));
    await tester.pumpAndSettle();
    expect(deleted, jobs.last);
    expect(tester.takeException(), isNull);
  });
}
