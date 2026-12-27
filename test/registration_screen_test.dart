import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/auth/registration_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets('Correcting the name clears its error without another Continue',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: RegistrationScreen())),
    );

    final confirmation = find.byType(CheckboxListTile);
    await tester.ensureVisible(confirmation);
    await tester.tap(confirmation);
    await tester.pumpAndSettle();
    expect(find.text('Enter the full name on your document'), findsNothing);

    final next = find.text('Continue');
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('Enter the full name on your document'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(confirmation).isError, isFalse);

    final name = find.byType(TextFormField);
    await tester.ensureVisible(name);
    await tester.enterText(name, 'Nithin');
    await tester.pumpAndSettle();
    expect(find.text('Enter the full name on your document'), findsNothing);
    expect(find.text('Select your date of birth'), findsOneWidget);
  });

  testWidgets(
      'Continue starts live validation and only submits a valid profile',
      (tester) async {
    tester.view.physicalSize = const Size(420, 1250);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final requests = <RequestOptions>[];
    const photoUrl = '/uploads/11111111-1111-1111-1111-111111111111.jpg';
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      requests.add(request);
      handler.resolve(Response(
        requestOptions: request,
        data: request.path == '/uploads/image' ? {'url': photoUrl} : {},
      ));
    }));

    final photo = img.encodeJpg(img.Image(width: 2, height: 2));
    var cancelPicker = true;
    await tester.pumpWidget(ProviderScope(
      overrides: [dioProvider.overrideWithValue(dio)],
      child: MaterialApp(
        home: RegistrationScreen(
            pickPhoto: (_) async => cancelPicker ? null : photo),
      ),
    ));

    const photoError = 'Add a profile photo';
    const nameError = 'Enter the full name on your document';
    const dateError = 'Select your date of birth';
    const genderError = 'Select the gender shown on your document';
    const confirmationError = 'Confirm that your details match your document.';
    const allErrors = {
      photoError,
      nameError,
      dateError,
      genderError,
      confirmationError
    };

    void expectErrors(Set<String> errors) {
      for (final message in allErrors) {
        expect(find.text(message),
            errors.contains(message) ? findsOneWidget : findsNothing);
      }
      final decoratedErrors = tester
          .widgetList<InputDecorator>(find.byType(InputDecorator))
          .map((input) => input.decoration.errorText)
          .whereType<String>();
      expect(
          decoratedErrors,
          unorderedEquals(
              errors.intersection({nameError, dateError, genderError})));
      expect(
          tester
              .widget<CheckboxListTile>(find.byType(CheckboxListTile))
              .isError,
          errors.contains(confirmationError));
      expect(requests, isEmpty);
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    final name = find.byType(TextFormField);
    final confirm = find.byType(CheckboxListTile);
    final next = find.text('Continue');
    expectErrors({});
    await tester.enterText(name, '   ');
    await tester.pumpAndSettle();
    expectErrors({});
    await tap(next);
    expectErrors(allErrors);

    await tap(find.text('Add profile photo'));
    expectErrors(allErrors);
    cancelPicker = false;
    await tap(find.text('Add profile photo'));
    expectErrors({nameError, dateError, genderError, confirmationError});

    await tester.enterText(name, ' Nithin ');
    await tester.pumpAndSettle();
    expectErrors({dateError, genderError, confirmationError});
    await tap(find.byIcon(Icons.calendar_month_outlined));
    await tap(find.text('OK'));
    expectErrors({genderError, confirmationError});
    await tap(find.byType(DropdownButtonFormField<String>));
    await tap(find.text('Male').last);
    expectErrors({confirmationError});
    await tap(confirm);
    expectErrors({});

    // A corrected field must become invalid again if cleared.
    await tester.enterText(name, '  ');
    await tester.pumpAndSettle();
    expectErrors({nameError});
    await tester.enterText(name, ' Nithin ');
    await tester.pumpAndSettle();
    await tap(confirm);
    expectErrors({confirmationError});
    await tap(next);
    expectErrors({confirmationError});
    await tap(confirm);
    expectErrors({});

    await tap(next);
    expect(
        requests.map((r) => r.path), ['/uploads/image', '/auth/profile/setup']);
    expect(requests.last.data, {
      'name': 'Nithin',
      'dateOfBirth': matches(RegExp(r'^\d{4}-01-01$')),
      'gender': 'MALE',
      'profileImageUrl': photoUrl,
      'confirmedMatchesDocument': true,
    });
  });
}
