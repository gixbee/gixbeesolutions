// Gixbee 2026 — composed-screen widget test (Pass 131): PostJobScreen.
//
// PostJobScreen (lib/features/jobs/post_job_screen.dart — the business-quad
// "Post a Job" form reached from the hiring flow, accentBlue) has THREE data
// seams, all plain Riverpod `Provider`s over Dio-backed repositories:
//   • matchingRepositoryProvider.searchHiringPositions / hiringPosition → position & skill chips
//   • businessRepositoryProvider.getHiringBusinesses()    → employer lookup (submit)
//   • hiringRepositoryProvider.postJob(JobPost)           → the POST (submit)
// Each is overridden with a hand-rolled fake that `extends` the real repository
// and calls `super(Dio())` (the proven Provider-override seam, Passes 119/121–128
// — no mock package, no real Dio call, no network). The unused Dio is never
// touched because every method the screen calls is overridden.
//
// A plain dark ThemeData is used (not GixbeeTheme) so no google_fonts runtime
// fetch happens; the gx_* widgets read only GixbeeTheme's const colours, which
// resolve offline. The screen has no animation loop, so bounded pumps suffice
// (never pumpAndSettle). Snack tests drain the ScaffoldMessenger auto-dismiss
// Timer (3s info/success, 4s error) before teardown.
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gixbee/features/jobs/post_job_screen.dart';
import 'package:gixbee/repositories/business_repository.dart';
import 'package:gixbee/repositories/hiring_repository.dart';
import 'package:gixbee/repositories/matching_repository.dart';
import 'package:gixbee/shared/models/business.dart';
import 'package:gixbee/shared/models/job_post.dart';
import 'package:gixbee/shared/widgets/gx_button.dart';
import 'package:gixbee/shared/widgets/gx_text_field.dart';

// ── Fakes ────────────────────────────────────────────────────────────────────

/// Returns a fixed position search result and skill list, or throws on
/// `hiringPosition` to exercise the skill-fetch failure fallback.
class _FakeMatchingRepo extends MatchingRepository {
  _FakeMatchingRepo({this.failSkills = false}) : super(Dio());
  bool failSkills;
  bool active = true;
  bool drivingEnabled = false;

  @override
  Future<Map<String, dynamic>> hiringCatalogue() async => {
        'qualifications': [
          {'id': 'iti', 'label': 'ITI'},
          {'id': 'old', 'label': 'Retired course', 'isActive': false},
        ],
      };

