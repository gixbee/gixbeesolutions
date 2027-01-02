import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../repositories/events_repository.dart';
import '../../shared/media/profile_photo.dart';
import '../../shared/widgets/gx_calendar.dart';
import '../../shared/widgets/gx_network_error.dart';
import 'event_plan_create_screen.dart';
import 'hall_booking_review_screen.dart';
import 'hall_bookmark.dart';
import 'hall_customer_model.dart';
import 'hall_customer_ui.dart';

part 'hall_customer_slots.dart';

String hallMoney(num value) =>
    '₹${NumberFormat.decimalPattern('en_IN').format(value)}';

Widget hallPhoto(String? path, {double? height = 195}) {
  final url = resolveProfileImageUrl(path);
  final fallback = Container(
    height: height ?? 195,
    color: hallTint,
    alignment: Alignment.center,
    child:
        const Icon(Icons.account_balance_outlined, size: 38, color: hallGreen),
  );
  return ClipRRect(
    borderRadius: BorderRadius.circular(15),
    child: url == null
        ? fallback
        : Image.network(url,
            height: height,
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => fallback),
  );
}

typedef _Hall = Map<String, dynamic>;

/// A hall and date identify both its availability and the owner's prices.
/// Changing the date cannot reuse slots from a previous response.
final _details = FutureProvider.autoDispose.family<_Hall, (String, DateTime)>(
  (ref, key) => ref
      .watch(eventsRepositoryProvider)
      .hallDetails(key.$1, DateFormat('yyyy-MM-dd', 'en_US').format(key.$2)),
);

const _hint = TextStyle(color: hallMuted, fontSize: 12, height: 1.4);
const _heading =
    TextStyle(fontWeight: FontWeight.w700, color: hallInk, fontSize: 16);
String _date(DateTime day) =>
    DateFormat('EEE, d MMM yyyy', 'en_US').format(day);

Widget _body(List<Widget> children) => ListView.separated(
      padding: const EdgeInsets.fromLTRB(15, 16, 15, 22),
      itemCount: children.length,
      itemBuilder: (_, index) => children[index],
      separatorBuilder: (_, __) => const SizedBox(height: 14),
    );

Widget _summary(String label, [int? price]) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: _hint),
        if (price != null)
          Text(hallMoney(price),
              style: const TextStyle(
                  fontWeight: FontWeight.w800, color: hallGreen, fontSize: 18)),
      ],
    );

Widget _section(String title, List<Widget> children) => HallPanel(
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Text(title, style: _heading),
            ...children,
          ]),
    );

Widget _columns(List<Widget> children) => LayoutBuilder(
      builder: (context, constraints) {
        final two = constraints.maxWidth >=
            MediaQuery.textScalerOf(context).scale(13) * 19;
        final width =
            two ? (constraints.maxWidth - 8) / 2 : constraints.maxWidth;
        return Wrap(spacing: 8, runSpacing: 8, children: [
          for (final child in children) SizedBox(width: width, child: child),
        ]);
      },
    );

class HallCustomerProfileScreen extends ConsumerStatefulWidget {
  const HallCustomerProfileScreen({
    super.key,
    required this.hall,
    required this.cityId,
    required this.eventType,
    required this.date,
    required this.guests,
    required this.acPreference,
    this.venue = 'any',
    this.maxPrice,
    this.onEditSearch,
    this.onDateChanged,
    this.onClearFilters,
    this.fromResults = false,
  });

  final Map<String, dynamic> hall;
  final String cityId, eventType, acPreference, venue;
  final DateTime date;
  final int guests;
  final int? maxPrice;
  final VoidCallback? onEditSearch;
  final ValueChanged<DateTime>? onDateChanged;
  final VoidCallback? onClearFilters;
  final bool fromResults;

  @override
  ConsumerState<HallCustomerProfileScreen> createState() =>
      _HallCustomerProfileScreenState();
}

