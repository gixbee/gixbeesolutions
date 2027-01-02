import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/hall_owner/hall_photos_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/shared/models/business.dart';

void main() {
  testWidgets(
      'The gallery requires confirmation and removes only the selected photo',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final business = Business(
      id: 'venue',
      name: 'Venue',
      type: 'SERVICE',
      serviceType: 'HALL',
      ownerId: 'owner',
      status: 'VERIFIED',
    );
    final dio = Dio();
    const hall = '/businesses/venue/halls/main';
    var deletes = 0;
    dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
      if (request.method == 'DELETE') {
        expect(request.path, '$hall/media/entrance');
        deletes++;
        handler.resolve(Response(requestOptions: request, data: {'ok': true}));
        return;
      }
      expect(request.method, 'GET');
      final data = switch (request.path) {
        hall => {'id': 'main', 'name': 'Main hall'},
        '$hall/media' => [
            if (deletes == 0) {'id': 'entrance', 'url': '/media/entrance.jpg'},
            {'id': 'stage', 'url': '/media/stage.jpg'},
          ],
        _ => fail('Unexpected request ${request.path}'),
      };
      handler.resolve(Response(requestOptions: request, data: data));
    }));
    await tester.pumpWidget(ProviderScope(
        overrides: [
          dioProvider.overrideWithValue(dio),
          myBusinessesProvider.overrideWith((ref) async => [business]),
        ],
        child: MaterialApp(
            home: HallPhotosScreen(business: business, hallId: 'main'))));
    await tester.pumpAndSettle();
    expect(find.text('Photos & gallery'), findsOneWidget);
    expect(find.text('Cover photo'), findsOneWidget);
    expect(find.text('Change cover'), findsOneWidget);
    expect(find.text('Gallery'), findsOneWidget);
    expect(find.text('Add photo'), findsOneWidget);
    final remove = find.byTooltip('Delete photo');
    expect(remove, findsNWidgets(2));
    await tester.tap(remove.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(deletes, 0);
    expect(remove, findsNWidgets(2));
    await tester.tap(remove.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(deletes, 1);
    expect(remove, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