  @override
  Future<List<Map<String, dynamic>>> searchHiringPositions({
    String query = '',
    String? sectorId,
    int limit = 30,
    int offset = 0,
  }) async {
    if (query == 'Dispatch' && sectorId == null) {
      return [
        {'id': 'pos-new', 'label': 'Dispatcher'},
      ];
    }
    return [
      {'id': 'pos-1', 'label': 'Welder', 'subtitle': 'Fabrication & welding'},
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> searchHiringLocations(String query,
          {int offset = 0, CancelToken? cancelToken}) async =>
      [
        {
          'id': 'place-1',
          'name': 'Kochi',
          'stateName': 'Kerala',
          'kind': 'PLACE',
          'lat': 9.93,
          'lng': 76.26
        }
      ];

  @override
  Future<Map<String, dynamic>> hiringPosition(String id) async {
    if (failSkills) throw 'boom';
    if (id == 'pos-new') {
      return {
        'id': id,
        'isWorkModeApplicable': false,
        'isActive': active,
        'sectors': [
          {'id': 'sec-old', 'label': 'Retired sector', 'isActive': false},
          {'id': 'sec-2', 'label': 'Logistics'},
          {'id': 'sec-new', 'label': 'Emergency response'},
        ],
        'skills': [
          {'id': 'sk-new', 'label': 'Fleet tracking'},
          {'id': 'sk-old', 'label': 'Retired skill', 'isActive': false},
        ],
      };
    }
    return {
      'id': id,
      'drivingPreferencesEnabled': drivingEnabled,
      'sectors': [
        {'id': 'sec-1', 'label': 'Manufacturing'},
      ],
      'skills': [
        {'id': 'sk-1', 'label': 'Plumbing', 'isActive': true},
        {'id': 'sk-2', 'label': 'Welding', 'isActive': true},
      ],
    };
  }
}

/// Returns a configurable list of businesses (empty → the "verified hiring
/// business is required" error branch).
class _FakeBusinessRepo extends BusinessRepository {
  _FakeBusinessRepo({required this.businesses}) : super(Dio());
  final List<Business> businesses;

  @override
  Future<List<Business>> getHiringBusinesses() async => businesses;
}

/// Captures the posted JobPost and businessId (or throws if [fail]).
class _FakeHiringRepo extends HiringRepository {
  _FakeHiringRepo() : super(Dio());
  final bool fail = false;
  JobPost? posted;
  String? postedBusinessId;

  @override
  Future<void> postJob(JobPost jobData, {String? businessId}) async {
    if (fail) throw 'server down';
    posted = jobData;
    postedBusinessId = businessId;
  }
}

Business _biz(String id, {String kind = 'DIRECT'}) => Business(
      id: id,
      name: 'Acme Corp',
      type: 'HIRING',
      hiringProfile: {'employerKind': kind},
      ownerId: 'owner-1',
      status: 'VERIFIED',
    );

// ── Harnesses ────────────────────────────────────────────────────────────────

/// Hosts PostJobScreen directly as `home` (fine for every flow that does NOT
/// call Navigator.pop — i.e. all but the happy path).
Widget _host(List<dynamic> overrides, {String? businessId}) => ProviderScope(
      overrides: overrides.cast(),
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: PostJobScreen(businessId: businessId),
      ),
    );

/// Hosts PostJobScreen behind a pushed route so its success-path
/// `Navigator.pop` returns to a launcher rather than popping the last route.
Widget _pushHost(List<dynamic> overrides) => ProviderScope(
      overrides: overrides.cast(),
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(ctx).push(
                  MaterialPageRoute(builder: (_) => const PostJobScreen()),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

/// Scrolls the long post form so off-screen controls are visible and tappable.
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

/// Fills the three required GxTextField inputs (title, salary, description)
/// so `_formKey.validate()` passes.
Future<void> _fillForm(WidgetTester tester) async {
  final titleField = find.descendant(
    of: find.widgetWithText(GxTextField, 'Job Title'),
    matching: find.byType(EditableText),
  );
  final salaryField = find.descendant(
    of: find.widgetWithText(GxTextField, 'Salary (₹/month)'),
    matching: find.byType(EditableText),
  );
  final descField = find.descendant(
    of: find.widgetWithText(GxTextField, 'Job Description'),
    matching: find.byType(EditableText),
  );

  await tester.ensureVisible(titleField);
  await tester.pumpAndSettle();
  await tester.enterText(titleField, 'Senior Welder');
  await tester.ensureVisible(salaryField);
  await tester.pumpAndSettle();
  await tester.enterText(salaryField, '25000');
  await tester.ensureVisible(descField);
  await tester.pumpAndSettle();
  await tester.enterText(descField, 'Fabrication work');
  final town = find.widgetWithText(TextField, 'Search city or town');
  await tester.ensureVisible(town);
  await tester.enterText(town, 'Koch');
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
  await _tap(tester, find.text('Kochi'));
  await tester.pumpAndSettle();
}

Future<void> _pickPosition(WidgetTester tester,
    {String query = 'Weld', String label = 'Welder'}) async {
  final searchField = find.widgetWithText(TextField, 'Search position');
  await tester.ensureVisible(searchField);
  await tester.enterText(searchField, query);
  await tester.pump(const Duration(milliseconds: 350)); // debounce timer
  await tester.pump(); // resolve searchHiringPositions

  await _tap(tester, find.text(label));
  await tester.pump();
  await tester.pump(); // resolve hiringPosition
}

void main() {
  group('PostJobScreen', () {
    testWidgets('renders header, section labels, dropdowns and fetched skills',
        (tester) async {
      await tester.pumpWidget(_host([
        matchingRepositoryProvider.overrideWithValue(_FakeMatchingRepo()),
      ]));
      await tester.pump();

      expect(find.text('Post a Job'), findsOneWidget);
      expect(find.text('Job Details'), findsOneWidget);
      expect(find.text('Skills Required'), findsOneWidget);
      expect(find.text('Experience Required'), findsOneWidget);
      expect(find.text('Job Type'), findsOneWidget);
      expect(
        find.text('Pick a position above to see catalogue skills.'),
        findsOneWidget,
      );
      // Default dropdown selections.
      expect(find.text('Fresher'), findsOneWidget);
      expect(find.text('Full Time'), findsOneWidget);
      // The submit CTA.
      expect(find.widgetWithText(GxButton, 'Post Job'), findsOneWidget);

      // Pick a position and verify fetched catalogue skill chips appear.
      await _pickPosition(tester);
      expect(find.widgetWithText(FilterChip, 'Plumbing'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, 'Welding'), findsOneWidget);
    });

    testWidgets('failed lookups can be retried or cleared to use custom skills',
        (tester) async {
      final repo = _FakeMatchingRepo(failSkills: true);
      await tester.pumpWidget(_host([
        matchingRepositoryProvider.overrideWithValue(repo),
      ]));
      await tester.pump();

      await _pickPosition(tester);

      final submit = find.widgetWithText(GxButton, 'Post Job');
      expect(find.textContaining('Could not load this position'), findsOneWidget);
      expect(tester.widget<GxButton>(submit).onTap, isNull);
      expect(find.widgetWithText(FilterChip, 'Plumbing'), findsNothing);

      repo.failSkills = false;
      await _tap(tester, find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Sector: Manufacturing'), findsOneWidget);
      await _tap(tester, find.byTooltip('Clear position'));
      await tester.pumpAndSettle();
      expect(tester.widget<GxButton>(submit).onTap, isNotNull);
      expect(find.text('Sector: Manufacturing'), findsNothing);

      // Adding a custom skill still works.
      final customField = find.widgetWithText(TextField, 'Add another skill');
      await tester.ensureVisible(customField);
      await tester.enterText(customField, 'TIG Welding');
      await _tap(tester, find.byIcon(Icons.add));
      await tester.pump();
      expect(find.widgetWithText(InputChip, 'TIG Welding'), findsOneWidget);
    });

    testWidgets('a position retired after search cannot be posted',
        (tester) async {
      await tester.pumpWidget(_host([
        matchingRepositoryProvider.overrideWithValue(_FakeMatchingRepo()..active = false),
      ]));
      await _pickPosition(tester, query: 'Dispatch', label: 'Dispatcher');
      expect(find.text('Work Arrangement'), findsNothing);
      expect(find.textContaining('no longer available'), findsOneWidget);
      expect(find.text('Fleet tracking'), findsNothing);
      final submit = find.widgetWithText(GxButton, 'Post Job');
      expect(tester.widget<GxButton>(submit).onTap, isNull);
    });

    testWidgets('switching to a shared role posts only its chosen sector and skills',
        (tester) async {
      final hiring = _FakeHiringRepo();
      await tester.pumpWidget(_pushHost([
        matchingRepositoryProvider.overrideWithValue(
            _FakeMatchingRepo()..drivingEnabled = true),
        businessRepositoryProvider
            .overrideWithValue(_FakeBusinessRepo(businesses: [_biz('emp-9')])),
        hiringRepositoryProvider.overrideWithValue(hiring),
      ]));
      await _tap(tester, find.text('open'));
      await tester.pumpAndSettle();
      await _pickPosition(tester);
      await _tap(tester, find.text('Local'));
      await _tap(tester, find.widgetWithText(FilterChip, 'Plumbing'));
      await tester.pump();
      await _pickPosition(tester, query: 'Dispatch', label: 'Dispatcher');
      expect(find.text('Driving Preferences'), findsNothing);
      expect(find.text('Sector: Manufacturing'), findsNothing);
      expect(find.text('Plumbing'), findsNothing);
      expect(find.text('Retired skill'), findsNothing);
      await _fillForm(tester);
      await _tap(tester, find.widgetWithText(FilterChip, 'Fleet tracking'));
      await _tap(tester, find.widgetWithText(GxButton, 'Post Job'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a sector for this position'), findsOneWidget);
      expect(hiring.posted, isNull);
      await _tap(tester, find.widgetWithText(DropdownButtonFormField<String>, 'Sector'));
      await tester.pumpAndSettle();
      expect(find.text('Retired sector'), findsNothing);
      await _tap(tester, find.text('Emergency response').last);
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(GxButton, 'Post Job'));
      await tester.pumpAndSettle();
      expect(hiring.posted!.sectorId, 'sec-new');
      expect(hiring.posted!.positionId, 'pos-new');
      expect(hiring.posted!.isWorkModeApplicable, isFalse);
      expect(hiring.posted!.toJson(), isNot(contains('workModes')));
      expect(hiring.posted!.toJson(), isNot(contains('workMode')));
      expect(hiring.posted!.drivingPreferences, isEmpty);
      expect(hiring.posted!.skillIds, ['sk-new']);
      expect(hiring.posted!.requiredSkills, ['Fleet tracking']);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });

    testWidgets('empty submit shows validation errors and no skill snack',
        (tester) async {
      await tester.pumpWidget(_host([
        matchingRepositoryProvider.overrideWithValue(_FakeMatchingRepo()),
      ]));
      await tester.pump();

      await _tap(tester, find.widgetWithText(GxButton, 'Post Job'));
      await tester.pump();

      // Form.validate() fails first → three 'Required' errors (title, salary,
      // description), and the code returns before the skill-empty check.
      expect(find.text('Required'), findsNWidgets(3));
      expect(
        find.text('Pick a position and select at least one skill'),
        findsNothing,
      );
    });

    testWidgets('valid form but no skill selected shows the skill snack',
        (tester) async {
      await tester.pumpWidget(_host([
        matchingRepositoryProvider.overrideWithValue(_FakeMatchingRepo()),
      ]));
      await tester.pump();

      await _fillForm(tester);
      await _tap(tester, find.widgetWithText(GxButton, 'Post Job'));
      await tester.pump(); // run _submitJob to the synchronous skill check
      await tester.pump(); // enqueue the toast
      await tester.pump(const Duration(milliseconds: 400)); // animate in

      expect(
        find.text('Pick a position and select at least one skill'),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('no business → error snack, no post', (tester) async {
      final hiring = _FakeHiringRepo();
      await tester.pumpWidget(_host([
        matchingRepositoryProvider.overrideWithValue(_FakeMatchingRepo()),
        businessRepositoryProvider
            .overrideWithValue(_FakeBusinessRepo(businesses: const [])),
        hiringRepositoryProvider.overrideWithValue(hiring),
      ]));
      await tester.pump();

      await _pickPosition(tester);
      await _fillForm(tester);
      await _tap(tester, find.widgetWithText(FilterChip, 'Plumbing'));
      await tester.pump();
      await _tap(tester, find.widgetWithText(GxButton, 'Post Job'));
      await tester.pump(); // isLoading=true
      await tester.pump(); // await getMyBusinesses → throws → catch
      await tester.pump(const Duration(milliseconds: 400)); // error toast in

      expect(
        find.textContaining('A verified direct employer is required'),
        findsOneWidget,
      );
      expect(hiring.posted, isNull);

      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('a preselected agency cannot post or switch to another business',
        (tester) async {
      final hiring = _FakeHiringRepo();
      await tester.pumpWidget(_host([
        matchingRepositoryProvider.overrideWithValue(_FakeMatchingRepo()),
        businessRepositoryProvider.overrideWithValue(_FakeBusinessRepo(
          businesses: [_biz('agency', kind: 'STAFFING'), _biz('employer')],
        )),
        hiringRepositoryProvider.overrideWithValue(hiring),
      ], businessId: 'agency'));
      await tester.pump();
      await _pickPosition(tester);
      await _fillForm(tester);
      await _tap(tester, find.widgetWithText(FilterChip, 'Plumbing'));
      await _tap(tester, find.widgetWithText(GxButton, 'Post Job'));
      await tester.pumpAndSettle();
      expect(hiring.posted, isNull);
      expect(find.textContaining('A verified direct employer is required'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    });

    testWidgets('happy path posts the job and pops back to the launcher',
        (tester) async {
      final hiring = _FakeHiringRepo();
      await tester.pumpWidget(_pushHost([
        matchingRepositoryProvider.overrideWithValue(
            _FakeMatchingRepo()..drivingEnabled = true),
        businessRepositoryProvider
            .overrideWithValue(_FakeBusinessRepo(businesses: [_biz('emp-9')])),
        hiringRepositoryProvider.overrideWithValue(hiring),
      ]));
      await tester.pump();

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle(); // route transition

      await _pickPosition(tester);
      await _tap(tester, find.text('Long Distance'));
      await _fillForm(tester);
      await _tap(tester, find.widgetWithText(FilterChip, 'Plumbing'));
      await tester.pump();

      final post = find.widgetWithText(GxButton, 'Post Job');
      await _tap(tester, find.text('Onsite'));
      await tester.pumpAndSettle();
      expect(tester.widget<GxButton>(post).onTap, isNull);
      await _tap(tester, find.text('Remote'));
      await tester.pumpAndSettle();
      expect(find.text('City, town or village'), findsNothing);
      await _tap(tester, find.text('Hybrid'));
      await _tap(tester, find.text('Onsite'));
      await tester.pumpAndSettle();
      expect(find.text('City, town or village'), findsOneWidget);
      await _tap(tester, find.widgetWithText(
          DropdownButtonFormField<String>, 'Minimum qualification'));
      await tester.pumpAndSettle();
      expect(find.text('Retired course'), findsNothing);
      await _tap(tester, find.text('ITI').last);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Day Time Job'));
      await tester.pumpAndSettle();
      expect(find.text('Select at least one work schedule.'), findsOneWidget);
      expect(tester.widget<GxButton>(post).onTap, isNull);
      await _tap(tester, find.text('Day Time Job'));
      await _tap(tester, find.text('Night Time Job'));
      await tester.pumpAndSettle();
      final openings = find.descendant(
        of: find.widgetWithText(GxTextField, 'Number of openings'),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(openings).controller.text, '1');
      await tester.ensureVisible(openings);
      await tester.enterText(openings, '0');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(GxButton, 'Post Job'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter a valid number of openings'),
          findsOneWidget);
      expect(hiring.posted, isNull);
      await tester.ensureVisible(openings);
      await tester.enterText(openings, '10');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(GxButton, 'Post Job'));
      await tester.pump(); // isLoading=true
      await tester.pump(); // await getMyBusinesses
      await tester.pump(); // await postJob → success snack + pop
      await tester.pump(const Duration(seconds: 1));

      // postJob got the right payload.
      expect(hiring.posted, isNotNull);
      expect(hiring.posted!.title, 'Senior Welder');
      expect(hiring.postedBusinessId, 'emp-9');
      expect(hiring.posted!.requiredSkills, contains('Plumbing'));
      expect(hiring.posted!.jobType, 'Full Time');
      final payload = hiring.posted!.toJson();
      expect(payload['workModes'], unorderedEquals(['ONSITE', 'HYBRID', 'REMOTE']));
      expect(payload['workMode'], payload['workModes'].first);
      expect(JobPost.fromJson(payload).workModes, payload['workModes']);
      expect(payload['positionId'], 'pos-1');
      expect(payload['drivingPreferences'], ['long_distance']);
      expect(JobPost.fromJson(payload).drivingPreferences, ['long_distance']);
      expect(payload['sectorId'], 'sec-1');
      expect(payload['skillIds'], ['sk-1']);
      expect(payload['workSchedules'], ['DAY', 'NIGHT']);
      expect(payload['workSchedule'], 'DAY');
      expect(payload['qualificationId'], 'iti');
      expect(payload['qualificationRequired'], isTrue);
      expect(JobPost.fromJson(payload).qualificationId, 'iti');
      expect(JobPost.fromJson(payload).openings, 10);
      expect(JobPost.fromJson(payload).workSchedules, ['DAY', 'NIGHT']);
      expect(JobPost.fromJson(payload).workSchedule, 'DAY');
      expect(hiring.posted!.experience, 'Fresher');
      expect(hiring.posted!.locationId, 'place-1');
      expect(hiring.posted!.location, 'Kochi, Kerala');
      expect(hiring.posted!.lat, isNull);
      // Popped back: the launcher button is visible again.
      expect(find.text('open'), findsOneWidget);
      expect(find.text('Post a Job'), findsNothing);

      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 500));
    });
  });
}
