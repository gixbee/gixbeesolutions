/// Hall search/slot price calculations mirror Rust halls/customer.rs.
/// Values are derived only from active verified hall package snapshots.
class HallCustomerModel {
  const HallCustomerModel._();

  static int? offer(Map raw, bool ac) {
    if (raw['enabled'] == false) return null;
    if (ac ? raw['offerAc'] != true : raw['offerNoAc'] == false) return null;
    final base = raw[ac ? 'priceAc' : 'priceNoAc'];
    final pct = raw[ac ? 'discountAcEnabled' : 'discountNoAcEnabled'] == false
        ? 0
        : raw[ac ? 'discountAcPct' : 'discountNoAcPct'] ?? 0;
    if (base is! int ||
        base < 0 ||
        base > 100000000 ||
        pct is! int ||
        pct < 0 ||
        pct > 99) {
      return null;
    }
    return (base * (100 - pct) + 50) ~/ 100;
  }

  // Dates in this flow are civil dates at the venue, including on devices
  // outside India. The API does the final instant-level checks for each slot.
  static DateTime today() {
    final now =
        DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    return DateTime(now.year, now.month, now.day);
  }

  static ({DateTime first, DateTime last}) bookingWindow(Map detail) {
    final pkg = detail['package'] as Map? ?? const {};
    final now = today();
    final days = (pkg['minNoticeDays'] as int? ?? 0).clamp(0, 365);
    final months = (pkg['bookWindowMonths'] as int? ?? 36).clamp(1, 36);
    final lastDay = DateTime(now.year, now.month + months + 1, 0).day;
    return (
      first: DateTime(now.year, now.month, now.day + days),
      last: DateTime(now.year, now.month + months, now.day.clamp(1, lastDay)),
    );
  }

  static String _eventId(String name) => switch (name.trim().toLowerCase()) {
        'religious function' => 'religious',
        'corporate event' => 'corporate',
        final id => id,
      };

  static String? _requirements(Map pkg, int guests, String event) {
    final seat = (pkg['capacity'] as Map?)?['seat'];
    if (seat is num && seat > 0 && guests > seat) {
      return 'Guest count exceeds this hall’s seating capacity.';
    }
    final events = pkg['events'] as List? ?? const [];
    if (event.trim().isNotEmpty &&
        events.isNotEmpty &&
        !events
            .whereType<String>()
            .any((v) => _eventId(v) == _eventId(event))) {
      return 'This hall does not offer the selected event type.';
    }
    return null;
  }

  static String? eligibilityIssue(
    Map detail, {
    required DateTime date,
    required int guests,
    required String event,
  }) {
    final window = bookingWindow(detail);
    final day = DateTime(date.year, date.month, date.day);
    if (day.isBefore(window.first) || day.isAfter(window.last)) {
      return 'Date is outside this hall’s booking window.';
    }
    return _requirements(detail['package'] as Map? ?? const {}, guests, event);
  }

  // Discovery contains raw slot offers. Count a slot only once even when
  // both its AC and non-AC options satisfy the search.
  static ({int? price, int slots, bool hasAc}) summary(
    Map hall, {
    String ac = 'any',
    int? maxPrice,
  }) {
    int? minimum;
    var count = 0, hasAc = false;
    for (final slot
        in (hall['slotOffers'] as List? ?? const []).whereType<Map>()) {
      var match = false;
      for (final withAc in const [false, true]) {
        if ((withAc && (ac == 'noac' || hall['spaceType'] == 'outdoor')) ||
            (!withAc && ac == 'ac')) {
          continue;
        }
        final price = offer(slot, withAc);
        if (price == null || (maxPrice != null && price > maxPrice)) continue;
        if (minimum == null || price < minimum) minimum = price;
        if (withAc) hasAc = true;
        match = true;
      }
      if (match) count++;
    }
    return (price: minimum, slots: count, hasAc: hasAc);
  }

  static int? minimumPrice(Map<String, dynamic> hall, {String ac = 'any'}) =>
      summary(hall, ac: ac).price;

