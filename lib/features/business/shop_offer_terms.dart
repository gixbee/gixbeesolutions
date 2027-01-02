part of 'shop_offers_screen.dart';

enum _Reward {
  percent('flat_percent', 'Percentage discount (%)', '% Off'),
  amount('flat_amount', 'Fixed discount (₹)', 'Flat Off'),
  voucher('spend_gift_voucher', 'Gift voucher', 'Gift Voucher'),
  cashback('cashback', 'Cashback', 'Cashback'),
  custom('custom', 'Custom offer', 'Custom');

  const _Reward(this.id, this.label, this.short);
  final String id;
  final String label;
  final String short;

  static _Reward? parse(Object? value) =>
      values.where((reward) => reward.id == value).firstOrNull;
}

typedef _Record = Map<String, dynamic>;

const _ist = Duration(hours: 5, minutes: 30);
DateTime get _nowIst => DateTime.now().toUtc().add(_ist);
String _day(DateTime day) => day.toIso8601String().substring(0, 10);
String get _today => _day(_nowIst);

String _date(String date) =>
    DateFormat('d MMM yyyy').format(DateTime.parse(date));
String _time(Object? value) {
  final date = DateTime.tryParse('$value');
  return date == null
      ? ''
      : DateFormat('h:mm a').format(date.toUtc().add(_ist));
}

String _validity(String? start, String? end) {
  if (start != null && end != null) return '${_date(start)} – ${_date(end)}';
  if (start != null) return 'From ${_date(start)}';
  if (end != null) return 'Until ${_date(end)}';
  return 'Ongoing until paused';
}

String _exclusionExample(String? category) => switch (category) {
      'Electronics' => 'Excludes clearance items',
      'Beauty' => 'Excludes bridal packages',
      'Bridal' => 'Valid for advance bookings only',
      'Dental' => 'Valid for consultation and scaling only',
      'Fitness' => 'For new annual memberships only',
      'Labs' => 'Home collection costs extra',
      'Opticals' => 'Excludes contact lens packs',
      'Jewellery' => 'On making charges only, excludes coins',
      'Textiles' => 'Valid on new arrivals only',
      'Study Abroad' => 'On processing fees only',
      'Tailoring' => 'Fabric charged separately',
      'Medical' => 'Excludes prescription medicines',
      'Hardware' => 'Excludes cement',
      'Furniture' => 'Excludes delivery and custom orders',
      'Paint' => 'Excludes primers',
      'Auto' => 'Fitting charges extra',
      _ => 'Products or services excluded from this offer',
    };

String _normalizedOfferText(String text) => text
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceFirst(RegExp(r'[.!;]+$'), '')
    .toLowerCase();

// Keep only the fields belonging to the current scenario. Never send a
// previously entered discount when the owner switches to a custom offer.
class _Terms {
  _Reward? reward;
  final fields = <String, String>{};

  void load(_Record data) {
    final original = data['terms'] as Map? ?? const {};
    reward = _Reward.parse(data['scenarioType']);
    fields.clear();
    for (final key in const [
      'reward_value',
      'min_spend_inr',
      'max_discount_inr',
      'custom_headline',
      'custom_summary',
      'exclusion_note'
    ]) {
      if (original[key] != null) fields[key] = '${original[key]}';
    }
    // An existing free-form discount cannot safely be inferred as a percentage.
    if (reward == null || reward == _Reward.custom) {
      reward = _Reward.custom;
      if (value('custom_headline').isEmpty) {
        fields['custom_headline'] = '${data['title'] ?? ''}';
      }
      if (value('custom_summary').isEmpty) {
        fields['custom_summary'] = '${data['discount'] ?? data['title'] ?? ''}';
      }
    }
  }

  void select(_Reward type) {
    if (reward == type) return;
    fields.removeWhere((key, _) => key != 'exclusion_note');
    reward = type;
  }

  String value(String key) => fields[key]?.trim() ?? '';
  num? number(String key) => num.tryParse(value(key));

