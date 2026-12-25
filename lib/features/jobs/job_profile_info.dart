import 'package:intl/intl.dart';

import '../business/hiring_location_pay.dart';
import 'driving_preferences.dart';
import 'hiring_catalog.dart';
import 'qualification_marks.dart';

/// Both profile screens read the same snapshot. Keep the original map for
/// editing so display labels never replace saved catalogue IDs.
class JobProfileInfo {
  JobProfileInfo(this.profile, this.catalog, {required this.ready});

  final Map<String, dynamic> profile;
  final HiringCatalog catalog;
  final bool ready;

  static final _amount = NumberFormat.decimalPattern('en_IN');
  static const scheduleNames = {
    'DAY': 'Day Time',
    'SHIFT': 'Shift-Based',
    'NIGHT': 'Night Time',
  };

  static String _text(Object? value) => value is String ? value.trim() : '';

  static List<String> _labels(Object? values) {
    if (values is! List) return const [];
    final labels = <String, String>{};
    for (final value in values) {
      final label = _text(value is Map ? value['label'] : value);
      if (label.isNotEmpty) {
        labels.putIfAbsent(label.toLowerCase(), () => label);
      }
    }
    return labels.values.toList();
  }

  late final Map details = profile['seekerDetails'] as Map? ?? const {};
  late final String role = _text(profile['positionLabel']).isNotEmpty
      ? _text(profile['positionLabel'])
      : _text(profile['jobType']);
  String get sector => _text(profile['sectorLabel'] ?? profile['sector']);
  String get customName {
    final name = _text(details['profileName']);
    if (name == role ||
        name == profile['jobType'] ||
        name.startsWith('$role · ') ||
        name.startsWith('${profile['jobType']} · ')) {
      return '';
    }
    return name;
  }

  late final List<String> locations = _locations();
  List<String> _locations() {
    final places = _labels(details['locations']);
    if (places.isNotEmpty) return places;
    final fallback = workLocationLabel(profile['preferredLocation'],
        applicable: workModeApplicable(profile));
    if (fallback.toLowerCase() == 'remote' && modes.contains('REMOTE')) {
      return const [];
    }
    return [if (fallback.isNotEmpty) fallback];
  }

  late final modes = candidateWorkModes(profile);
  late final schedules =
      profileChoices(details, 'workSchedule', scheduleNames.keys);
  String get travel {
    if (modes.length == 1 && modes.contains('REMOTE')) return '';
    final km = num.tryParse('${details['travelRadiusKm']}');
    if (km != null && km > 0) return 'Within $km km';
    return locations.isEmpty ? '' : 'Default matching area';
  }

  String get employment {
    final code = _text(profile['employmentType']);
    return switch (code.toUpperCase()) {
      'GIG' => 'Gig',
      'FULL_TIME' => 'Full Time',
      'PART_TIME' => 'Part Time',
      'INTERNSHIP' => 'Intern',
      _ => catalog.labelForCode(code),
    };
  }

  bool get unpaid => details['internshipPay'] == 'UNPAID';
  String get pay {
    if (unpaid) return 'Unpaid internship';
    final amount = num.tryParse('${profile['expectedSalary']}');
    if (amount == null || !amount.isFinite || amount <= 0) return '';
    final code = _text(profile['expectedSalaryPeriod']).toUpperCase();
    final period = switch (code) {
      '' => 'month',
      'YEARLY' => 'year',
      _ => hiringSalaryUnitLabel(code),
    };
    return '₹${_amount.format(amount)} per $period';
  }

  String get joining {
    final notice = _text(profile['noticePeriod']);
    if (notice == 'IMMEDIATE') return 'Immediately';
    if (notice.startsWith('DAYS_')) return 'Within ${notice.substring(5)} days';
    if (notice == 'CUSTOM_DATE') {
      final date = DateTime.tryParse(
          _text(details['availableOn'] ?? profile['availableOn']));
      if (date != null) return DateFormat('d MMM yyyy').format(date);
    }
    return '';
  }

  String get qualification =>
      _text(profile['qualificationLabel'] ?? profile['qualification']);
  String? get courseStatus => profile['employmentType'] == 'INTERN'
      ? qualificationCourseStatuses[details['qualificationCourseStatus']]
      : null;

  String get marks {
    final bps = int.tryParse('${details['qualificationMarksBps']}');
    if (bps == null || bps < 0 || bps > 10000) return '';
    return '${formatQualificationMarks(bps)}%';
  }

  String get experience {
    final years = num.tryParse('${profile['experienceYears']}');
    if (years == null || years < 0) return '';
    return '$years ${years == 1 ? "Year" : "Years"}';
  }

  late final specializations =
      _labels(profile['specializationLabels'] ?? profile['specializations']);
  late final List<String> skills = _skills();
  List<String> _skills() {
    final labels = _labels(profile['skillLabels']);
    final ids = profile['skillIds'];
    // Old free-text profiles can have no master IDs or only a partial mapping.
    if (labels.isNotEmpty && ids is List && labels.length == ids.length) {
      return labels;
    }
    return _labels([...labels, ..._labels(profile['skills'])]);
  }

  String get driving => profile['drivingPreferencesEnabled'] == true
      ? drivingPreferencesLabel(
          readDrivingPreferences(profile['drivingPreferences']))
      : '';

  bool get isPro => profile['requiresCareerPlan'] == true;
  bool get isPaid => profile['isPaid'] == true;
  String? get expiry =>
      profile[isPro ? 'careerPlanUntil' : 'paidUntil']?.toString();
  late final bool expired = (isPro || (isPaid && expiry != null)) &&
      DateTime.tryParse(expiry ?? '')?.isAfter(DateTime.now()) != true;
  bool get active => ready && !expired && profile['matchingPaused'] != true;
  String get status => active
      ? 'Active'
      : expired
          ? 'Expired'
          : 'Paused';
}
