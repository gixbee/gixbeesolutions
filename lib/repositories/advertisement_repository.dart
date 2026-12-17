import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/location_service.dart';
import 'auth_repository.dart';
import 'cities_repository.dart';
import 'worker_repository.dart';

typedef _Audience = ({
  String userId,
  String? locationId,
  String? cityId,
  bool selected,
});

/// A separate family entry prevents Riverpod's previous data from appearing
/// during a location change. A selected, unmapped pin gets only global ads.
final homeAdvertisementsProvider =
    Provider.autoDispose<List<Advertisement>>((ref) {
  final userId = ref.watch(currentUserProvider.select((u) => u.value?.id));
  if (userId == null) return const [];
  final locationId = ref.watch(currentPlaceIdProvider);
  final cityId = ref.watch(currentCityProvider.select((c) => c?.id));
  final hasPin = ref.watch(selectedLocationProvider.select((p) => p != null));
  final feed = ref.watch(_feedProvider((
    userId: userId,
    locationId: locationId,
    cityId: locationId == null ? cityId : null,
    selected: hasPin || locationId != null || cityId != null,
  )));
  return feed.value?.where((ad) => !ad.expired).toList() ?? const [];
});

final _feedProvider = FutureProvider.autoDispose
    .family<List<Advertisement>, _Audience>((ref, audience) async {
  final dio = ref.watch(dioProvider);
  final query = <String, dynamic>{
    if (audience.selected) 'selected': true,
    if (audience.locationId != null) 'locationId': audience.locationId,
    if (audience.cityId != null) 'cityId': audience.cityId,
  };
  final cancel = CancelToken();
  Timer? refresh;
  final lifecycle = AppLifecycleListener(
    onPause: () => refresh?.cancel(),
    onResume: ref.invalidateSelf,
  );
  ref.onDispose(() {
    cancel.cancel();
    refresh?.cancel();
    lifecycle.dispose();
  });
  try {
    final response = await dio.get<Map<String, dynamic>>('/advertisements/feed',
        queryParameters: query, cancelToken: cancel);
    if (!ref.mounted || response.data == null) return const [];
    final json = response.data!;
    // Translate deadlines from the server clock to tolerate device clock skew.
    final now = DateTime.now();
    final serverTime = DateTime.parse(json['serverTime']);
    final base = dio.options.baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final ids = <String>{};
    final ads = <Advertisement>[];
    var next = DateTime.parse(json['refreshAt']).difference(serverTime);
    for (final item in (json['items'] as List).whereType<Map>()) {
      final id = item['id'] as String;
      final poster = item['posterUrl'] as String;
      final remaining =
          DateTime.parse(item['expiresAt']).difference(serverTime);
      if (remaining <= Duration.zero ||
          !poster.startsWith('/advertisements/$id/poster?') ||
          !ids.add(id)) {
        continue;
      }
      if (remaining < next) next = remaining;
      ads.add(Advertisement._(
        id: id,
        title: item['title'],
        description: item['description'] ?? '',
        posterUrl: '$base$poster',
        redirect: _webUrl(item['redirectUrl']),
        expiresAt: now.add(remaining),
        viewId: item['viewId'],
        location: query,
      ));
    }
    refresh = Timer(next > Duration.zero ? next : const Duration(seconds: 5),
        ref.invalidateSelf);
    return ads;
  } catch (_) {
    // A campaign outage must never hide the customer's ordinary offers.
    if (ref.mounted) {
      refresh = Timer(const Duration(minutes: 1), ref.invalidateSelf);
    }
    return const [];
  }
});

Uri? _webUrl(String? text) {
  final url = Uri.tryParse(text?.trim() ?? '');
  return url != null &&
          (url.scheme == 'https' || url.scheme == 'http') &&
          url.host.isNotEmpty &&
          url.userInfo.isEmpty
      ? url
      : null;
}

class Advertisement {
  final String id;
  final String title;
  final String description;
  final String posterUrl;
  final Uri? redirect;
  final DateTime expiresAt;
  final String viewId;
  final Map<String, dynamic> location;

  const Advertisement._({
    required this.id,
    required this.title,
    required this.description,
    required this.posterUrl,
    required this.redirect,
    required this.expiresAt,
    required this.viewId,
    required this.location,
  });

  bool get expired => !expiresAt.isAfter(DateTime.now());
}

final advertisementEventsProvider =
    Provider.autoDispose((ref) => AdvertisementEvents(ref.watch(dioProvider)));

/// The carousel may build a slide more than once during infinite scrolling.
/// Retain the latest server-issued view per ad for the lifetime of the strip.
class AdvertisementEvents {
  AdvertisementEvents(this._dio);
  final Dio _dio;
  final _impressions = <String, String>{};
  final _clicks = <String, String>{};

  Future<void> record(Advertisement ad, {bool click = false}) async {
    final seen = click ? _clicks : _impressions;
    if (ad.expired || seen[ad.id] == ad.viewId) return;
    seen[ad.id] = ad.viewId;
    try {
      await _dio.post('/advertisements/${ad.id}/events', data: {
        ...ad.location,
        'viewId': ad.viewId,
        'kind': click ? 'click' : 'impression',
      });
    } catch (_) {
      // Tracking is best effort and must not delay opening a destination.
      if (seen[ad.id] == ad.viewId) seen.remove(ad.id);
    }
  }
}
