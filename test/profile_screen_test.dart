// Gixbee 2026 — composed-screen widget test for ProfileScreen.
//
// `ProfileScreen` (`lib/features/profile/profile_screen.dart`) is a
// `ConsumerWidget` that composes Riverpod providers:
//   1. `currentUserProvider`      (FutureProvider<User?>)          -> hero card
//   2. `userStatsProvider`        (FutureProvider<Map<String,int>>)-> stats row
//   3. `themeChoiceProvider`      (NotifierProvider)               -> Appearance
//   4. `mainTabIndexProvider`     (StateProvider<int>)             -> Back nav
//   5. `authTokenServiceProvider` (Provider<AuthTokenService>)     -> Sign Out
//
// NETWORK IMAGE: `GxProfileAvatar` / `WelcomeScreen` may trigger HTTP requests
// (avatar or google_fonts). We install an `HttpOverrides` shim returning 200 +
// a valid 1x1 transparent PNG so the image layer never throws under test.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/core/main_tab_provider.dart';
import 'package:gixbee/core/navigator_key.dart';
import 'package:gixbee/features/onboarding/welcome_screen.dart';
import 'package:gixbee/features/profile/profile_screen.dart';
import 'package:gixbee/repositories/auth_repository.dart';
import 'package:gixbee/repositories/profile_repository.dart';
import 'package:gixbee/services/auth_token_service.dart';
import 'package:gixbee/shared/models/user.dart';
import 'package:gixbee/shared/widgets/gx_network_error.dart';

// ---------------------------------------------------------------------------
// Network-image mock (self-contained; no external package).
// ---------------------------------------------------------------------------

final Uint8List _kTransparentPng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82, //
]);

class _MockImageHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _MockHttpClient();
}

