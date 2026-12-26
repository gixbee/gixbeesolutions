import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../repositories/master_entries_repository.dart';
import 'pro_skill_taxonomy.dart';

/// Keep successful lookups warm for the next screen. A failed request must
/// remain retryable and must never replace the catalogue with static choices.
Future<T> _load<T>(Ref ref, Duration ttl, Future<T> Function() fetch) async {
  final link = ref.keepAlive();
  try {
    final result = await fetch();
    if (ref.mounted) {
      final timer = Timer(ttl, link.close);
      ref.onDispose(timer.cancel);
    }
    return result;
  } catch (_) {
    link.close();
    rethrow;
  }
}

final proTradesProvider = FutureProvider.autoDispose<List<ProTrade>>((ref) {
  final repo = ref.watch(masterEntriesRepositoryProvider);
  return _load(ref, const Duration(minutes: 10), () async {
    final entries = await repo.getByType('PRO_TRADE');
    return [
      for (final item in entries)
        if (item.isActive != false && item.label.trim().isNotEmpty)
          ProTrade(item.label.trim(), proTradeIcon(item.icon)),
    ];
  });
});

IconData proTradeIcon(String? name) => switch (name) {
      'bolt_rounded' => Icons.bolt_rounded,
      'plumbing_rounded' => Icons.plumbing_rounded,
      'directions_car_rounded' => Icons.directions_car_rounded,
      'cleaning_services_rounded' => Icons.cleaning_services_rounded,
      'medical_services_rounded' => Icons.medical_services_rounded,
      'ac_unit_rounded' => Icons.ac_unit_rounded,
      'restaurant_rounded' => Icons.restaurant_rounded,
      'security_rounded' => Icons.security_rounded,
      'spa_rounded' => Icons.spa_rounded,
      'local_laundry_service_rounded' => Icons.local_laundry_service_rounded,
      'format_paint_rounded' => Icons.format_paint_rounded,
      'pest_control_rounded' => Icons.pest_control_rounded,
      'devices_rounded' => Icons.devices_rounded,
      'grass_rounded' => Icons.grass_rounded,
      'construction_rounded' => Icons.construction_rounded,
      _ => Icons.handyman_rounded,
    };

/// Instant Help and Earn Hourly share a single source of mapped skills.
/// "Other" belongs only to the customer flow and never counts as a skill.
final subSkillsProvider =
    FutureProvider.autoDispose.family<List<ProSkill>, String>((ref, tradeName) {
  final repo = ref.watch(masterEntriesRepositoryProvider);
  return _load(ref, const Duration(minutes: 1), () async {
    final entries = await repo.getByType('PRO_SUB_SKILL', category: tradeName);
    final skills = <ProSkill>[];
    final labels = <String>{};
    for (final item in entries) {
      final label = item.label.trim();
      final key = label.toLowerCase();
      if (item.isActive == false ||
          item.category != tradeName ||
          item.id.isEmpty ||
          label.isEmpty ||
          key == 'other' ||
          !labels.add(key)) {
        continue;
      }
      final description = item.value?.trim() ?? '';
      skills.add(
          ProSkill(item.id, label, description == label ? '' : description));
      if (skills.length == maxProSkills) break;
    }
    return skills;
  });
});
