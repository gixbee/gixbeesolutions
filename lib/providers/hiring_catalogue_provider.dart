import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../repositories/matching_repository.dart';
import '../services/app_data_cache.dart';

/// Both wizards recheck the version when opened. Only the data stays cached
/// between visits, so no polling or lifecycle listeners survive the last form.
final hiringCatalogueSnapshotProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final repo = ref.watch(matchingRepositoryProvider);
  final cache = AppDataCache.instance;
  final lifecycle = AppLifecycleListener(onResume: () => ref.invalidateSelf());
  final poll =
      Timer.periodic(const Duration(minutes: 15), (_) => ref.invalidateSelf());
  ref.onDispose(() {
    lifecycle.dispose();
    poll.cancel();
  });

  if (cache.hiringSnapshotActive != null) {
    try {
      final version = (await repo.fetchCacheVersions())['hiring_master'];
      if (version != null && cache.hiringSnapshotFresh(version)) {
        return cache.hiringSnapshotActive!;
      }
    } catch (_) {
      // If the version endpoint is unavailable, fetch the current catalogue.
    }
  }
  final body = await repo.hiringCatalogue();
  final version = (body['cacheVersion'] as num?)?.toInt();
  if (ref.mounted && version != null) cache.putHiringSnapshot(body, version);
  return body;
});

List<Map<String, dynamic>> activeHiringRows(Object? rows) => rows is List
    ? rows
        .whereType<Map>()
        .where((row) => row['isActive'] != false)
        .map((row) => Map<String, dynamic>.from(row))
        .toList()
    : [];

/// An existing position may have been moved to a different sector since
/// the search result or the user's saved profile was created.
bool positionAvailableIn(Map<String, dynamic> detail, String? sectorId) =>
    detail['isActive'] != false &&
    (!detail.containsKey('sectors') ||
        activeHiringRows(detail['sectors'])
            .any((row) => row['id'] == sectorId));
