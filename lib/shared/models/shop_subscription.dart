import 'business_subscription.dart';

const shopPlanName = businessPlanName;
const shopPrice = businessPrice;
const shopDate = businessDate;

class ShopPlan extends BusinessPlan {
  ShopPlan.fromJson(Map row)
      : generalOffers = row['generalOffers'] as int?,
        dailyBatches = row['dailyBatches'] as int,
        couponsPerBatch = row['couponsPerBatch'] as int,
        repeatYesterday = row['repeatYesterday'] == true,
        redeem = row['redeem'] == true,
        cancel = row['cancel'] == true,
        operatorSummary = row['operatorSummary'] == true,
        super.fromJson(row);

  final int? generalOffers;
  final int dailyBatches;
  final int couponsPerBatch;
  final bool repeatYesterday;
  final bool redeem;
  final bool cancel;
  final bool operatorSummary;
  bool get canManageCoupons => redeem || cancel;
}

class ShopSubscription extends BusinessSubscription<ShopPlan> {
  ShopSubscription.fromJson(Map data)
      : liveOffers = data['usage']['liveOffers'] as int,
        dailyBatches = data['usage']['dailyBatches'] as int,
        photos = List<String>.from(data['photos'] as List? ?? const []),
        yesterdayBatches = List<Map<String, dynamic>>.from(
            data['yesterdayBatches'] as List? ?? const []),
        super.fromJson(data, ShopPlan.fromJson);

  final int liveOffers;
  final int dailyBatches;
  final List<String> photos;
  final List<Map<String, dynamic>> yesterdayBatches;

  bool get fullOffers =>
      current.generalOffers != null && liveOffers >= current.generalOffers!;
  bool get fullBatches => dailyBatches >= current.dailyBatches;
}
