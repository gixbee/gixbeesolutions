import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../repositories/auth_repository.dart';
import '../../repositories/business_repository.dart';
import '../../repositories/cities_repository.dart';
import '../../repositories/worker_repository.dart'
    show selectedLocationProvider;
import '../../services/location_service.dart';

DateTime _istNow() =>
    DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));

String shopTodayIst() => _istNow().toIso8601String().substring(0, 10);

Duration untilShopMidnight() {
  final now = _istNow();
  return DateTime.utc(now.year, now.month, now.day + 1).difference(now);
}

bool isActiveCoupon(Map<String, dynamic> claim) {
  if (claim['status'] != 'ACTIVE') return false;
  final date = claim['serviceDate'];
  final end = DateTime.tryParse('${claim['endsAt']}');
  return (date == null || date == shopTodayIst()) &&
      (end == null || end.isAfter(DateTime.now()));
}

List<Map<String, dynamic>> _rows(Object? value) => (value as List? ?? const [])
    .map((row) => Map<String, dynamic>.from(row as Map))
    .toList();

class NearbyShop {
  NearbyShop(this.place) {
    for (final offer in _rows(place['offers'])) {
      if (offer['claimMode'] == 'CLAIM') {
        batches.add(offer);
      } else if (offer['claimMode'] == 'DISPLAY') {
        walkIns.add(offer);
      }
    }
  }

  final Map<String, dynamic> place;
  final walkIns = <Map<String, dynamic>>[];
  final batches = <Map<String, dynamic>>[];
  String get id => place['id'] as String;
  String get name => place['name'] as String;
  String get category => place['category'] as String? ?? 'Other';
  String get location => place['location'] as String? ?? '';
  Iterable<Map<String, dynamic>> get liveBatches =>
      batches.where((b) => b['paused'] != true);
  int get available =>
      liveBatches.fold(0, (n, b) => n + (b['available'] as int? ?? 0));
  int get total => liveBatches.fold(0, (n, b) => n + (b['total'] as int? ?? 0));
  Map<String, dynamic>? get featuredBatch =>
      liveBatches.where((b) => (b['available'] as int? ?? 0) > 0).firstOrNull;
  String get teaser {
    final coupon = featuredBatch;
    if (coupon == null) return 'Explore walk-in offers';
    final benefit =
        coupon['offerSummary'] ?? coupon['discount'] ?? coupon['title'];
    return 'Today’s coupon: $benefit';
  }
}

class ShopDiscovery {
  ShopDiscovery.fromJson(Map<String, dynamic> json)
      : districtId = json['districtId'] as String?,
        districts = _rows(json['districts']),
        shops = _rows(json['shops']).map(NearbyShop.new).toList();

  final String? districtId;
  final List<Map<String, dynamic>> districts;
  final List<NearbyShop> shops;
  Map<String, dynamic>? get district =>
      districts.where((item) => item['id'] == districtId).firstOrNull;
}

// A district chosen here scopes offers only. A new Home address or account
// restores automatic district selection without changing any saved address.
final offerDistrictProvider = StateProvider<String?>((ref) {
  ref.watch(currentUserProvider.select((u) => u.value?.id));
  ref.watch(currentPlaceIdProvider);
  ref.watch(currentCityProvider);
  ref.watch(selectedLocationProvider);
  return null;
});

// Keep only visible data fresh. Resume after backgrounding and recheck at
// the next stock tick, plan boundary or Indian midnight, whichever is first.
void _refreshWhileVisible(Ref ref, {DateTime? boundary}) {
  Timer? timer;
  void stop() => timer?.cancel();
  void schedule() {
    stop();
    var wait = const Duration(seconds: 30);
    final midnight = untilShopMidnight();
    if (midnight < wait) wait = midnight;
    final remaining = boundary?.difference(DateTime.now());
    if (remaining != null && remaining > Duration.zero && remaining < wait) {
      wait = remaining;
    }
    timer = Timer(wait, ref.invalidateSelf);
  }

  final lifecycle =
      AppLifecycleListener(onPause: stop, onResume: ref.invalidateSelf);
  ref.onCancel(stop);
  ref.onResume(schedule);
  ref.onDispose(() {
    stop();
    lifecycle.dispose();
  });
  schedule();
}

final shopDiscoveryProvider =
    FutureProvider.autoDispose<ShopDiscovery>((ref) async {
  ref.watch(currentUserProvider.select((u) => u.value?.id));
  final data = await ref.watch(businessRepositoryProvider).discoverShops(
        districtId: ref.watch(offerDistrictProvider),
        locationId: ref.watch(currentPlaceIdProvider),
        cityId: ref.watch(currentCityProvider)?.id,
        hasPin:
            ref.watch(selectedLocationProvider.select((pin) => pin != null)),
      );
  if (ref.mounted) {
    _refreshWhileVisible(ref,
        boundary: DateTime.tryParse('${data['refreshAt']}'));
  }
  return ShopDiscovery.fromJson(data);
});

final shopCoinsProvider = FutureProvider.autoDispose<int>((ref) {
  ref.watch(currentUserProvider.select((u) => u.value?.id));
  _refreshWhileVisible(ref);
  return ref.watch(businessRepositoryProvider).shopCoinBalance();
});

final customerCouponsProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) {
  ref.watch(currentUserProvider.select((u) => u.value?.id));
  _refreshWhileVisible(ref);
  return ref.watch(businessRepositoryProvider).shopOfferClaims();
});

void refreshShopCustomer(WidgetRef ref) {
  ref.invalidate(shopDiscoveryProvider);
  ref.invalidate(customerCouponsProvider);
  ref.invalidate(shopCoinsProvider);
}

Future<void> reloadShopCustomer(WidgetRef ref) async {
  refreshShopCustomer(ref);
  try {
    await ref.read(shopDiscoveryProvider.future);
  } catch (_) {
    // The watched provider renders the error and retry action.
  }
}
