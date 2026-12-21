import 'work_schedule.dart' show profileChoices, toggleWorkChoice;

const workModeLabels = {
  'ONSITE': 'Onsite',
  'HYBRID': 'Hybrid',
  'REMOTE': 'Remote',
};

Iterable<String> get workModeCodes => workModeLabels.keys;
String hiringWorkModeLabel(String code) => workModeLabels[code] ?? code;

/// A legacy profile can carry a resolved preference outside seekerDetails.
/// Never replace a profile's own selection with another profile's default.
Set<String> candidateWorkModes(Map profile) {
  final details = profile['seekerDetails'] as Map?;
  for (final source in [details, profile]) {
    if (source?['workModes'] is List || source?['workMode'] != null) {
      return profileChoices(source, 'workMode', workModeCodes);
    }
  }
  return {};
}

List<String> readWorkModes(Map? fields) {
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

bool needsWorkLocation(Iterable<String> modes) =>
    modes.contains('ONSITE') || modes.contains('HYBRID');

String workModeListLabel(Iterable<String> modes) =>
    modes.map(hiringWorkModeLabel).join(', ');

String? workModesLabel(Map? fields) {
  final modes = readWorkModes(fields);
  return modes.isEmpty ? null : workModeListLabel(modes);
}
