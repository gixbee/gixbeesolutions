import 'business_subscription.dart';

const shopPlanName = businessPlanName;
const shopPrice = businessPrice;
const shopDate = businessDate;

class ShopPlan extends BusinessPlan {
  ShopPlan.fromJson(super.row)
      : generalOffers = row['generalOffers'] as int?,
        dailyBatches = row['dailyBatches'] as int,
        couponsPerBatch = row['couponsPerBatch'] as int,
        repeatYesterday = row['repeatYesterday'] == true,
        redeem = row['redeem'] == true,
        cancel = row['cancel'] == true,
        operatorSummary = row['operatorSummary'] == true,
        super.fromJson();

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
      : couponsLeft = data['usage']['couponsLeft'] as int? ?? 0,
        pendingClaims = data['usage']['pendingClaims'] as int? ?? 0,
        redeemedToday = data['usage']['redeemedToday'] as int? ?? 0,
        walkIns =
            (data['usage']['walkIns'] ?? data['usage']['liveOffers']) as int,
        liveOffers = data['usage']['liveOffers'] as int,
        dailyBatches = data['usage']['dailyBatches'] as int,
        photos = List<String>.from(data['photos'] as List? ?? const []),
        yesterdayBatches = List<Map<String, dynamic>>.from(
            data['yesterdayBatches'] as List? ?? const []),
        super.fromJson(data, ShopPlan.fromJson);

  final int liveOffers;
  final int couponsLeft;
  final int pendingClaims;
  final int redeemedToday;
  final int walkIns;
  final int dailyBatches;
  final List<String> photos;
  final List<Map<String, dynamic>> yesterdayBatches;

  bool get fullOffers =>
      current.generalOffers != null && liveOffers >= current.generalOffers!;
  bool get fullBatches => dailyBatches >= current.dailyBatches;
}