class _HallCustomerProfileScreenState
    extends ConsumerState<HallCustomerProfileScreen> {
  late DateTime _day = DateUtils.dateOnly(widget.date);
  bool _cleared = false;

  void _choose(_Hall detail) {
    Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => HallCustomerSlotsScreen(
            hall: detail,
            cityId: widget.cityId,
            eventType: widget.eventType,
            date: _day,
            guests: widget.guests,
            acPreference: _cleared ? 'any' : widget.acPreference,
            venue: _cleared ? 'any' : widget.venue,
            maxPrice: _cleared ? null : widget.maxPrice,
            onEditSearch: widget.onEditSearch,
            fromResults: widget.fromResults,
            onDateChanged: (date) {
              setState(() => _day = date);
              widget.onDateChanged?.call(date);
            },
            onClearFilters: () {
              setState(() => _cleared = true);
              widget.onClearFilters?.call();
            },
          ),
        ));
  }

  @override
  Widget build(BuildContext context) {
    final hallId = widget.hall['hallId'] as String;
    final provider = _details((hallId, _day));
    final result = ref.watch(provider);
    final hall = result.asData?.value;
    final issue = hall == null
        ? null
        : HallCustomerModel.eligibilityIssue(hall,
            date: _day, guests: widget.guests, event: widget.eventType);
    final prices = hall == null || issue != null
        ? <_Hall>[]
        : HallCustomerModel.availableSlots(hall,
            ac: _cleared ? 'any' : widget.acPreference,
            maxPrice: _cleared ? null : widget.maxPrice);
    final minPrice = prices.map((row) => row['price'] as int).fold<int?>(
        null, (min, price) => min == null || price < min ? price : min);
    return HallPage(
      title: 'Hall details',
      actions: const [HallBookingsButton()],
      body: result.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => GxNetworkError(
            error: error,
            title: 'Hall details unavailable',
            onRetry: () => ref.invalidate(provider)),
        data: (data) => _profile(data, minPrice != null),
      ),
      footer: hall == null
          ? null
          : HallFooter(
              label: 'Choose time & price',
              onPressed: () => _choose(hall),
              summary: minPrice == null
                  ? _summary('Check another date')
                  : _summary('From · GST incl.', minPrice),
            ),
    );
  }

  Widget _profile(_Hall hall, bool available) => HallListingOverview(
        hall: hall,
        dateSummary: HallPanel(
            padding: const EdgeInsets.all(12),
            child: Row(spacing: 9, children: [
              const Icon(Icons.calendar_month_outlined, color: hallGreen),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(_date(_day),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('${widget.eventType} · ${widget.guests} guests',
                        style: _hint),
                  ])),
              Flexible(
                  fit: FlexFit.loose,
                  child: HallBadge(available ? 'Available' : 'Check date',
                      muted: !available)),
            ])),
      );
}

/// Customer-facing listing content. Owners see a read-only preview of saved
/// details without contacting the date-specific public availability endpoint.
class HallListingOverview extends StatelessWidget {
  const HallListingOverview({
    super.key,
    required this.hall,
    required Widget this.dateSummary,
  })  : previewBanner = null,
        additionalSections = const [];

  const HallListingOverview.preview({
    super.key,
    required this.hall,
    required Widget this.previewBanner,
    this.additionalSections = const [],
  }) : dateSummary = null;

  final Map<String, dynamic> hall;
  final Widget? dateSummary, previewBanner;
  final List<Widget> additionalSections;