class _MockHttpClient implements HttpClient {
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _MockHttpClientRequest();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _MockHttpClientRequest();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MockHttpClientRequest implements HttpClientRequest {
  @override
  final HttpHeaders headers = _MockHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _MockHttpClientResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MockHttpHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MockHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  int get statusCode => 200;

  @override
  int get contentLength => _kTransparentPng.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable(<List<int>>[_kTransparentPng]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

// ---------------------------------------------------------------------------
// Fakes + fixtures.
// ---------------------------------------------------------------------------

/// Fake [AuthTokenService] that avoids platform channels and records token
/// deletion during `forceLogoutToWelcomeFromWidget`.
class _FakeAuthTokenService extends AuthTokenService {
  bool _hasToken;
  bool deleted = false;

  _FakeAuthTokenService({bool hasToken = true}) : _hasToken = hasToken;

  @override
  Future<String?> getToken() async => _hasToken ? 'test-access' : null;

  @override
  Future<bool> hasToken() async => _hasToken;

  @override
  Future<void> deleteToken() async {
    deleted = true;
    _hasToken = false;
  }
}

/// Builds a [User] with the fields ProfileScreen renders; the rest default.
User _user({
  String id = 'u1',
  String name = 'Ada Lovelace',
  String phone = '+919999999999',
  bool available = true,
}) =>
    User(
      id: id,
      phone: phone,
      name: name,
      isAvailableForWork: available,
    );

// ---------------------------------------------------------------------------
// Host.
// ---------------------------------------------------------------------------

Widget _host({
  required FutureOr<User?> Function(Ref ref) user,
  FutureOr<Map<String, int>> Function(Ref ref)? stats,
  _FakeAuthTokenService? tokenService,
  bool useRootNavigatorKey = false,
  ProviderContainer? container,
}) {
  final overrides = [
    currentUserProvider.overrideWith(user),
    userStatsProvider.overrideWith(
        stats ?? (ref) async => {'bookings': 3, 'saved': 2, 'reviews': 5}),
    authTokenServiceProvider
        .overrideWithValue(tokenService ?? _FakeAuthTokenService()),
  ];

  final app = MaterialApp(
    navigatorKey: useRootNavigatorKey ? rootNavigatorKey : null,
    theme: ThemeData(brightness: Brightness.dark),
    home: const ProfileScreen(),
  );

  if (container != null) {
    return UncontrolledProviderScope(container: container, child: app);
  }
  return ProviderScope(
    retry: (retryCount, error) => null,
    overrides: overrides,
    child: app,
  );
}

void _phoneView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 6000);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

void main() {
  HttpOverrides? previous;

  setUpAll(() {
    previous = HttpOverrides.current;
    HttpOverrides.global = _MockImageHttpOverrides();
  });

  tearDownAll(() {
    HttpOverrides.global = previous;
  });

  group('ProfileScreen', () {
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump();
    }

    testWidgets('chrome — title, section labels, menu rows, name + stats',
        (tester) async {
      _phoneView(tester);
      await tester.pumpWidget(_host(user: (ref) async => _user()));
      await settle(tester);

      // Header + section labels.
      expect(find.text('My Profile'), findsOneWidget);
      expect(find.text('MY ACTIVITY'), findsOneWidget);
      expect(find.text('MY BUSINESS'), findsOneWidget);
      expect(find.text('SETTINGS'), findsOneWidget);

      // Menu rows.
      expect(find.text('Activity'), findsOneWidget);
      expect(find.text('Payment History'), findsOneWidget);
      expect(find.text('Saved Vendors'), findsOneWidget);
      expect(find.text('Saved Addresses'), findsOneWidget);
      expect(find.text('Strikes & Appeals'), findsOneWidget);
      expect(find.text('List My Business'), findsOneWidget);
      expect(find.text('Post a Job'), findsOneWidget);
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Language'), findsOneWidget);
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('Help & Support'), findsOneWidget);
      expect(find.text('About Gixbee'), findsOneWidget);
      expect(find.text('Sign Out'), findsOneWidget);

      // Identity + stats.
      expect(find.text('Ada Lovelace'), findsOneWidget);
      expect(find.text('+919999999999'), findsOneWidget);
      expect(find.text('Services'), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('Reviews'), findsOneWidget);
      expect(find.text('3'), findsNWidgets(2)); // stats + Activity trailing
      expect(find.text('2'), findsNWidgets(2)); // stats + Saved Vendors trailing
      expect(find.text('5'), findsOneWidget); // reviews
    });

    testWidgets('zero reviews → renders em-dash placeholder', (tester) async {
      _phoneView(tester);
      await tester.pumpWidget(_host(
        user: (ref) async => _user(),
        stats: (ref) async => {'bookings': 1, 'saved': 0, 'reviews': 0},
      ));
      await settle(tester);

      expect(find.text('Reviews'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      expect(find.text('List My Business'), findsOneWidget);
      expect(find.text('Post a Job'), findsOneWidget);
    });

    testWidgets('empty user name → falls back to "Gixbee User"',
        (tester) async {
      _phoneView(tester);
      await tester.pumpWidget(_host(
        user: (ref) async => _user(name: ''),
      ));
      await settle(tester);

      expect(find.text('Gixbee User'), findsOneWidget);
      expect(find.text('Ada Lovelace'), findsNothing);
    });

    testWidgets('profile loading → spinner, no identity or menus yet',
        (tester) async {
      _phoneView(tester);
      final never = Completer<User?>();
      addTearDown(() => never.complete(null));
      await tester.pumpWidget(_host(user: (ref) => never.future));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Ada Lovelace'), findsNothing);
      expect(find.text('Activity'), findsNothing);
    });

    testWidgets('profile error → GxNetworkError, no identity or menus',
        (tester) async {
      _phoneView(tester);
      await tester
          .pumpWidget(_host(user: (ref) async => throw Exception('nope')));
      await settle(tester);

      expect(find.byType(GxNetworkError), findsOneWidget);
      expect(find.text('Ada Lovelace'), findsNothing);
      expect(find.text('Activity'), findsNothing);
    });

    testWidgets('stats error → identity and menus render, stats row hidden',
        (tester) async {
      _phoneView(tester);
      await tester.pumpWidget(_host(
        user: (ref) async => _user(),
        stats: (ref) async => throw Exception('stats boom'),
      ));
      await settle(tester);

      expect(find.text('Ada Lovelace'), findsOneWidget);
      expect(find.text('Activity'), findsOneWidget);
      expect(find.text('Services'), findsNothing);
      expect(find.text('Reviews'), findsNothing);
    });

    testWidgets('null user → spinner, no menus', (tester) async {
      _phoneView(tester);
      await tester.pumpWidget(_host(user: (ref) async => null));
      await settle(tester);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Activity'), findsNothing);
      expect(find.text('Sign Out'), findsNothing);
    });

    testWidgets('Appearance row → opens theme picker sheet', (tester) async {
      _phoneView(tester);
      await tester.pumpWidget(_host(user: (ref) async => _user()));
      await settle(tester);

      final appearance = find.text('Appearance');
      expect(appearance, findsOneWidget);
      await tester.ensureVisible(appearance);
      await tester.pump();
      await tester.tap(appearance);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Grab Green'), findsWidgets);
      expect(find.text('Gixbee Dark'), findsWidgets);
    });

    testWidgets('back button at tab root → switches mainTabIndexProvider to 0',
        (tester) async {
      _phoneView(tester);
      final container = ProviderContainer(
        overrides: [
          currentUserProvider.overrideWith((ref) async => _user()),
          userStatsProvider.overrideWith(
              (ref) async => {'bookings': 0, 'saved': 0, 'reviews': 0}),
          authTokenServiceProvider.overrideWithValue(_FakeAuthTokenService()),
        ],
      );
      addTearDown(container.dispose);
      container.read(mainTabIndexProvider.notifier).state = 3;

      await tester.pumpWidget(_host(
        user: (ref) async => _user(),
        container: container,
      ));
      await settle(tester);

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pump();

      expect(container.read(mainTabIndexProvider), 0);
    });

    testWidgets('sign out clears the token and resets the tab for the next login',
        (tester) async {
      _phoneView(tester);
      final tokenService = _FakeAuthTokenService(hasToken: true);
      await tester.pumpWidget(_host(
        user: (ref) async => _user(),
        tokenService: tokenService,
        useRootNavigatorKey: true,
      ));
      await settle(tester);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(ProfileScreen)),
        listen: false,
      );
      container.read(mainTabIndexProvider.notifier).state = 3;

      final signOut = find.text('Sign Out');
      expect(signOut, findsOneWidget);
      await tester.ensureVisible(signOut);
      await tester.pump();
      await tester.tap(signOut);
      await tester.pump();
      // Allow bounded device deregistration before navigating to Welcome.
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();

      expect(tokenService.deleted, isTrue);
      expect(find.byType(WelcomeScreen), findsOneWidget);
      expect(container.read(mainTabIndexProvider), 0);
    });
  });
}
