import 'package:flutter/material.dart';

const maxProSkills = 6;

/// Keep the existing trade keys used for saved profiles, pricing and dispatch.
String tradeDisplayName(String tradeName) => switch (tradeName) {
      'Cleaner' => 'Cleaning',
      'Appliance Technician' => 'Appliance repair',
      _ => tradeName,
    };

class ProTrade {
  final String name;
  final IconData icon;
  const ProTrade(this.name, this.icon);

  String get displayName => tradeDisplayName(name);
}

/// Labels can be renamed. Only the master entry ID identifies a mapped skill.
class ProSkill {
  final String id;
  final String label;
  final String description;
  const ProSkill(this.id, this.label, this.description);
}

/// Before subSkillIds, profiles stored "about — task, task" in the bio.
/// Never infer a replacement skill when a saved ID has been retired.
({String bio, List<ProSkill> skills}) restoreProSkills(
  Map profile,
  List<ProSkill> available,
) {
  final bio = (profile['bio'] as String? ?? '').trim();
  final ids = (profile['subSkillIds'] as List? ?? const []).toSet();
  if (ids.isNotEmpty || available.isEmpty) {
    return (
      bio: bio,
      skills: available.where((skill) => ids.contains(skill.id)).toList(),
    );
  }
  final split = bio.lastIndexOf(' — ');
  final tasks = split < 0 ? bio : bio.substring(split + 3);
  final labels =
      tasks.split(',').map((name) => name.trim().toLowerCase()).toSet();
  final matches = available
      .where((skill) => labels.contains(skill.label.toLowerCase()))
      .toList();
  return (
    bio: split >= 0
        ? bio.substring(0, split).trim()
        : matches.isEmpty
            ? bio
            : '',
    skills: matches,
  );
}
