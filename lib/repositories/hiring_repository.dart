import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../shared/models/job_post.dart';
import '../shared/models/talent_profile.dart';
import 'auth_repository.dart';

final hiringRepositoryProvider = Provider<HiringRepository>((ref) {
  final dio = ref.watch(dioProvider);
  return HiringRepository(dio);
});

class JobProfileFilter {
  final String id;
  final String name;
  final int count;
  final bool active;

  const JobProfileFilter({
    required this.id,
    required this.name,
    required this.count,
    this.active = true,
  });

  factory JobProfileFilter.fromJson(Map<String, dynamic> json) =>
      JobProfileFilter(
        id: json['id'] as String,
        name: json['name'] as String,
        count: (json['count'] as num?)?.toInt() ?? 0,
        active: json['active'] as bool? ?? true,
      );
}

class MatchedJobsPage {
  final List<JobPost> items;
  final int total;
  final int page;
  final List<JobProfileFilter> profiles;
  final int allTotal;

  const MatchedJobsPage({
    required this.items,
    required this.total,
    required this.page,
    this.profiles = const [],
    int? allTotal,
  }) : allTotal = allTotal ?? total;
}

class HiringRepository {
  final Dio _dio;

  HiringRepository(this._dio);

  // Employer methods
  Future<void> postJob(JobPost jobData, {String? businessId}) async {
    final data = jobData.toJson();
    if (businessId != null) data['businessId'] = businessId;
    await _dio.post('/hiring/jobs', data: data);
  }

  Future<void> closeJob(String jobId) async {
    await _dio.patch('/hiring/jobs/$jobId');
  }

