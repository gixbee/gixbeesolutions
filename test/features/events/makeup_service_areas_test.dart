import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/service_areas_flow_screen.dart';
import 'package:gixbee/repositories/events_repository.dart';
import 'package:gixbee/shared/models/business.dart';

class _AreasRepository extends EventsRepository {
  _AreasRepository({this.registered = true}) : super(Dio());
  final bool registered;
  Map<String, dynamic>? saved;
  int? savedRevision;

  @override
  Future<Map<String, dynamic>> catalogue(
          String businessId, String service) async =>
      {
        'revision': 7,
        'catalogue': {
          'serviceAreaIds': <String>[],
          'items': [
            {'name': 'Makeup'}
          ]
        },
        if (registered)
          'registeredArea': {
            'stateId': 'KL',
            'stateName': 'Kerala',
            'districtId': 'tsr',
            'districtName': 'Thrissur',
          },
      };

  @override
  Future<Map<String, dynamic>> serviceGeography() async => {
        'states': [
          {'id': 'KL', 'name': 'Kerala'},
          {'id': 'TN', 'name': 'Tamil Nadu'},
        ],
        'districts': [
          {'id': 'tsr', 'name': 'Thrissur', 'stateName': 'Kerala'},
          {'id': 'ekm', 'name': 'Ernakulam', 'stateName': 'Kerala'},
          {'id': 'che', 'name': 'Chennai', 'stateName': 'Tamil Nadu'},
          {'id': 'mad', 'name': 'Madurai', 'stateName': 'Tamil Nadu'},
        ],
      };

  @override
  Future<Map<String, dynamic>> saveCatalogue(String businessId, String service,
      int revision, Map<String, dynamic> catalogue) async {
    savedRevision = revision;
    saved = catalogue;
    return {};
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).first;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester, _AreasRepository repository,
    {String service = 'MAKEUP'}) async {
  await tester.binding.setSurfaceSize(const Size(380, 790));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [eventsRepositoryProvider.overrideWithValue(repository)],
    child: MaterialApp(
        home: Builder(
      builder: (context) => Scaffold(
          body: TextButton(
        onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<Set<String>>(
              builder: (_) => ServiceAreasFlowScreen(
                business: Business(
                    id: 'biz',
                    name: 'Studio',
                    type: 'SERVICE',
                    ownerId: 'owner',
                    status: 'VERIFIED'),
                service: service,
              ),
            )),
        child: const Text('Open'),
      )),
    )),
  ));
  await _tap(tester, 'Open');
}

void main() {
  testWidgets(
      'registered state and district stay selected through bulk toggles, edit and save',
      (tester) async {
    final repository = _AreasRepository();
    await _open(tester, repository);
    CheckboxListTile tile(String name) => tester
        .widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, name));
    expect(tile('Kerala').onChanged, isNull);
    await _tap(tester, 'All states and districts');
    await _tap(tester, 'All states and districts');
    expect(tile('Kerala').value, isTrue);
    expect(tile('Tamil Nadu').value, isFalse);
    await tester.enterText(find.byType(TextField), 'tamil');
    await tester.pumpAndSettle();
    expect(find.text('Kerala'), findsNothing);
    await _tap(tester, 'Tamil Nadu');
    await _tap(tester, 'Continue');
    expect(tile('Thrissur').onChanged, isNull);
    await _tap(tester, 'All districts in Kerala');
    await _tap(tester, 'All districts in Kerala');
    expect(tile('Thrissur').value, isTrue);
    expect(tile('Ernakulam').value, isFalse);
    await _tap(tester, 'Continue');
    expect(find.text('Select at least one district in Tamil Nadu.'),
        findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'chenn');
    await tester.pumpAndSettle();
    expect(find.text('Madurai'), findsNothing);
    await _tap(tester, 'Chennai');
    await _tap(tester, 'Continue');
    expect(find.text('Review your service areas'), findsOneWidget);
    expect(tester.widget<Chip>(find.widgetWithText(Chip, 'Thrissur')).onDeleted,
        isNull);
    await _tap(tester, 'Edit');
    await _tap(tester, 'Ernakulam');
    await _tap(tester, 'Continue');
    await _tap(tester, 'Save Service Areas');
    expect(repository.savedRevision, 7);
    expect(repository.saved?['serviceAreaIds'], ['KL', 'che']);
    expect(repository.saved?['items'].single['name'], 'Makeup');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('skipping manually selected states does not persist a change',
      (tester) async {
    final repository = _AreasRepository(registered: false);
    await _open(tester, repository);
    await _tap(tester, 'Kerala');
    await _tap(tester, 'Skip');
    expect(find.text('Open'), findsOneWidget);
    expect(repository.saved, isNull);
  });

  testWidgets('other service flows retain city selection and clearing',
      (tester) async {
    final repository = _AreasRepository();
    await _open(tester, repository, service: 'CATERING');
    expect(find.text('Skip'), findsNothing);
    await _tap(tester, 'Kerala');
    await _tap(tester, 'Continue');
    expect(find.text('All cities in Kerala'), findsOneWidget);
    await _tap(tester, 'Continue');
    expect(find.text('No cities selected. Saving clears your service areas.'),
        findsOneWidget);
  });
}
