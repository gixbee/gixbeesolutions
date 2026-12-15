import 'package:flutter/material.dart';

import '../../theme.dart';

/// Keys match `hiring-catalogue.json` sector `icon` field.
const _sectorIcons = {
  'bolt': Icons.bolt,
  'pipe': Icons.plumbing,
  'broom': Icons.cleaning_services,
  'roller': Icons.format_paint,
  'hammer': Icons.handyman,
  'fan': Icons.ac_unit,
  'car': Icons.directions_car_outlined,
  'box': Icons.inventory_2_outlined,
  'chef': Icons.restaurant,
  'shield': Icons.shield_outlined,
  'store': Icons.storefront_outlined,
  'briefcase': Icons.work_outline,
  'laptop': Icons.laptop_mac_outlined,
  'book': Icons.menu_book_outlined,
  'health': Icons.favorite_outline,
  'cal': Icons.event_outlined,
  'dumbbell': Icons.fitness_center,
  'lotus': Icons.spa_outlined,
};

/// Fallback when API `icon` is missing or stale in DB.
const _sectorIconsById = {
  'electrical': Icons.bolt,
  'plumbing': Icons.plumbing,
  'cleaning': Icons.cleaning_services,
  'painting': Icons.format_paint,
  'construction': Icons.handyman,
  'hvac': Icons.ac_unit,
  'driving': Icons.directions_car_outlined,
  'delivery': Icons.inventory_2_outlined,
  'cooking': Icons.restaurant,
  'security': Icons.shield_outlined,
  'retail': Icons.storefront_outlined,
  'office': Icons.business_center_outlined,
  'tech': Icons.computer_outlined,
  'teaching': Icons.menu_book_outlined,
  'healthcare': Icons.favorite_outline,
  'events': Icons.event_outlined,
  'fitness': Icons.fitness_center,
  'beauty': Icons.spa_outlined,
};

IconData hiringSectorIcon(Map<String, dynamic> sector) {
  final key = '${sector['icon'] ?? ''}'.trim().toLowerCase();
  if (key.isNotEmpty && _sectorIcons.containsKey(key)) {
    return _sectorIcons[key]!;
  }
  final id = '${sector['id'] ?? ''}'.trim().toLowerCase();
  return _sectorIconsById[id] ?? Icons.work_outline;
}

class _SectorIconBadge extends StatelessWidget {
  const _SectorIconBadge({required this.tint, required this.icon});

  final Color tint;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 48,
      height: 48,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tint.withValues(alpha: 0.14),
          shape: BoxShape.circle,
        ),
        child: Center(
          child: Icon(icon, color: tint, size: 22),
        ),
      ),
    );
  }
}

class HiringSectorGrid extends StatelessWidget {
  const HiringSectorGrid({
    super.key,
    required this.sectors,
    required this.selectedId,
    required this.onSelect,
  });

  final List<Map<String, dynamic>> sectors;
  final String? selectedId;
  final ValueChanged<Map<String, dynamic>> onSelect;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Match the employment cards above. Equalize only the cards in each
        // row so that longer sector names can grow at the user's text size.
        final minimumWidth =
            88 * MediaQuery.textScalerOf(context).scale(12) / 12;
        final columns = ((constraints.maxWidth + 10) / (minimumWidth + 10))
            .floor()
            .clamp(1, 3)
            .toInt();
        return Column(
          spacing: 10,
          children: [
            for (var start = 0; start < sectors.length; start += columns)
              IntrinsicHeight(
                child: Row(
                  spacing: 10,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var offset = 0; offset < columns; offset++)
                      Expanded(
                        child: start + offset < sectors.length
                            ? _tile(context, sectors[start + offset])
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _tile(BuildContext context, Map<String, dynamic> sector) {
    final gx = context.gx;
    final selected = selectedId == '${sector['id']}';
    final colorHex = '${sector['color'] ?? '#12B76A'}';
    final color = int.tryParse(colorHex.replaceFirst('#', '0xFF'));
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: selected ? context.gxSuccessSurface : gx.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: selected ? context.gxSuccessInk : gx.border,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onSelect(sector),
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 12, 6, 10),
                child: Column(
                  children: [
                    _SectorIconBadge(
                        tint: color == null ? gx.accent : Color(color),
                        icon: hiringSectorIcon(sector)),
                    const SizedBox(height: 8),
                    Text(
                      '${sector['label']}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        height: 1.25,
                        color: selected ? context.gxSuccessInk : gx.ink,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                const PositionedDirectional(
                  top: 5,
                  end: 5,
                  child: CircleAvatar(
                    radius: 9,
                    backgroundColor: GixbeeTheme.greenAction,
                    child: Icon(Icons.check, size: 12, color: Colors.white),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
