import 'package:intl/intl.dart';

String businessPlanName(String code) => switch (code) {
      'STARTER' => 'Starter',
      'PRO' => 'Pro',
      'FREE' => 'Free',
      _ => code,
    };

String businessPrice(int paise) => NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: paise % 100 == 0 ? 0 : 2,
    ).format(paise / 100);

String businessDate(DateTime date) =>
    DateFormat('d MMM yyyy, h:mm a').format(date.toLocal());

class BusinessPlan {
  BusinessPlan.fromJson(Map row)
      : code = row['code'] as String,
        pricePaise = row['pricePaise'] as int,
        days = row['validityDays'] as int,
        operators = row['operators'] as int,
        action = row['action'] as String?,
        amountPaise = row['amountPaise'] as int?;

  final String code;
  final int pricePaise;
  final int days;
  final int operators;
  final String? action;
  final int? amountPaise;

  String get name => businessPlanName(code);
  bool get purchasable =>
      (amountPaise ?? 0) > 0 &&
      const {'PURCHASE', 'RENEW', 'UPGRADE'}.contains(action);
}

/// The server decides which grant applies, including expiry and legacy grants.
/// Evaluate quota hints against the same snapshot used to display the plan.
class BusinessSubscription<T extends BusinessPlan> {
  BusinessSubscription.fromJson(Map data, T Function(Map) parse)
      : plans = (data['plans'] as List).map((p) => parse(p as Map)).toList(),
        grantId = data['grantId'] as String?,
        status = data['status'] as String,
        lastPlan = data['lastPlan'] as String?,
        startsAt = DateTime.tryParse('${data['startsAt']}'),
        expiresAt = DateTime.tryParse('${data['expiresAt']}'),
        activeOperators = data['usage']['activeOperators'] as int,
        pendingOperators = data['usage']['pendingOperators'] as int {
    current = plans.singleWhere((plan) => plan.code == data['planCode']);
  }

  final List<T> plans;
  late final T current;
  final String? grantId;
  final String status;
  final String? lastPlan;
  final DateTime? startsAt;
  final DateTime? expiresAt;
  final int activeOperators;
  final int pendingOperators;

  bool get fullOperators =>
      activeOperators + pendingOperators >= current.operators;
  String get nextPlan => switch (current.code) {
        'FREE' => 'Starter',
        'STARTER' => 'Pro',
        _ => '',
      };
}
