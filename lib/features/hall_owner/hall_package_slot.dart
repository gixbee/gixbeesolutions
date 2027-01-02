part of 'hall_package_wizard_screen.dart';

/// One draft per time slot. The editor, review and saved revision use the same
/// controls, and customer prices follow the server's whole-rupee rounding.
class _Slot extends HallSlotOptions {
  _Slot(this.id, this.label, String start, String finish, int rent, int rentAc)
      : opens = TextEditingController(text: start),
        closes = TextEditingController(text: finish),
        price = TextEditingController(text: '$rent'),
        priceAc = TextEditingController(text: '$rentAc');

  final String id, label;
  bool enabled = true;
  final TextEditingController opens, closes, price, priceAc;
  final pct = TextEditingController(text: '0');
  final pctAc = TextEditingController(text: '0');
  Map<String, dynamic> _original = {};

  @override
  void load(Map<String, dynamic> slot) {
    super.load(slot);
    _original = slot;
    opens.text = slot['hallFrom']?.toString() ?? opens.text;
    closes.text = slot['hallTo']?.toString() ?? closes.text;
    price.text = slot['priceNoAc']?.toString() ?? price.text;
    priceAc.text = slot['priceAc']?.toString() ?? priceAc.text;
    pct.text = '${slot['discountNoAcPct'] ?? 0}';
    pctAc.text = '${slot['discountAcPct'] ?? 0}';
  }

  @override
  void dispose() {
    for (final ctrl in [opens, closes, price, priceAc, pct, pctAc]) {
      ctrl.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> data(bool hasAc) => {
        ..._original,
        'id': id,
        'label': id == 'fullday' ? 'Full Day' : label,
        'enabled': enabled,
        'hallFrom': opens.text.trim(),
        'hallTo': closes.text.trim(),
        'offerNoAc': offerNoAc,
        'offerAc': hasAc && offerAc,
        'priceNoAc': int.tryParse(price.text.trim()) ?? 0,
        'priceAc': int.tryParse(priceAc.text.trim()) ?? 0,
        'discountNoAcEnabled': discountNoAc,
        'discountAcEnabled': discountAc,
        'discountNoAcPct':
            discountNoAc ? int.tryParse(pct.text.trim()) ?? 0 : 0,
        'discountAcPct': discountAc ? int.tryParse(pctAc.text.trim()) ?? 0 : 0,
        'acUsage': usage,
        'acHours': double.tryParse(hours.text) ?? 1,
        'acTiming': timing,
        'acFrom': from.text.trim(),
        'acTo': to.text.trim(),
        if (enabled && hasAc && offerAc) ...json(opens.text, closes.text),
      };

  String? error(bool hasAc) {
    if (!enabled) return null;
    final time =
        _clock(opens.text, '$label start') ?? _clock(closes.text, '$label end');
    if (time != null) return time;
    if (_minutes(opens.text) >= _minutes(closes.text)) {
      return '$label end time must be after its start time';
    }
    final option = validate(opens.text, closes.text, hasAc);
    if (option != null) return '$label: $option';
    for (final ac in [if (offerNoAc) false, if (hasAc && offerAc) true]) {
      final name = ac ? '$label AC' : label;
      final rent = _whole((ac ? priceAc : price).text, '$name price',
          min: 0, max: 100000000);
      if (rent != null) return rent;
      if (ac ? discountAc : discountNoAc) {
        final d =
            _whole((ac ? pctAc : pct).text, '$name discount', min: 0, max: 99);
        if (d != null) return d;
      }
    }
    return null;
  }

  int? customerPrice(bool ac) {
    final amount = int.tryParse((ac ? priceAc : price).text.trim());
    final discount = (ac ? discountAc : discountNoAc)
        ? int.tryParse((ac ? pctAc : pct).text.trim())
        : 0;
    if (amount == null ||
        amount < 0 ||
        amount > 100000000 ||
        discount == null ||
        discount < 0 ||
        discount > 99) {
      return null;
    }
    return (amount * (100 - discount) + 50) ~/ 100;
  }

  int get duration => _minutes(closes.text) - _minutes(opens.text);
  String get mode => usage == 'full' ? 'full' : timing;

  void chooseMode(String value) {
    usage = value == 'full' ? 'full' : 'partial';
    timing = value == 'fixed' ? 'fixed' : 'flexible';
    if (value != 'fixed') return;
    final start = HallSlotOptions.minutes(from.text);
    final end = HallSlotOptions.minutes(to.text);
    if (start == null ||
        end == null ||
        end <= start ||
        start < _minutes(opens.text) ||
        end > _minutes(closes.text)) {
      from.text = opens.text;
      to.text = closes.text;
    }
    calculateHours();
  }

  void calculateHours() {
    hours.text = ((_minutes(to.text) - _minutes(from.text)) / 60).toString();
  }

  String get acSummary {
    final minutes =
        usage == 'full' ? duration : ((double.tryParse(hours.text) ?? 0) * 60);
    if (!minutes.isFinite || minutes <= 0 || minutes > duration) {
      return 'Check included AC hours';
    }
    final schedule = switch (mode) {
      'full' => 'Full booking window',
      'fixed' => '${from.text}–${to.text} IST · Fixed',
      _ => 'Flexible timing',
    };
    return '${_timeSpan(minutes.round())} AC · $schedule';
  }
}

String _timeSpan(int minutes) => [
      if (minutes >= 60) '${minutes ~/ 60} h',
      if (minutes % 60 != 0) '${minutes % 60} min',
    ].join(' ');
