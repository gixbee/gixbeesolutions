import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/job_matching_details_screen.dart';

void main() {
  testWidgets('disability labels fit above the fields at large text sizes',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: const JobMatchingDetailsScreen(details: {}, languages: []),
        ),
      ),
    );

    final question = find.text('Do you have a disability? (optional)');
    await tester.scrollUntilVisible(question, 200);
    final status = find.ancestor(
      of: find.text('Leave blank'),
      matching: find.byType(DropdownButtonFormField<String>),
    );
    await Scrollable.ensureVisible(tester.element(status), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(
        tester.getRect(question).bottom, lessThan(tester.getRect(status).top));
    final fieldLeft = tester.getRect(status).left;
    expect(tester.getRect(question).left, fieldLeft);

    await tester.tap(find.text('Leave blank'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yes').last);
    await tester.pumpAndSettle();

    final percentageLabel = find.text('Disability percentage');
    await tester.scrollUntilVisible(
      percentageLabel,
      180,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final percentage = find.byType(TextField);
    expect(tester.getRect(percentageLabel).bottom,
        lessThan(tester.getRect(percentage).top));
    expect(tester.getRect(percentageLabel).left, fieldLeft);
    expect(tester.takeException(), isNull);
  });
}
