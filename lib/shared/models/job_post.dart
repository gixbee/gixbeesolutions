import 'work_mode.dart';
import 'work_schedule.dart';

class JobPost {
  final String id;
  final String title;
  final String description;
  final List<String> requiredSkills;
  final double? salaryMin;
  final double? salaryMax;
  final String jobType;
  final String experience;
  final double? experienceMin;
  final String location;
  final bool isActive;
  final bool isSaved;
  final String employerId;
  final String? employerName;
  final DateTime? createdAt;
  final int? matchScore;
  final List<String> matchReasons;
  final List<String> matchWarnings;
  final double? distanceKm;
  final bool distanceExact;
  final bool? businessVerified;
  final String? businessName;
  final String? businessLogoUrl;
  final String? businessCategory;
  final String? businessDescription;
  final String? businessLocation;
  final String? matchedProfileId;

  /// Present only for a Smart Hiring invitation. Its id is the interest id.
  final String? requestId;
  final String? matchedProfileName;
  final String? matchedPosition;
  final DateTime? expiresAt;
  final int openings;
  final bool isWorkModeApplicable;
  final List<String> publishedWorkModes;
  // Legacy matching assumes Onsite. Never present this fallback as a
  // requirement selected by the employer.
  List<String> get workModes =>
      isWorkModeApplicable && publishedWorkModes.isEmpty
          ? const ['ONSITE']
          : publishedWorkModes;
  String? get workMode => workModes.firstOrNull;
  final List<String> workSchedules;
  String? get workSchedule => workSchedules.firstOrNull;
  final String salaryPeriod;
  final double? lat;
  final double? lng;
  final String? sectorId;
  final String? positionId;
  final List<String> drivingPreferences;
  final String? qualificationId;
  final String? qualificationLabel;
  final bool qualificationRequired;
  final int? minimumMarksBps;
  final String? qualificationCourseStatus;
  final List<String> specializationLabels;
  final String typeLabel;
  final bool? salaryNegotiable;
  final String? internshipPay;
  final String? joiningDate;
  final List<String> skillIds;
  final String? locationId;
  final String? addressText;

  JobPost({
    required this.id,
    required this.title,
    required this.description,
    required this.requiredSkills,
    this.salaryMin,
    this.salaryMax,
    required this.jobType,
    required this.experience,
    this.experienceMin,
    required this.location,
    required this.isActive,
    this.isSaved = false,
    required this.employerId,
    this.employerName,
    this.createdAt,
    this.matchScore,
    this.matchReasons = const [],
    this.matchWarnings = const [],
    this.distanceKm,
    this.distanceExact = false,
    this.businessVerified,
    this.businessName,
    this.businessLogoUrl,
    this.businessCategory,
    this.businessDescription,
    this.businessLocation,
    this.matchedProfileId,
    this.requestId,
    this.matchedProfileName,
    this.matchedPosition,
    this.expiresAt,
    this.openings = 0,
    this.isWorkModeApplicable = true,
    String workMode = '',
    List<String>? workModes,
    String? workSchedule,
    List<String>? workSchedules,
    this.salaryPeriod = '',
    this.lat,
    this.lng,
    this.sectorId,
    this.positionId,
    this.drivingPreferences = const [],
    this.qualificationId,
    this.qualificationLabel,
    this.qualificationRequired = false,
    this.minimumMarksBps,
    this.qualificationCourseStatus,
    this.specializationLabels = const [],
    this.typeLabel = 'Type',
    this.salaryNegotiable,
    this.internshipPay,
    this.joiningDate,
    this.skillIds = const [],
    this.locationId,
    this.addressText,
  })  : publishedWorkModes = isWorkModeApplicable
            ? readWorkModes({'workModes': workModes, 'workMode': workMode})
            : const [],
        workSchedules = readWorkSchedules({
          'workSchedules': workSchedules,
          'workSchedule': workSchedule,
        });

