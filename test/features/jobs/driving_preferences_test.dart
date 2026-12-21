import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/driving_preferences.dart';
import 'package:gixbee/theme.dart';

void main() {
  test('stored choices use known values and a stable display order', () {
    expect(readDrivingPreferences(null), isEmpty);
    final values =
        readDrivingPreferences(['long_distance', 'invalid', 'local', 'local']);
    expect(values, {'local', 'long_distance'});
    expect(drivingPreferencesLabel(values), 'Local, Long Distance');
  });

  for (final employer in [false, true]) {
    testWidgets(
        'independent selections for ${employer ? 'employer' : 'candidate'}',
        (tester) async {
      var selected = readDrivingPreferences(['long_distance']);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(extensions: const [GxColors.light]),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) => DrivingPreferences(
              employer: employer,
              value: selected,
              onChanged: (next) => update(() => selected = next),
            ),
          ),
        ),
      ));
      expect(find.text('Driving Preferences'), findsOneWidget);
      expect(
        find.text(employer
            ? 'Select all types of driving work available for this job.'
            : 'Select all types of driving work you are willing to accept.'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      expect(
          find.byIcon(Icons.check_box_outline_blank_rounded), findsOneWidget);
      await tester.tap(find.text('Driving within the city and nearby areas.'));
      await tester.pumpAndSettle();
      expect(selected, {'long_distance', 'local'});
      expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));
      await tester.tap(find.text('Long Distance'));
      await tester.pumpAndSettle();
      expect(selected, {'local'});
      await tester.tap(find.text('Local'));
      await tester.pumpAndSettle();
      expect(selected, isEmpty);
    });
  }

  testWidgets('large text and compact phones keep both cards readable',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark().copyWith(extensions: const [GxColors.dark]),
      home: Scaffold(
        body: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
          child: SingleChildScrollView(
            child: SizedBox(
              width: 280,
              child: DrivingPreferences(
                employer: false,
                value: const {'local'},
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    ));
    expect(tester.getTopLeft(find.text('Long Distance')).dy,
        greaterThan(tester.getBottomLeft(find.text('Local')).dy));
    expect(tester.takeException(), isNull);
  });
}
