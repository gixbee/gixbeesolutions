import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/app_data_cache.dart';
import '../shared/models/job_post.dart';
import 'auth_repository.dart';

final matchingRepositoryProvider = Provider<MatchingRepository>((ref) {
  final dio = ref.watch(dioProvider);
  return MatchingRepository(dio);
});

/// Smart Hiring client for `/hiring/match/*` (FRD Find a Job + Hire Employee).
class MatchingRepository {
  Future<Uint8List> downloadResume(String interestId) =>
      _resumeBytes('/hiring/match/interests/$interestId/resume');

  Future<Uint8List> downloadSeekerResume(String resumeId) =>
      _resumeBytes('/hiring/seeker-resumes/${Uri.encodeComponent(resumeId)}');

  Future<Uint8List> _resumeBytes(String path) async {
    final response = await _dio.get<List<int>>(
      path,
      options: Options(responseType: ResponseType.bytes),
    );
    final bytes = response.data!;
    return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  }

  final Dio _dio;

  MatchingRepository(this._dio);

  // ── Candidate: Job Type preferences ────────────────────────────────────

  Future<Map<String, dynamic>> jobMatchingDetails() async {
    final response = await _dio.get('/hiring/match/account-details');
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<Map<String, dynamic>> saveJobMatchingDetails(
      Map<String, dynamic> details) async {
    final response =
        await _dio.put('/hiring/match/account-details', data: details);
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<List<Map<String, dynamic>>> listPreferences() async {
    final res = await _dio.get('/hiring/match/preferences');
    return (res.data as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<Map<String, dynamic>> createPreference(Map<String, dynamic> body) async {
    final res = await _dio.post('/hiring/match/preferences', data: body);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> updatePreference(
    String id,
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.patch('/hiring/match/preferences/$id', data: body);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<void> deletePreference(String id) async {
    await _dio.delete('/hiring/match/preferences/$id');
  }

  Future<Map<String, dynamic>> uploadSeekerResume(
    List<int> bytes,
    String filename,
  ) async {
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: filename),
    });
    final res = await _dio.post('/hiring/seeker-resumes', data: form);
    return Map<String, dynamic>.from(res.data as Map);
  }

  /// Shared employment types + category catalog (V147-02).
  Future<Map<String, dynamic>> catalog() async {
    final res = await _dio.get('/hiring/match/catalog');
    return Map<String, dynamic>.from(res.data as Map);
  }

  // ── Candidate: offers ──────────────────────────────────────────────────

  Future<JobPost> getLiveOffer(String requestId) async {
    final res = await _dio.get('/hiring/match/offers/${Uri.encodeComponent(requestId)}');
    return JobPost.fromJson(Map<String, dynamic>.from(res.data as Map));
  }

  Future<List<Map<String, dynamic>>> listOffers() async {
    final res = await _dio.get('/hiring/match/offers');
    return (res.data as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<Map<String, dynamic>> respondToOffer(
    String requestId, {
    required bool interested,
  }) async {
    final res = await _dio.post(
      '/hiring/match/offers/$requestId/respond',
      data: {'interested': interested},
    );
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<void> setOfferSaved(String requestId, {required bool saved}) async {
    final path = '/hiring/match/offers/$requestId/saved';
    if (saved) {
      await _dio.post(path);
    } else {
      await _dio.delete(path);
    }
  }

  // ── Employer: estimate / pricing / requests ────────────────────────────

  Future<Map<String, dynamic>> estimate({
    String? businessId,
    required String jobType,
    required num salary,
    num? salaryMin,
    num? salaryMax,
    bool salaryNegotiable = false,
    String? employmentType,
    String? location,
    int experienceMin = 0,
    List<String> skills = const [],
    String? sectorId,
    String? positionId,
    List<String> specializationIds = const [],
    List<String> drivingPreferences = const [],
    List<String> skillIds = const [],
    String? qualificationId,
    bool qualificationRequired = false,
    int? minimumMarksBps,
    String? qualificationCourseStatus,
    Map<String, Object?>? hiringTerms,
    String? salaryPeriod,
    String? locationId,
    String? workMode,
    List<String> workModes = const [],
    List<String> languageIds = const [],
  }) async {
    final max = salaryMax ?? salary;
    final res = await _dio.get('/hiring/match/estimate', queryParameters: {
      if (businessId != null && businessId.isNotEmpty) 'businessId': businessId,
      'jobType': jobType,
      'salary': max,
      if (salaryMin != null && salaryMin > 0) 'salaryMin': salaryMin,
      if (salaryMax != null && salaryMax > 0) 'salaryMax': salaryMax,
      if (salaryNegotiable) 'salaryNegotiable': 'true',
      if (employmentType != null && employmentType.isNotEmpty)
        'employmentType': employmentType,
      if (location != null && location.isNotEmpty) 'location': location,
      'experienceMin': experienceMin,
      if (skills.isNotEmpty) 'skills': skills.join(','),
      if (sectorId != null && sectorId.isNotEmpty) 'sectorId': sectorId,
      if (positionId != null && positionId.isNotEmpty) 'positionId': positionId,
      if (specializationIds.isNotEmpty) 'specializationIds': specializationIds.join(','),
      if (drivingPreferences.isNotEmpty)
        'drivingPreferences': drivingPreferences.join(','),
      if (skillIds.isNotEmpty) 'skillIds': skillIds.join(','),
      if (qualificationId != null && qualificationId.isNotEmpty) 'qualificationId': qualificationId,
      if (qualificationRequired) 'qualificationRequired': 'true',
      if (minimumMarksBps != null) 'minimumMarksBps': minimumMarksBps,
      if (qualificationCourseStatus != null) 'qualificationCourseStatus': qualificationCourseStatus,
      if (hiringTerms != null) 'hiringTerms': jsonEncode(hiringTerms),
      if (salaryPeriod != null && salaryPeriod.isNotEmpty) 'salaryPeriod': salaryPeriod,
      if (locationId != null && locationId.isNotEmpty) 'locationId': locationId,
      if (workMode != null && workMode.isNotEmpty) 'workMode': workMode,
      if (workModes.isNotEmpty) 'workModes': workModes.join(','),
      if (languageIds.isNotEmpty) 'languageIds': languageIds.join(','),
    });
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> pricing() async {
    final res = await _dio.get('/hiring/match/pricing');
    return Map<String, dynamic>.from(res.data as Map);
  }

  /// Creates a request when hiring credit covers the fee (or fee is ₹0).
  /// Otherwise returns `{ needsPayment: true, fee, creditApplied, amountDue }`.
  Future<Map<String, dynamic>> createRequest(Map<String, dynamic> body) async {
    final res = await _dio.post('/hiring/match/requests', data: body);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<Map<String, dynamic>>> listRequests({String? businessId}) async {
    final res = await _dio.get('/hiring/match/requests', queryParameters: {if (businessId != null) 'businessId': businessId});
    return (res.data as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<Map<String, dynamic>> getRequestDetail(String id) async {
    final res = await _dio.get('/hiring/match/requests/$id');
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> updateRequestSchedules(
      String id, List<String> schedules) {
    return _updateRequest(id, {'workSchedules': schedules});
  }

  Future<Map<String, dynamic>> updateRequestWorkModes(
      String id, List<String> modes, {String? locationId, String? location}) {
    return _updateRequest(id, {
      if (modes.isNotEmpty) 'workModes': modes,
      if (locationId != null) 'locationId': locationId,
      if (location != null) 'location': location,
    });
  }

  Future<Map<String, dynamic>> _updateRequest(
      String id, Map<String, dynamic> changes) async {
    final res = await _dio.patch('/hiring/match/requests/$id', data: changes);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> applicationProgress(String interestId) async {
    final res = await _dio.get('/hiring/match/interests/$interestId/progress');
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> updateApplication(
      String interestId, String action, Map<String, dynamic> body) async {
    final response = await _dio.post(
        '/hiring/match/interests/$interestId/progress/$action', data: body);
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<List<Map<String, dynamic>>> pendingPayments() async {
    final response = await _dio.get('/payments/pending');
    return (response.data as List).map((v) => Map<String, dynamic>.from(v as Map)).toList();
  }

  Future<String> verifyPayment(String orderId, String paymentId) async {
    final result = await verifyPaymentDetails(orderId, paymentId);
    return '${result['status']}';
  }

  Future<Map<String, dynamic>> verifyPaymentDetails(String orderId, String paymentId) async {
    final response = await _dio.post('/payments/orders/$orderId/verify',
        data: {'paymentId': paymentId});
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<String> paymentStatus(String orderId) async {
    return '${(await paymentStatusDetails(orderId))['status']}';
  }

  Future<Map<String, dynamic>> paymentStatusDetails(String orderId) async {
    final response = await _dio.get('/payments/orders/$orderId');
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<Map<String, dynamic>> setDecision(
    String interestId, {
    required String decision, // SHORTLISTED | SELECTED | REJECTED | HIRED
  }) async {
    final res = await _dio.patch(
      '/hiring/match/interests/$interestId/decision',
      data: {'decision': decision},
    );
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> closeRequest(String requestId) async {
    final res = await _dio.post('/hiring/match/requests/$requestId/close');
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> hiringCreditBalance() async {
    final res = await _dio.get('/hiring/match/credit');
    return Map<String, dynamic>.from(res.data as Map);
  }

  // ── Razorpay order helpers (via payments) ──────────────────────────────

  Future<Map<String, dynamic>> createHiringMatchOrder(
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.post('/payments/hiring-match/order', data: body);
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Map<String, dynamic>> createExtraJobTypeOrder(
    Map<String, dynamic> body,
  ) async {
    final res = await _dio.post('/payments/extra-job-type/order', data: body);
    return Map<String, dynamic>.from(res.data as Map);
  }

  /// Classic employer job posts (for Candidates picker).
  Future<Map<String, dynamic>> hiringCatalogue() async {
    final res = await _dio.get('/hiring/catalogue');
    return Map<String, dynamic>.from(res.data as Map);
  }

  /// Server-side cache invalidation counters (`GET /cache/versions`).
  Future<Map<String, int>> fetchCacheVersions() async {
    final res = await _dio.get('/cache/versions');
    final list = (res.data['versions'] as List?) ?? [];
    final out = <String, int>{};
    for (final row in list) {
      if (row is! Map) continue;
      final domain = row['domain']?.toString();
      final version = row['version'];
      if (domain != null && domain.isNotEmpty && version is num) {
        out[domain] = version.toInt();
      }
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> searchHiringPositions({
    String query = '',
    String? sectorId,
    int limit = 30,
    int offset = 0,
  }) async {
    final res = await _dio.get('/hiring/catalogue/positions', queryParameters: {
      if (query.isNotEmpty) 'q': query,
      if (sectorId != null && sectorId.isNotEmpty) 'sectorId': sectorId,
      'limit': limit,
      if (offset > 0) 'offset': offset,
    });
    return ((res.data['items'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<Map<String, dynamic>> hiringPosition(String id) async {
    final res = await _dio.get('/hiring/catalogue/positions/${Uri.encodeComponent(id)}');
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<Map<String, dynamic>>> searchHiringLocations(
    String query, {
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    final term = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    final length = term.runes.length;
    if (length < 2) return [];
    if (length > 80) {
      throw ArgumentError('Location search query is too long');
    }
    // The ETag covers the normalized query, page and location master version.
    // Revalidate in the search itself instead of awaiting /cache/versions first.
    final cache = AppDataCache.instance;
    final key = '${term.toLowerCase()}:$offset';
    final cached = cache.locationPage(key);
    Future<Response<dynamic>> request() => _dio.get(
          '/hiring/locations/search',
          queryParameters: {'q': term, 'limit': 20, 'offset': offset},
          cancelToken: cancelToken,
          options: Options(
            headers: {if (cached != null) 'If-None-Match': cached.etag},
            validateStatus: (code) =>
                code == 200 || (cached != null && code == 304),
          ),
        );

    late final Response<dynamic> response;
    try {
      response = await request();
    } on DioException catch (error) {
      // Retry a short-lived disconnect or gateway failure once. Never replay
      // a cancelled, rate limited, unauthorized or already timed-out search.
      final transient = error.type == DioExceptionType.connectionError ||
          const {502, 503, 504}.contains(error.response?.statusCode);
      if (!transient || cancelToken?.isCancelled == true ||
          error.response?.headers['retry-after'] != null) {
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (cancelToken?.cancelError case final cancelled?) throw cancelled;
      response = await request();
    }
    if (cancelToken?.cancelError case final cancelled?) throw cancelled;
    if (response.statusCode == 304 && cached != null) return cached.items;
    final body = response.data;
    final rows = body is Map ? body['items'] : null;
    // A malformed page must not be cached as an empty or partial result.
    // Pagination is based on the server row count, before UI filtering.
    if (rows is! List || rows.any((row) => row is! Map<String, dynamic>)) {
      throw const FormatException('Invalid location search response');
    }
    final items = rows.cast<Map<String, dynamic>>();
    cache.putLocationPage(key, items, response.headers.value('etag'));
    return items;
  }

  Future<List<Map<String, dynamic>>> listMyJobPosts({String? businessId}) async {
    final res = await _dio.get('/hiring/my-jobs', queryParameters: {
      if (businessId != null) 'businessId': businessId,
    });
    return (res.data as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }
}
