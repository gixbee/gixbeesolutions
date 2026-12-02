import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'hiring_master_picker.dart';

class _PositionGroup {
  const _PositionGroup(this.label, this.subtitle, this.positions);

  final String label;
  final String subtitle;
  final List<HiringPositionPick> positions;
}

final _groupCatalogue = FutureProvider<Map<String, dynamic>>((ref) async {
  final source =
      await rootBundle.loadString('assets/job-seeker-position-groups.json');
  return jsonDecode(source) as Map<String, dynamic>;
});

List<_PositionGroup> _sectorGroups(
  Map<String, dynamic> groups,
  String sectorId,
  List<HiringPositionPick> positions,
) {
  final byId = {
    for (final role in positions) role.id: role,
  };
  final result = <_PositionGroup>[];
  for (final group in (groups[sectorId] as List? ?? []).whereType<Map>()) {
    final active = (group['positionIds'] as List)
        .map((id) => byId[id])
        .whereType<HiringPositionPick>()
        .toList();
    if (active.isNotEmpty) {
      result.add(_PositionGroup(
        group['label'] as String,
        group['subtitle'] as String,
        active,
      ));
    }
  }
  return result;
}

class SeekerPositionGroups extends ConsumerWidget {
  const SeekerPositionGroups({
    super.key,
    required this.sectorId,
    required this.selectedId,
    required this.positions,
    required this.onPick,
  });

  final String sectorId;
  final String? selectedId;
  final List<HiringPositionPick> positions;
  final ValueChanged<HiringPositionPick> onPick;

  Future<void> _select(BuildContext context, _PositionGroup group) async {
    if (group.positions.length == 1) {
      onPick(group.positions.single);
      return;
    }
    final role = await showModalBottomSheet<HiringPositionPick>(
      context: context,
      useSafeArea: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          ListTile(
              title: Text(group.label,
                  style: Theme.of(context).textTheme.titleLarge)),
          for (final role in group.positions)
            ListTile(
              title: Text(role.label),
              selected: selectedId == role.id,
              onTap: () => Navigator.pop(context, role),
            ),
        ],
      ),
    );
    if (context.mounted && role != null) onPick(role);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalogue = ref.watch(_groupCatalogue).value;
    if (catalogue == null) return const SizedBox.shrink();
    final groups = _sectorGroups(catalogue, sectorId, positions);
    if (groups.isEmpty) return const SizedBox.shrink();
    return Card(
      child: ExpansionTile(
        initiallyExpanded: selectedId == null,
        title: const Text('Browse job categories'),
        children: [
          for (final group in groups)
            ListTile(
              title: Text(group.label),
              subtitle: group.subtitle.isEmpty ? null : Text(group.subtitle),
              selected: group.positions.any((role) => role.id == selectedId),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _select(context, group),
            ),
        ],
      ),
    );
  }
}