  factory JobPost.fromJson(Map<String, dynamic> json) {
    // Older recommendation responses used zero for a missing pay bound.
    final min = _num(json['salaryMin']);
    final max = _num(json['salaryMax']);
    // The detail endpoint nests matching fields, while feed items are flat.
    final match = json['match'];
    dynamic field(String key) =>
        json[key] ?? (match is Map ? match[key] : null);
    final openings = _num(field('openings'))?.toInt();
    final schedules = field('workSchedules');
    final modes = field('workModes');
    final applicable =
        (field('isWorkModeApplicable') ?? field('is_work_mode_applicable')) !=
            false;
    return JobPost(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      requiredSkills: _stringList(json['requiredSkills']).toSet().toList(),
      sectorId: json['sectorId']?.toString(),
      positionId: json['positionId']?.toString(),
      drivingPreferences: _stringList(json['drivingPreferences']),
      qualificationId: json['qualificationId']?.toString(),
      qualificationLabel: json['qualificationLabel']?.toString(),
      qualificationRequired: json['qualificationRequired'] == true,
      minimumMarksBps: _num(json['minimumMarksBps'])?.toInt(),
      qualificationCourseStatus: json['qualificationCourseStatus'] as String?,
      specializationLabels: _stringList(json['specializationLabels']),
      typeLabel: json['typeLabel'] as String? ?? 'Type',
      salaryNegotiable: json['salaryNegotiable'] as bool?,
      internshipPay: json['internshipPay'] as String?,
      joiningDate: json['joiningDate'] as String?,
      skillIds: _stringList(json['skillIds']),
      salaryMin: min != null && min > 0 ? min : null,
      salaryMax: max != null && max > 0 ? max : null,
      jobType: json['jobType']?.toString().trim() ?? '',
      experience: json['experience']?.toString().trim() ?? '',
      experienceMin: _num(json['experienceMin']),
      location: workLocationLabel(json['location'], applicable: applicable),
      isActive: json['isActive'] ?? true,
      isSaved: field('isSaved') == true,
      employerId: json['employer']?['id'] ?? json['employerId'] ?? '',
      employerName: json['employer']?['fullName'] ??
          json['employer']?['name'] ??
          json['businessName'],
      createdAt:
          json['createdAt'] != null ? DateTime.parse(json['createdAt']) : null,
      expiresAt: DateTime.tryParse(field('expiresAt')?.toString() ?? ''),
      openings: openings ?? 0,
      matchScore: _num(field('matchScore'))?.toInt(),
      matchReasons: _stringList(field('reasons')),
      matchWarnings: _stringList(field('warnings')),
      matchedProfileId: field('matchedProfileId'),
      requestId: json['requestId'] as String?,
      matchedProfileName: field('matchedProfileName'),
      matchedPosition: field('matchedPosition'),
      distanceKm: _num(field('distanceKm')),
      distanceExact: field('distanceExact') == true,
      businessVerified: json['businessVerified'] as bool?,
      businessName: json['businessName'] as String?,
      businessLogoUrl: json['businessLogoUrl'] as String?,
      businessCategory: json['businessCategory'] as String?,
      businessDescription: json['businessDescription'] as String?,
      businessLocation: json['businessLocation'] as String?,
      isWorkModeApplicable: applicable,
      workMode: field('workMode')?.toString() ?? '',
      workModes: modes is List ? modes.whereType<String>().toList() : null,
      locationId: json['locationId']?.toString(),
      addressText: json['addressText']?.toString(),
      workSchedule: field('workSchedule')?.toString(),
      workSchedules:
          schedules is List ? schedules.whereType<String>().toList() : null,
      salaryPeriod: json['salaryPeriod']?.toString().trim() ?? '',
      lat: (json['lat'] as num?)?.toDouble(),
      lng: (json['lng'] as num?)?.toDouble(),
    );
  }

  /// A single amount entered in Post a Job is stored as the lower bound.
  String? get payLabel {
    final low = salaryMin?.toInt();
    final high = salaryMax?.toInt();
    if (low == null || low <= 0) {
      return high != null && high > 0 ? 'Up to ₹$high' : null;
    }
    return high != null && high > low ? '₹$low–₹$high' : '₹$low';
  }

  static List<String> _stringList(dynamic raw) {
    if (raw is List) {
      return raw
          .whereType<String>()
          .map((e) => e.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return raw
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return const [];
  }

  static double? _num(dynamic raw) {
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw);
    return null;
  }

  Map<String, dynamic> toJson() {
    return {
      'title': title,
      'openings': openings,
      'description': description,
      'requiredSkills': requiredSkills,
      'salaryMin': salaryMin,
      'salaryMax': salaryMax,
      'jobType': jobType,
      'experience': experience,
      'location': location,
      if (isWorkModeApplicable) ...{
        'workMode': workMode,
        'workModes': workModes,
      },
      if (workSchedules.isNotEmpty) ...{
        'workSchedules': workSchedules,
        'workSchedule': workSchedule,
      },
      'salaryPeriod': salaryPeriod,
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      if (sectorId != null && sectorId!.isNotEmpty) 'sectorId': sectorId,
      if (positionId != null && positionId!.isNotEmpty)
        'positionId': positionId,
      if (drivingPreferences.isNotEmpty)
        'drivingPreferences': drivingPreferences,
      if (qualificationId != null && qualificationId!.isNotEmpty) ...{
        'qualificationId': qualificationId,
        'qualificationRequired': qualificationRequired,
      },
      if (skillIds.isNotEmpty) 'skillIds': skillIds,
      if (locationId != null && locationId!.isNotEmpty)
        'locationId': locationId,
      if (addressText != null && addressText!.isNotEmpty)
        'addressText': addressText,
    };
  }
}

class CandidateMatch {
  final String candidateId;
  final String name;
  final List<String> skills;
  final List<String> roles;
  final double experienceYears;
  final double? expectedSalary;
  final String expectedSalaryPeriod;
  final String availability;
  final double? distanceKm;
  final int? matchScore;
  final List<String> reasons;
  final List<String> warnings;

