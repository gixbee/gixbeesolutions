import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'auth_repository.dart';

final talentRepositoryProvider = Provider((ref) {
  final dio = ref.watch(dioProvider);
  return TalentRepository(dio);
});

final talentProfileProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  ref.watch(currentUserProvider.select((user) => user.value?.id));
  return await ref.watch(talentRepositoryProvider).getProfile();
});

class TalentRepository {
  final Dio _dio;

  TalentRepository(this._dio);

  Future<Map<String, dynamic>> getProfile() async {
    final response = await _dio.get('/talent/profile');
    return response.data;
  }

  Future<Map<String, dynamic>> updateProfile(Map<String, dynamic> data) async {
    final response = await _dio.post('/talent/profile', data: data);
    return response.data;
  }

  Future<Map<String, dynamic>> getProRegistration() async {
    final response = await _dio.get('/talent/pro-registration');
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<String> submitProRegistration(Map<String, dynamic> application) async {
    final response =
        await _dio.post('/talent/pro-registration', data: application);
    final status = response.data['professionalStatus'];
    if (status != 'VERIFIED' && status != 'PENDING' && status != 'REJECTED') {
      throw const FormatException('Missing submission confirmation');
    }
    return status as String;
  }

  Future<String?> updateProJobRate(
      String id, String? revision, int hourlyRate) async {
    final response = await _dio.patch(
      '/talent/pro-registration/jobs/${Uri.encodeComponent(id)}/rate',
      data: {'revision': revision, 'hourlyRate': hourlyRate},
    );
    final data = response.data;
    if (data is! Map ||
        data['id'] != id ||
        data['status'] != 'APPROVED' ||
        data['hourlyRate'] != hourlyRate ||
        (revision != null && data['revision'] is! String)) {
      throw const FormatException('Missing rate update confirmation');
    }
    return data['revision'] as String?;
  }

  Future<void> resubmitProJob(
      String id, String revision, Map<String, dynamic> job) async {
    final response = await _dio.post(
      '/talent/pro-registration/jobs/${Uri.encodeComponent(id)}/resubmit',
      data: {...job, 'revision': revision},
    );
    if (response.data['professionalStatus'] == null) {
      throw const FormatException('Missing resubmission confirmation');
    }
  }

  // Evidence stays private. Only the opaque document IDs are sent on submit.
  Future<String> uploadProDocument(List<int> bytes, String filename) async {
    final response = await _dio.post('/talent/pro-documents',
        data: FormData.fromMap({
          'file': MultipartFile.fromBytes(bytes, filename: filename),
        }),
        options: Options(sendTimeout: const Duration(seconds: 60)));
    return response.data['id'] as String;
  }

  /// "Later" bookmark in the job-alerts feed (v126 Find a Job). Toggles the
  /// job id in the profile's savedJobIds; backend returns the updated list.
  Future<void> toggleSavedJob(String jobId) async {
    await _dio.post('/talent/saved-jobs/toggle', data: {'jobId': jobId});
  }

  /// Uploads image bytes to the backend and returns the stored URL
  /// (e.g. "/uploads/1234.jpg"). Uses MultipartFile.fromBytes so it works
  /// identically on web and mobile (fromFile is not supported on web).
  Future<String> uploadImage(List<int> bytes, String filename) async {
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: filename),
    });
    final response = await _dio.post('/uploads/image', data: form);
    return response.data['url'] as String;
  }

  Future<Map<String, dynamic>> uploadResume(
      List<int> bytes, String filename) async {
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: filename),
    });
    final response = await _dio.post('/uploads/resume', data: form);
    return Map<String, dynamic>.from(response.data as Map);
  }
}
