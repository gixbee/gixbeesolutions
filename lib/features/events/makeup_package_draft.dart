import 'package:uuid/uuid.dart';

import 'makeup_package_catalog.dart';
import 'makeup_package_price.dart';

List<Map<String, dynamic>> _copyRows(dynamic value) => [
      if (value is List)
        for (final item in value.whereType<Map>())
          Map<String, dynamic>.from(item),
    ];

/// Each level retains its changes while the owner compares presets. Only the
/// selected level is saved, as one independently priced package card.
class MakeupPackageLevel {
  MakeupPackageLevel(this.name, Iterable<String> ids,
      [Map<String, dynamic>? initial])
      : included = ids.toSet(),
        custom = _copyRows(initial?['customServices']),
        extras = _copyRows(initial?['extraAddons']),
        flags = Set<String>.from(initial?['addonFlags'] ?? const []),
        price = MakeupPrice(initial: initial);

  String name;
  final Set<String> included, flags;
  final List<Map<String, dynamic>> custom, extras;
  final MakeupPrice price;

  void include(String id, bool selected) {
    if (selected) {
      included.add(id);
      extras.removeWhere((item) => item['serviceId'] == id);
    } else {
      included.remove(id);
    }
  }

  Map<String, dynamic>? extraFor(String id) =>
      extras.where((item) => item['serviceId'] == id).firstOrNull;

  void add(String group, String label, {String serviceId = '', int? amount}) {
    final entry = <String, dynamic>{
      'id': const Uuid().v4(),
      'categoryId': group,
      'label': label.trim(),
    };
    if (amount == null) {
      custom.add(entry);
    } else {
      extras.add({...entry, 'serviceId': serviceId, 'price': amount});
    }
  }
}

class MakeupPackageDraft {
  MakeupPackageDraft(
      {this.initial, List<Map<String, dynamic>> items = const []})
      : id = initial?['id'] as String? ?? const Uuid().v4(),
        category = initial?['packageCategory'] as String? ?? '',
        gender = initial?['gender'] as String? ?? '',
        level = initial?['level'] as String? ?? '',
        events = Set<String>.from(initial?['eventsCovered'] ?? const []) {
    if (!MakeupPackageCatalog.categories.containsKey(category)) category = '';
    if (!MakeupPackageCatalog.events.containsKey(gender)) gender = '';
    if (!MakeupPackageCatalog.levels.contains(level)) level = '';
    final saved = initial;
    if (saved != null && level.isNotEmpty && gender.isNotEmpty) {
      _levels[level] = MakeupPackageLevel(saved['name'] ?? '',
          List<String>.from(saved['includedServiceIds'] ?? const []), saved);
    }
    for (final row in items) {
      final rate = row['price'];
      final key = row['categoryId'];
      if (row['kind'] == 'ITEM' &&
          row['active'] != false &&
          key is String &&
          rate is int &&
          rate > 0) {
        _rates.putIfAbsent(key, () => rate);
      }
    }
  }

  final Map<String, dynamic>? initial;
  final String id;
  final Set<String> events;
  final _levels = <String, MakeupPackageLevel>{};
  final _rates = <String, int>{};
  String category, gender, level;

  MakeupPackageLevel? get current => _levels[level];
  bool get wedding => category == 'wedding_related';
  bool get hasSelections => _levels.isNotEmpty || events.isNotEmpty;

  int rate(MakeupPackageService service) => service.rate(gender, _rates);

  void changeCategory(String next) {
    if (category == next) return;
    category = next;
    if (!wedding) {
      events.clear();
      for (final draft in _levels.values) {
        draft.included.removeWhere((id) => id.startsWith('mk_'));
        draft.extras
            .removeWhere((item) => item['categoryId'] == 'makeup_draping');
        draft.custom
            .removeWhere((item) => item['categoryId'] == 'makeup_draping');
      }
    }
  }

  void changeGender(String next) {
    if (gender == next) return;
    if (gender.isNotEmpty) {
      events.clear();
      _levels.clear();
      level = '';
    }
    gender = next;
    if (level.isNotEmpty) changeLevel(level);
  }

  void changeLevel(String next) {
    level = next;
    if (gender.isEmpty) return;
    _levels.putIfAbsent(next, () {
      final (name, ids) =
          MakeupPackageCatalog.presets[(category, gender, next)]!;
      return MakeupPackageLevel(name, ids);
    });
  }

  Map<String, List<String>> get includedGroups {
    final groups = <String, List<String>>{};
    final draft = current!;
    for (final group
        in MakeupPackageCatalog.visibleServices(category, gender).entries) {
      final labels = [
        for (final service in group.value)
          if (draft.included.contains(service.id)) service.label,
        for (final row in draft.custom)
          if (row['categoryId'] == group.key) row['label'] as String,
      ];
      if (labels.isNotEmpty) groups[group.key] = labels;
    }
    return groups;
  }

  Map<String, dynamic> toEntry({required bool active}) {
    final draft = current!;
    final services = MakeupPackageCatalog.visibleServices(category, gender);
    final singleTotal = services.values
        .expand((items) => items)
        .where((s) => draft.included.contains(s.id))
        .fold<int>(0, (sum, s) => sum + rate(s));
    return {
      ...?initial,
      'id': id,
      'makeupVersion': 1,
      'kind': 'PACKAGE',
      'name': draft.name.trim(),
      'category': MakeupPackageCatalog.categories[category],
      'packageCategory': category,
      'level': level,
      'gender': gender,
      'eventsCovered': wedding ? events.toList() : <String>[],
      'includedServiceIds': draft.included.toList(),
      'customServices': _copyRows(draft.custom),
      'extraAddons': _copyRows(draft.extras),
      'addonFlags': draft.flags.toList(),
      'singleServicesTotal': singleTotal,
      'includes': includedGroups.values.expand((labels) => labels).join(', '),
      ...draft.price.fields,
      'active': active,
      'addon': false,
      'photos': initial?['photos'] ?? <String>[],
    };
  }
}
