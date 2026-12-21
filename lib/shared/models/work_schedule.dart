const workScheduleLabels = {
  'DAY': 'Day Time Job',
  'SHIFT': 'Shift-Based Job',
  'NIGHT': 'Night Time Job',
};

/// Keep the display order stable, with a single fallback for older records.
Set<String> profileChoices(Map? fields, String key, Iterable<String> allowed) {
  final multiple = fields?['${key}s'];
  final values = multiple is Iterable ? multiple : [fields?[key]];
  final codes =
      values.whereType<String>().map((s) => s.trim().toUpperCase()).toSet();
  return allowed.where(codes.contains).toSet();
}

List<String> readWorkSchedules(Map? fields) =>
    profileChoices(fields, 'workSchedule', workScheduleLabels.keys).toList();

// Keep the primary choice stable for older apps regardless of the order of taps.
Set<String> toggleWorkChoice(
    Set<String> selected, String code, Iterable<String> options) {
  final next = {...selected};
  if (!next.remove(code)) next.add(code);
  return options.where(next.contains).toSet();
}

Set<String> toggleWorkSchedule(Set<String> selected, String code) =>
    toggleWorkChoice(selected, code, workScheduleLabels.keys);
