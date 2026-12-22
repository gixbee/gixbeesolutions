import 'work_schedule.dart' show profileChoices, toggleWorkChoice;

const workModeLabels = {
  'ONSITE': 'Onsite',
  'HYBRID': 'Hybrid',
  'REMOTE': 'Remote',
};

Iterable<String> get workModeCodes => workModeLabels.keys;
String hiringWorkModeLabel(String code) => workModeLabels[code] ?? code;

/// Older catalogue and listing responses predate the position-level switch.
bool workModeApplicable(Map? fields) =>
    (fields?['isWorkModeApplicable'] ?? fields?['is_work_mode_applicable']) !=
    false;

/// Older remote-only postings stored the arrangement in the location column.
String workLocationLabel(Object? value, {required bool applicable}) {
  final label = value?.toString().trim() ?? '';
  return !applicable && label.toUpperCase() == 'REMOTE' ? '' : label;
}

/// A legacy profile can carry a resolved preference outside seekerDetails.
/// Never replace a profile's own selection with another profile's default.
Set<String> candidateWorkModes(Map profile) {
  final details = profile['seekerDetails'] as Map?;
  if (!workModeApplicable(profile) || !workModeApplicable(details)) return {};
  for (final source in [details, profile]) {
    if (source?['workModes'] is List || source?['workMode'] != null) {
      return profileChoices(source, 'workMode', workModeCodes);
    }
  }
  return {};
}

List<String> readWorkModes(Map? fields) {
  if (!workModeApplicable(fields)) return const [];
  final modes = profileChoices(fields, 'workMode', workModeCodes);
  // Some old postings return an empty array alongside the original scalar.
  final legacy = fields?['workMode']?.toString().trim().toUpperCase();
  if (modes.isEmpty && legacy != null && workModeLabels.containsKey(legacy)) {
    return [legacy];
  }
  return modes.toList();
}

Set<String> toggleWorkMode(Set<String> selected, String code) =>
    toggleWorkChoice(selected, code, workModeCodes);

// A position without mode choices still needs a physical matching area.
bool needsWorkLocation(Iterable<String> modes, {bool applicable = true}) =>
    !applicable || modes.contains('ONSITE') || modes.contains('HYBRID');

String workModeListLabel(Iterable<String> modes) =>
    modes.map(hiringWorkModeLabel).join(', ');

String? workModesLabel(Map? fields) {
  final modes = readWorkModes(fields);
  return modes.isEmpty ? null : workModeListLabel(modes);
}