  Future<JobPost> updateJobSchedules(String jobId, List<String> schedules) async {
    final res = await _dio.patch('/hiring/jobs/$jobId/schedules',
        data: {'workSchedules': schedules});
    return JobPost.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  Future<JobPost> updateJobWorkModes(String jobId, List<String> modes,
      {String? locationId, String? location}) async {
    final res = await _dio.patch('/hiring/jobs/$jobId/work-modes', data: {
      if (modes.isNotEmpty) 'workModes': modes,
      if (locationId != null) 'locationId': locationId,
      if (location != null) 'location': location,
    });
    return JobPost.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  Future<JobPost> getJob(String jobId) async {
    final res = await _dio.get('/hiring/jobs/$jobId');
    return JobPost.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  Future<MatchedJobsPage> getMatchedJobsPage({
    int page = 1,
    int limit = 20,
    String? profileId,
    bool savedOnly = false,
    String? workSchedule,
    Iterable<String> workSchedules = const [],
    String? category,
    String? sort,
    int? payMin,
    int? payMax,
    String? experience,
  }) async {
    final res = await _dio.get('/hiring/jobs/matched', queryParameters: {
      'page': page,
      'limit': limit,
      'profilesOnly': true,
      'includeOffers': true,
      if (savedOnly) 'savedOnly': true,
      if (profileId != null && profileId.isNotEmpty) 'profileId': profileId,
      if (workSchedules.isNotEmpty)
        'workSchedules': workSchedules.join(',')
      else if (workSchedule != null)
        'workSchedule': workSchedule,
      if (category != null) 'category': category,
      if (sort != null) 'sort': sort,
      if (payMin != null) 'payMin': payMin,
      if (payMax != null) 'payMax': payMax,
      if (experience != null) 'experience': experience,
    });
    final data = res.data;
    final items = _jobList(data);
    final metadata = data is Map ? data : const {};
    final profiles = metadata['profiles'];
    return MatchedJobsPage(
      items: items,
      total: (metadata['total'] as num?)?.toInt() ?? items.length,
      page: (metadata['page'] as num?)?.toInt() ?? page,
      allTotal: (metadata['allTotal'] as num?)?.toInt(),
      profiles: profiles is List
          ? profiles
              .whereType<Map<String, dynamic>>()
              .map(JobProfileFilter.fromJson)
              .toList()
          : const [],
    );
  }

  Future<List<JobApplication>> getApplicationsForJob(String jobId) async {
    return _allApplications('/hiring/jobs/$jobId/applications');
  }

  Future<void> updateApplicationStatus(
      String applicationId, ApplicationStatus status) async {
    await _dio.patch('/hiring/applications/$applicationId/status', data: {
      'status': status.name.toUpperCase(),
    });
  }

  // Talent methods
  Future<void> applyToJob(String jobId,
      {String? coverLetter, String? resumeUrl}) async {
    await _dio.post('/hiring/jobs/$jobId/apply', data: {
      'coverLetter': coverLetter,
      if (resumeUrl != null) 'resumeUrl': resumeUrl,
    });
  }

  Future<void> withdrawApplication(String applicationId) async {
    await _dio.post('/hiring/applications/$applicationId/withdraw');
  }

  Future<List<JobApplication>> getMyApplications() async {
    return _allApplications('/hiring/my-applications');
  }

  Future<List<JobApplication>> _allApplications(String path) async {
    const pageSize = 100;
    final applications = <String, JobApplication>{};
    for (var page = 1;; page++) {
      final res = await _dio.get(path, queryParameters: {
        'page': page,
        'limit': pageSize,
      });
      final rows = res.data as List;
      var added = 0;
      for (final row in rows) {
        final application =
            JobApplication.fromJson(Map<String, dynamic>.from(row as Map));
        if (!applications.containsKey(application.id)) added++;
        applications[application.id] = application;
      }
      if (rows.length < pageSize || added == 0) break;
    }
    return applications.values.toList();
  }

  // Talent Profile endpoints
  Future<void> saveTalentProfile(TalentProfile profile) async {
    await _dio.post('/talent/profile', data: profile.toJson());
  }

  Future<TalentProfile> getTalentProfile() async {
    final res = await _dio.get('/talent/profile');
    return TalentProfile.fromJson(res.data);
  }

  Future<List<JobPost>> getMatchingJobs() async {
    return (await getMatchedJobsPage()).items;
  }

  Future<List<JobPost>> getMyJobs({String? businessId}) async {
    final res = await _dio.get('/hiring/my-jobs', queryParameters: {
      if (businessId != null) 'businessId': businessId,
    });
    return _jobList(res.data);
  }

  Future<List<CandidateMatch>> recommendedCandidates(String jobId) async {
    final res = await _dio.get('/hiring/jobs/$jobId/matches');
    final data = res.data;
    final raw = data is Map ? data['items'] : data;
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((json) => CandidateMatch.fromJson(Map<String, dynamic>.from(json)))
        .toList();
  }

  Future<({String? applicationId, String status})> expressInterest(
    String jobId, {
    String? profileId,
    bool shareContact = false,
    String? resumeUrl,
  }) async {
    final res = await _dio.post('/hiring/jobs/$jobId/interest', data: {
      if (profileId != null && profileId.isNotEmpty) 'profileId': profileId,
      'shareContact': shareContact,
      if (shareContact && resumeUrl != null && resumeUrl.isNotEmpty)
        'resumeUrl': resumeUrl,
    });
    final data = res.data;
    return (
      applicationId: data is Map ? data['id']?.toString() : null,
      status: data is Map ? data['status']?.toString() ?? 'APPLIED' : 'APPLIED',
    );
  }

  Future<void> notInterested(String jobId, String? reason) async {
    await _dio.post('/hiring/jobs/$jobId/not-interested', data: {
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    });
  }

  Future<void> inviteCandidate(String jobId, String candidateId) async {
    await _dio.post('/hiring/jobs/$jobId/matches/$candidateId/invite');
  }

  List<JobPost> _jobList(dynamic data) {
    final raw = data is List ? data : (data is Map ? data['items'] : null);
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((json) => JobPost.fromJson(Map<String, dynamic>.from(json)))
        .toList();
  }
}