  static List<Map<String, dynamic>> matches(
    List<Map<String, dynamic>> halls, {
    required int guests,
    required String event,
    String ac = 'any',
    String venue = 'any',
    int? maxPrice,
    String query = '',
    String sort = 'recommended',
  }) {
    if (guests < 1 || guests > 100000 || (maxPrice != null && maxPrice < 0)) {
      return [];
    }
    final needle = query.toLowerCase().trim();
    final rows = <({Map<String, dynamic> hall, int price, int seats})>[];
    for (final hall in halls) {
      if (venue != 'any' && hall['spaceType'] != venue) continue;
      if (_requirements(hall, guests, event) != null) continue;
      if (needle.isNotEmpty &&
          ![hall['hallName'], hall['businessName'], hall['location']]
              .join(' ')
              .toLowerCase()
              .contains(needle)) {
        continue;
      }
      final price = summary(hall, ac: ac, maxPrice: maxPrice).price;
      if (price != null) {
        rows.add((
          hall: hall,
          price: price,
          seats: ((hall['capacity'] as Map?)?['seat'] as num?)?.toInt() ?? 0
        ));
      }
    }
    // The server already supplies its recommended ordering.
    if (sort == 'price') rows.sort((a, b) => a.price.compareTo(b.price));
    if (sort == 'capacity') rows.sort((a, b) => b.seats.compareTo(a.seats));
    return rows.map((row) => row.hall).toList();
  }

  static bool _validSlot(Object? id, Map slot) {
    if (id is! String || id.isEmpty) return false;
    final start = DateTime.tryParse('${slot['start']}');
    final end = DateTime.tryParse('${slot['end']}');
    return start != null && end != null && end.isAfter(start);
  }

  static List<Map<String, dynamic>> availableSlots(Map<String, dynamic> detail,
      {String ac = 'any', int? maxPrice}) {
    final slots = <Map<String, dynamic>>[];
    for (final raw in (detail['slots'] as List? ?? const [])) {
      if (raw is! Map || raw['available'] != true) continue;
      final offer = raw['offer'];
      if (offer is! Map ||
          offer['enabled'] == false ||
          !_validSlot(offer['id'], raw)) {
        continue;
      }
      for (final withAc in [false, true]) {
        if ((ac == 'ac' && !withAc) ||
            (withAc && (ac == 'noac' || detail['spaceType'] == 'outdoor'))) {
          continue;
        }
        final enabled = offer[withAc ? 'offerAc' : 'offerNoAc'] == true;
        final price = offer[withAc ? 'priceAc' : 'priceNoAc'];
        if (!enabled ||
            price is! int ||
            price < 0 ||
            (maxPrice != null && price > maxPrice)) {
          continue;
        }
        slots.add({
          'slotId': offer['id'],
          'label': offer['label'],
          'start': raw['start'],
          'end': raw['end'],
          'withAc': withAc,
          'price': price,
          if (withAc) ...{
            'acHours': offer['acHours'],
            'acUsage': offer['acUsage'] ?? 'full',
            'acTiming': offer['acTiming'] ?? 'flexible',
            'acFrom': offer['acFrom'],
            'acTo': offer['acTo'],
          },
          'basePrice': offer[withAc ? 'listPriceAc' : 'listPriceNoAc'] ?? price,
          'discountPercent':
              offer[withAc ? 'discountAcPct' : 'discountNoAcPct'] ?? 0,
        });
      }
    }
    return slots;
  }

  static Map<String, dynamic> request({
    required Map<String, dynamic> detail,
    required Map<String, dynamic> slot,
  }) {
    final hall = detail['hallId'], id = slot['slotId'];
    final price = slot['price'];
    if (hall is! String ||
        hall.isEmpty ||
        price is! int ||
        price < 0 ||
        slot['withAc'] is! bool ||
        !_validSlot(id, slot)) {
      throw const FormatException('Choose an available hall price and slot.');
    }
    return {
      'hallId': hall,
      'slotId': id,
      'withAc': slot['withAc'],
      'expectedEstimate': price,
    };
  }
}