  // Remove only whole clauses which repeat the separately displayed terms.
  String get benefit {
    if (reward != _Reward.custom) return summary;
    final note = _normalizedOfferText(value('exclusion_note'));
    final text = value('custom_summary');
    if (note.isEmpty) return text;
    return text
        .split(RegExp(r'\s*·\s*|[\r\n]+'))
        .where((clause) => _normalizedOfferText(clause) != note)
        .join(' · ')
        .trim();
  }

  String? amountError(String key) {
    final text = value(key);
    if (text.isEmpty && key != 'reward_value' && reward != _Reward.voucher) {
      return null;
    }
    final amount = number(key);
    if (amount == null ||
        amount <= 0 ||
        !RegExp(r'^\d{1,9}(\.\d{1,2})?$').hasMatch(text)) {
      return 'Enter a positive number with up to two decimal places.';
    }
    if (reward == _Reward.percent &&
        key == 'reward_value' &&
        (amount < 1 || amount > 90)) {
      return 'Enter a discount between 1% and 90%.';
    }
    return null;
  }

  bool get valid {
    if (reward == null) return false;
    if (reward == _Reward.custom) {
      return value('custom_headline').isNotEmpty && benefit.isNotEmpty;
    }
    return amountError('reward_value') == null &&
        amountError(reward == _Reward.percent
                ? 'max_discount_inr'
                : 'min_spend_inr') ==
            null;
  }

  _Record get payload => {
        if (reward == _Reward.custom) ...{
          'custom_headline': value('custom_headline'),
          'custom_summary': benefit,
        } else ...{
          'reward_value': number('reward_value'),
          if (reward == _Reward.percent && number('max_discount_inr') != null)
            'max_discount_inr': number('max_discount_inr'),
          if (reward != _Reward.percent && number('min_spend_inr') != null)
            'min_spend_inr': number('min_spend_inr'),
        },
        'exclusion_note': value('exclusion_note'),
      };

  String get summary {
    String rupees(String key) => shopPrice(((number(key) ?? 0) * 100).round());
    final amount = rupees('reward_value');
    final min = rupees('min_spend_inr');
    final threshold = number('min_spend_inr') == null ? '' : ' on $min+';
    final cap = number('max_discount_inr') == null
        ? ''
        : ' (up to ${rupees('max_discount_inr')})';
    return switch (reward) {
      _Reward.percent => "Flat ${value('reward_value')}% off$cap",
      _Reward.amount => '$amount off$threshold',
      _Reward.voucher => 'Spend $min and get a $amount gift voucher',
      _Reward.cashback => '$amount cashback$threshold',
      _Reward.custom => [value('custom_headline'), benefit]
          .where((text) => text.isNotEmpty)
          .join(' · '),
      null => '',
    };
  }
}

extension _CouponEntitlement on ShopSubscription {
  bool get needsRenewal {
    final expiry = expiresAt;
    if (expiry == null || current.dailyBatches == 0) return false;
    final now = _nowIst;
    final midnight =
        DateTime.utc(now.year, now.month, now.day + 1).subtract(_ist);
    return expiry.isBefore(midnight);
  }

  bool get canPublishBatch => !fullBatches && !needsRenewal;
}

String _offerSummary(_Record row) {
  if (row['scenarioType'] == 'custom' &&
      row['terms']?['custom_summary'] != null &&
      row['terms']?['custom_headline'] == row['title']) {
    return (_Terms()..load(row)).benefit;
  }
  final summary = '${row['discount'] ?? ''}'.trim();
  if (summary.isNotEmpty || row['scenarioType'] == null) return summary;
  return (_Terms()..load(row)).summary;
}

int _used(_Record row) =>
    (row['claimed'] as int? ?? 0) + (row['redeemed'] as int? ?? 0);

String? _countError(String? value, int maximum, {int used = 0}) {
  if (maximum < 1) return 'Your plan does not include daily coupons.';
  final count = int.tryParse(value?.trim() ?? '');
  if (count == null || count < 1 || count > maximum) {
    return 'Enter a whole number between 1 and $maximum.';
  }
  if (count < used) return 'At least $used coupons are claimed or redeemed.';
  return null;
}