  const CandidateMatch({
    required this.candidateId,
    required this.name,
    this.skills = const [],
    this.roles = const [],
    this.experienceYears = 0,
    this.expectedSalary,
    this.expectedSalaryPeriod = '',
    this.availability = '',
    this.distanceKm,
    this.matchScore,
    this.reasons = const [],
    this.warnings = const [],
  });

  factory CandidateMatch.fromJson(Map<String, dynamic> json) {
    return CandidateMatch(
      candidateId: json['candidateId']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Candidate',
      skills: JobPost._stringList(json['skills']),
      roles: JobPost._stringList(json['roles']),
      experienceYears: (json['experienceYears'] as num?)?.toDouble() ?? 0,
      expectedSalary: (json['expectedSalary'] as num?)?.toDouble(),
      expectedSalaryPeriod:
          json['expectedSalaryPeriod']?.toString().trim().toUpperCase() ?? '',
      availability: json['availability']?.toString() ?? '',
      distanceKm: (json['distanceKm'] as num?)?.toDouble(),
      matchScore: (json['matchScore'] as num?)?.toInt(),
      reasons: JobPost._stringList(json['reasons']),
      warnings: JobPost._stringList(json['warnings']),
    );
  }
}

enum ApplicationStatus {
  applied('Applied'),
  interview('Interview'),
  selected('Hired'),
  rejected('Not Selected'),
  withdrawn('Withdrawn'),
  noShow('No-show');

  const ApplicationStatus(this.label);
  final String label;

  static ApplicationStatus fromCode(String? code) =>
      switch (code?.toUpperCase()) {
        'INTERVIEW' => interview,
        'SELECTED' => selected,
        'REJECTED' => rejected,
        'WITHDRAWN' => withdrawn,
        'NO_SHOW' => noShow,
        _ => applied,
      };
}

/// The specific profile shared with the employer for this application.
class SharedJobProfile {
  final String id;
  final String name;
  final String position;
  final List<String> skills;
  final List<String> preferredLocations;
  final double? experienceYears;
  final String? employmentType;
  final double? expectedSalary;
  final String? expectedSalaryPeriod;
  final String? noticePeriod;
  final DateTime? availableOn;

  SharedJobProfile.fromJson(Map<String, dynamic> json)
      : id = json['id'] ?? '',
        name = json['name'] ?? '',
        position = json['position'] ?? '',
        skills = JobPost._stringList(json['skills']),
        preferredLocations = JobPost._stringList(json['preferredLocations']),
        experienceYears = JobPost._num(json['experienceYears']),
        employmentType = json['employmentType'],
        expectedSalary = JobPost._num(json['expectedSalary']),
        expectedSalaryPeriod = json['expectedSalaryPeriod'],
        noticePeriod = json['noticePeriod'],
        availableOn = DateTime.tryParse(json['availableOn']?.toString() ?? '');
}

/// Candidate-facing summary only. Keep the original employer workflow intact.
enum CandidateApplicationStatus {
  underReview('Under Review'),
  shortlisted('Shortlisted'),
  rejected('Rejected');

  const CandidateApplicationStatus(this.label);
  final String label;

  // Older APIs only supply a board status or a detailed hiring stage.
  static CandidateApplicationStatus fromCode(String code) =>
      switch (code.toUpperCase().replaceAll(' ', '_')) {
        'REJECTED' || 'NOT_SELECTED' || 'NO_SHOW' => rejected,
        'SHORTLISTED' ||
        'INTERVIEW' ||
        'SELECTED' ||
        'OFFERED' ||
        'OFFER_DECLINED' ||
        'ACCEPTED' ||
        'JOINED' ||
        'HIRED' =>
          shortlisted,
        final stage when stage.startsWith('INTERVIEW_') => shortlisted,
        _ => underReview,
      };
}

class JobApplication {
  final String id;
  final JobPost jobPost;
  final String applicantId;
  final String? applicantName;
  final String? applicantPhone;
  final SharedJobProfile? sharedProfile;
  final String? coverLetter;
  final String? resumeUrl;
  final ApplicationStatus status;

