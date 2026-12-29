import 'business_subscription.dart';

enum ServiceFeature {
  packages,
  photos,
  operators,
  onlineCalendar,
  offlineCalendar
}

class ServicePlan extends BusinessPlan {
  ServicePlan.fromJson(Map row)
      : packages = row['packages'] as int,
        photos = row['photos'] as int,
        offlineCalendar = row['offlineCalendar'] == true,
        onlineCalendar = row['onlineCalendar'] == true,
        super.fromJson(row);

  final int packages;
  final int photos;
  final bool offlineCalendar;
  final bool onlineCalendar;

  String benefit(ServiceFeature feature) => switch (feature) {
        ServiceFeature.packages => '$packages active service packages',
        ServiceFeature.photos => '$photos business photos',
        ServiceFeature.operators => '$operators additional operators',
        ServiceFeature.onlineCalendar => 'online calendar management',
        ServiceFeature.offlineCalendar => 'manual calendar management',
      };
}

class ServiceSubscription extends BusinessSubscription<ServicePlan> {
  ServiceSubscription.fromJson(Map data)
      : packages = data['usage']['packages'] as int,
        photos = data['usage']['photos'] as int,
        operatorIds =
            Set<String>.from(data['usage']['operatorIds'] ?? const []),
        super.fromJson(data, ServicePlan.fromJson);

  final int packages;
  final int photos;
  final Set<String> operatorIds;

  // Unsaved gallery edits are relative to the last persisted snapshot.
  // Granting the same user another hall in this business uses no extra seat.
  bool allows(ServiceFeature feature,
      {int delta = 0, String? userId, ServicePlan? plan}) {
    final target = plan ?? current;
    return switch (feature) {
      ServiceFeature.packages => packages + delta < target.packages,
      ServiceFeature.photos => photos + delta < target.photos,
      ServiceFeature.operators => target.operators > 0 &&
          (operatorIds.contains(userId) ||
              activeOperators + pendingOperators < target.operators),
      ServiceFeature.onlineCalendar => target.onlineCalendar,
      ServiceFeature.offlineCalendar => target.offlineCalendar,
    };
  }

  ServicePlan? upgradeFor(ServiceFeature feature, {int delta = 0}) => plans
      .where((plan) =>
          plan.pricePaise > current.pricePaise &&
          allows(feature, delta: delta, plan: plan))
      .firstOrNull;

  String limitMessage(ServiceFeature feature, {int delta = 0}) {
    final message = switch (feature) {
      ServiceFeature.packages =>
        '${current.name} allows ${current.benefit(feature)}. Deactivate a package to free up space.',
      ServiceFeature.photos =>
        '${current.name} allows ${current.benefit(feature)}. Your existing photos are kept.',
      ServiceFeature.operators => current.operators == 0
          ? 'Free includes owner access only.'
          : '${current.name} allows ${current.benefit(feature)}. Invitations reserve a place.',
      ServiceFeature.onlineCalendar ||
      ServiceFeature.offlineCalendar =>
        'Calendar management is locked on ${current.name}.',
    };
    final next = upgradeFor(feature, delta: delta);
    if (next == null) return message;
    return '$message ${next.name} includes ${next.benefit(feature)} for ${businessPrice(next.pricePaise)} every ${next.days} days.';
  }
}