  @override
  Widget build(BuildContext context) {
    final package = hall['package'] as Map? ?? const {};
    final capacity = package['capacity'] as Map? ?? const {};
    final parking = hall['parking'] as Map? ?? const {};
    final catering = package['catering'] as Map? ?? const {};
    final facilities =
        (package['facilities'] as List? ?? const []).whereType<String>();
    final photos = (hall['photos'] as List? ?? const [])
        .whereType<String>()
        .where((url) => url.trim().isNotEmpty)
        .toList();
    final name = hall['hallName']?.toString() ?? 'Hall';
    final outdoor = hall['spaceType'] == 'outdoor';

    void gallery() => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => HallPage(
            title: 'Hall photos',
            body: _body([
              Text(name, style: _heading),
              for (final photo in photos) hallPhoto(photo, height: null),
            ]),
          ),
        ));

    return _body([
      previewBanner ?? const HallSteps(1),
      Stack(children: [
        hallPhoto(hall['coverImageUrl']?.toString() ?? photos.firstOrNull,
            height: 215),
        if (previewBanner == null)
          Positioned(
              top: 10,
              right: 10,
              child: Material(
                color: Colors.white,
                shape: const CircleBorder(),
                child: HallBookmarkButton(hallId: hall['hallId'] as String),
              )),
      ]),
      Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 5,
          children: [
            _iconText(Icons.verified_outlined, 'Verified business',
                verified: true),
            Text(name,
                style: const TextStyle(
                    fontSize: 25,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                    color: hallInk)),
            Text('${hall['businessName'] ?? ''}',
                style: const TextStyle(color: hallMuted, fontSize: 15)),
            _iconText(Icons.location_on_outlined, '${hall['location'] ?? ''}'),
            _iconText(Icons.account_balance_outlined,
                outdoor ? 'Outdoor venue' : 'Indoor hall'),
          ]),
      if (photos.isNotEmpty)
        HallPanel(
            child: Column(children: [
          Row(children: [
            Expanded(child: Text('Photos (${photos.length})', style: _heading)),
            TextButton(onPressed: gallery, child: const Text('View all')),
          ]),
          Semantics(
              button: true,
              label: 'View hall photos',
              child: InkWell(
                  onTap: gallery,
                  child: Row(spacing: 7, children: [
                    for (final photo in photos.take(3))
                      Expanded(child: hallPhoto(photo, height: 83)),
                  ]))),
        ])),
      if (dateSummary != null) dateSummary!,
      _section('Capacity & parking', [
        _columns([
          for (final (label, count) in [
            ('Seating', capacity['seat']),
            ('Dining', capacity['dine']),
            ('Car parking', parking['car']),
            ('Bike parking', parking['bike']),
            ('Changing rooms', capacity['rooms']),
          ])
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: hallTint, borderRadius: BorderRadius.circular(10)),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${count ?? '—'}',
                        style: const TextStyle(
                            color: hallGreen,
                            fontSize: 18,
                            fontWeight: FontWeight.w800)),
                    Text(label, style: _hint),
                  ]),
            ),
        ]),
        if ((hall['plannedHallCount'] as num? ?? 0) > 1)
          const Text('Parking is shared by the halls at this venue.',
              style: _hint),
      ]),
      _section('Amenities & facilities', [
        if (facilities.isEmpty)
          const Text('Facilities not specified.', style: _hint)
        else
          _columns([
            for (final item in facilities) _iconText(Icons.check_rounded, item)
          ]),
      ]),
      _section('Catering & decoration', [
        for (final (key, label) in const [
          ('inHouse', 'In-house catering'),
          ('outside', 'Outside catering allowed'),
          ('decorHall', 'Hall decoration service'),
          ('decorOutside', 'Outside decorators allowed'),
        ])
          HallFact(
              label,
              switch (catering[key]) {
                'yes' => 'Yes',
                'no' => 'No',
                _ => 'Not specified',
              }),
        const Text(
            'These services are not included in the hall rent unless arranged separately.',
            style: _hint),
      ]),
      ...additionalSections,
    ]);
  }

  Widget _iconText(IconData icon, String text, {bool verified = false}) =>
      Row(spacing: 5, children: [
        Icon(icon, color: hallGreen, size: 16),
        Expanded(
            child: Text(text,
                style: verified
                    ? _hint.copyWith(
                        color: hallGreen, fontWeight: FontWeight.w700)
                    : _hint)),
      ]);
}