  final CandidateApplicationStatus candidateStatus;
  final bool canChat;
  final String? jobChatId;
  final bool contactRequested;
  final bool contactShared;
  final DateTime? contactSharedAt;
  final int? revision;
  final DateTime? createdAt;

  JobApplication({
    required this.id,
    required this.jobPost,
    required this.applicantId,
    this.applicantName,
    this.applicantPhone,
    this.sharedProfile,
    this.coverLetter,
    this.resumeUrl,
    required this.status,
    CandidateApplicationStatus? candidateStatus,
    this.canChat = false,
    this.jobChatId,
    this.contactRequested = false,
    this.contactShared = false,
    this.contactSharedAt,
    this.revision,
    this.createdAt,
  }) : candidateStatus = candidateStatus ??
            switch (status) {
              ApplicationStatus.rejected ||
              ApplicationStatus.noShow =>
                CandidateApplicationStatus.rejected,
              ApplicationStatus.interview ||
              ApplicationStatus.selected =>
                CandidateApplicationStatus.shortlisted,
              _ => CandidateApplicationStatus.underReview,
            };

  // Only the server can confirm a share. A request, application or status
  // change timestamp is never a substitute for the time consent was saved.
  static DateTime? _sharedAt(Map<String, dynamic> data) {
    if (data['contactShared'] != true ||
        data['contactRequested'] == true ||
        data['contactDeclined'] == true) {
      return null;
    }
    return DateTime.tryParse(data['contactSharedAt']?.toString() ?? '');
  }

  JobApplication? confirmContactShare(Map<String, dynamic> result) {
    final at = _sharedAt(result);
    if (at == null ||
        !contactRequested ||
        contactShared ||
        result['interestId'] != id ||
        jobPost.employerId.isEmpty ||
        result['employerId'] != jobPost.employerId ||
        revision == null ||
        result['revision'] != revision! + 1) {
      return null;
    }
    return JobApplication(
      id: id,
      jobPost: jobPost,
      applicantId: applicantId,
      applicantName: applicantName,
      applicantPhone: applicantPhone,
      sharedProfile: sharedProfile,
      coverLetter: coverLetter,
      resumeUrl: resumeUrl,
      status: status,
      candidateStatus: candidateStatus,
      canChat: canChat,
      jobChatId: jobChatId,
      contactShared: true,
      contactSharedAt: at,
      revision: revision! + 1,
      createdAt: createdAt,
    );
  }

  factory JobApplication.fromJson(Map<String, dynamic> json) {
    final status = ApplicationStatus.fromCode(json['status']);
    final name = json['applicant']?['fullName']?.toString().trim() ?? '';
    final shared = json['sharedProfile'];
    final canContact =
        json['contactShared'] == true && status != ApplicationStatus.withdrawn;
    final phone = json['applicant']?['phoneNumber']
            ?.toString()
            .replaceAll(RegExp(r'[\s()-]'), '') ??
        '';
    return JobApplication(
      id: json['id'],
      jobPost: JobPost.fromJson(json['jobPost'] is Map
          ? Map<String, dynamic>.from(json['jobPost'] as Map)
          : const {}),
      applicantId: json['applicant']?['id'] ?? '',
      applicantName: name.isEmpty ? null : name,
      applicantPhone: canContact && RegExp(r'^\+?[0-9]{7,15}$').hasMatch(phone)
          ? phone
          : null,
      sharedProfile: shared is Map
          ? SharedJobProfile.fromJson(Map<String, dynamic>.from(shared))
          : null,
      coverLetter: json['coverLetter'],
      resumeUrl: shared == null || canContact ? json['resumeUrl'] : null,
      status: status,
      candidateStatus: CandidateApplicationStatus.fromCode(
        json['candidateStatus'] ??
            json['pipelineStage'] ??
            json['status'] ??
            '',
      ),
      canChat: json['canChat'] == true,
      jobChatId: json['jobChatId']?.toString(),
      contactRequested: json['contactRequested'] == true,
      contactShared: canContact,
      contactSharedAt: canContact ? _sharedAt(json) : null,
      revision: (json['revision'] as num?)?.toInt(),
      createdAt:
          json['createdAt'] != null ? DateTime.parse(json['createdAt']) : null,
    );
  }
}
