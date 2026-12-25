const qualificationCourseStatuses = {
  'PURSUING': 'Currently Studying',
  'FINAL_YEAR': 'Final Year / Awaiting Results',
  'COMPLETED': 'Completed',
};

bool usesLatestYearMarks(String? courseStatus) =>
    courseStatus == 'PURSUING' || courseStatus == 'FINAL_YEAR';

const qualificationMarksHelp = 'Enter 0–100 with up to two decimal places.';

int? parseQualificationMarks(String value) {
  final text = value.trim();
  if (!RegExp(r'^\d{1,3}(\.\d{1,2})?$').hasMatch(text)) return null;
  final parts = text.split('.');
  final whole = int.parse(parts.first);
  final fraction =
      parts.length == 2 ? int.parse(parts.last.padRight(2, '0')) : 0;
  final marks = whole * 100 + fraction;
  return marks <= 10000 ? marks : null;
}

String formatQualificationMarks(int marks) {
  final fraction = marks % 100;
  if (fraction == 0) return '${marks ~/ 100}';
  return '${marks ~/ 100}.${fraction.toString().padLeft(2, '0').replaceFirst(RegExp(r'0$'), '')}';
}
