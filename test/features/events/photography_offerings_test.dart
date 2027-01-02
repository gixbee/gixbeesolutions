import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/events/photography_customer_flow_screen.dart';
import 'package:gixbee/features/events/photography_offer_preview.dart';
import 'package:gixbee/features/events/photography_offerings.dart';
import 'package:gixbee/features/events/photography_owner_pricing.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/widgets/business_workspace.dart';

typedef _Item = Map<String, dynamic>;

final _studio = Business(
  id: 'studio',
  name: 'Lotus',
  type: 'SERVICE',
  serviceType: 'PHOTOGRAPHY',
  ownerId: 'owner',
  status: 'VERIFIED',
);

const _package = <String, dynamic>{
  'id': 'wedding',
  'kind': 'PACKAGE',
  'active': true,
  'price': 40000,
  'name': 'Wedding',
  'packageLevel': 'Basic',
  'description': 'Basic wedding coverage',
  'functions': ['Wedding'],
  'paymentSplit': [
    {'label': 'Advance', 'percent': 100},
  ],
  'metadata': {'owner': 'studio'},
};

const _service = <String, dynamic>{
  'id': 'individual',
  'kind': 'ITEM',
  'active': true,
  'price': 2000,
  'name': 'Headshots',
  'category': 'Portrait & Family',
  'duration': '2 hours',
  'includes': '4 portraits',
};

Future<List<_Item>> _open(
  WidgetTester tester, {
  bool packages = true,
  Size size = const Size(390, 1600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final items = [_package, _service];
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: BusinessWorkspace(
          builder: (_) => StatefulBuilder(
            builder: (context, rebuild) => PhotographyOfferings(
              business: _studio,
              items: items,
              packages: packages,
              busy: false,
              onReload: () async {},
              onSave: (next) async {
                rebuild(() {
                  final idx = items.indexWhere(
                    (row) => row['id'] == next['id'],
                  );
                  if (idx < 0) {
                    items.add(next);
                  } else {
                    items[idx] = next;
                  }
                });
                return true;
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return items;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test('status filters respect legacy drafts, paused and archived rows', () {
    final rows = [
      _package,
      _service,
      {..._package, 'id': 'paused', 'active': false, 'ownerStatus': 'paused'},
      {..._package, 'id': 'hidden', 'active': false, 'ownerStatus': 'archived'},
      {..._package, 'id': 'old', 'active': false},
    ];
    Iterable ids(String status) => PhotographyOwnerPrice.visible(
          rows,
          packages: true,
          status: status,
        ).map((r) => r['id']);
    expect(ids('all'), ['wedding', 'paused', 'old']);
    expect(ids('draft'), ['old']);
    expect(ids('paused'), ['paused']);
    expect(ids('archived'), ['hidden']);
  });

  testWidgets('narrow package view pauses and edits price without publishing', (
    tester,
  ) async {
    final rows = await _open(tester, size: const Size(320, 760));
    expect(find.text('Headshots'), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(rows.first['active'], false);
    expect(rows.first['ownerStatus'], 'paused');
    await _tap(tester, 'Manage');
    await _tap(tester, 'Edit price');
    await tester.enterText(find.byType(TextField).first, '101');
    await tester.enterText(find.byType(TextField).last, '95');
    await _tap(tester, 'Save price');
    expect(rows.first['price'], 40000);
    await tester.enterText(find.byType(TextField).last, '50');
    await _tap(tester, 'Save price');
    expect(rows.first, {
      ..._package,
      'listPrice': 101,
      'discountPct': 50,
      'price': 51,
      'ownerStatus': 'paused',
      'active': false,
    });
    expect(rows.last, _service);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'section edits retain unrelated package fields and duplicate as draft',
    (tester) async {
      final rows = await _open(tester);
      await _tap(tester, 'Manage');
      await _tap(tester, 'Customer requirements');
      await tester.enterText(find.byType(TextField), 'Bring the invitation');
      await _tap(tester, 'Save changes');
      expect(rows.first, {
        ..._package,
        'customerRequirements': 'Bring the invitation',
      });
      await _tap(tester, 'Duplicate as draft');
      expect(rows.length, 3);
      expect(rows.last['active'], false);
      expect(rows.last['ownerStatus'], 'draft');
      expect(rows.last['id'], isNot(rows.first['id']));
      expect(rows.last['customerRequirements'], 'Bring the invitation');
      expect(rows.first['active'], true);
      expect(find.text('Wedding (copy)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('individual service preview, archive confirmation and restore', (
    tester,
  ) async {
    final rows = await _open(tester, packages: false);
    expect(find.text('Wedding'), findsNothing);
    await _tap(tester, 'Manage');
    await _tap(tester, 'Preview customer details');
    final details = tester.widget<PhotographyCustomerDetailScreen>(
      find.byType(PhotographyCustomerDetailScreen),
    );
    expect(details.preview, isTrue);
    expect(details.vendor['name'], 'Lotus');
    expect(details.item, _service);
    expect(find.text('Event date'), findsNothing);
    expect(find.text('Customize Requirements'), findsNothing);
    expect(find.text('Initiate Interest'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _tap(tester, 'Archive service');
    await _tap(tester, 'Cancel');
    expect(rows.last, _service);
    await _tap(tester, 'Archive service');
    await _tap(tester, 'Archive');
    expect(rows.last['active'], isFalse);
    expect(rows.last['ownerStatus'], 'archived');
    await _tap(tester, 'Restore & publish');
    expect(rows.last['active'], true);
    expect(rows.last['id'], 'individual');
    expect(rows.first, _package);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Share PDF sends a generated document only when the owner asks',
    (tester) async {
      const channel = MethodChannel('gixbee/photography');
      final messenger = tester.binding.defaultBinaryMessenger;
      Completer<MethodCall>? shared;
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        shared?.complete(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(MaterialApp(
          home: PhotographyOfferPreview(
        business: _studio,
        offer: _package,
      )));
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(find.text('Download PDF'), findsOneWidget);
      final button = tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Share PDF'));
      final call = await tester.runAsync(() async {
        // Rendering uses a real engine image and an isolate. Complete the
        // platform callback in that same zone rather than the test clock.
        shared = Completer<MethodCall>();
        button.onPressed!();
        return shared!.future.timeout(const Duration(seconds: 15));
      });
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(call?.method, 'shareOffer');
      expect(latin1.decode((call!.arguments as Uint8List).sublist(0, 8)),
          '%PDF-1.4');
    },
  );
  testWidgets(
    'customer copy renders a complete PDF with a valid cross-reference offset',
    (tester) async {
      final data = await tester.runAsync(
        () => photographyPdf('Lotus', _package),
      );
      expect(data, isNotNull);
      final document = latin1.decode(data!);
      expect(document, startsWith('%PDF-1.4'));
      final offset = int.parse(
        document.split('startxref\n').last.split('\n').first,
      );
      expect(document.substring(offset), startsWith('xref\n'));
      expect(document, endsWith('%%EOF\n'));
    },
  );
}
