import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'auth_repository.dart'; // To get dioProvider

final profileRepositoryProvider = Provider((ref) {
  final dio = ref.watch(dioProvider);
  return ProfileRepository(dio);
});

final userStatsProvider = FutureProvider<Map<String, int>>((ref) async {
  final repo = ref.read(profileRepositoryProvider);
  // Issue #20: Use real user ID from auth provider instead of placeholder
  final user = await ref.watch(currentUserProvider.future);
  if (user == null) return {'bookings': 0, 'reviews': 0, 'saved': 0};
  
  return repo.getUserStats(user.id);
});

class ProfileRepository {
  final Dio _dio;

  ProfileRepository(this._dio);

  Future<Map<String, int>> getUserStats(String userId) async {
    try {
      final response = await _dio.get('/admin-user-list/$userId/stats');
      final data = response.data as Map<String, dynamic>;
      
      return {
        'bookings': data['bookingsCount'] ?? 0,
        'reviews': data['reviewsCount'] ?? 0,
        'saved': data['savedCount'] ?? 0,
      };
    } catch (e) {
      // Return default values on failure
      return {'bookings': 0, 'reviews': 0, 'saved': 0};
    }
  }

  Future<void> updateProfile({
    required String userId,
    required Map<String, dynamic> data,
  }) async {
    try {
      await _dio.patch('/admin-user-list/$userId', data: data);
    } catch (e) {
      debugPrint('Error updating profile: $e');
      rethrow;
    }
  }

  /// Uploads an image to the shared `/uploads/image` endpoint and returns the
  /// relative URL (e.g. `/uploads/123.jpg`). Mirrors
  /// `TalentRepository.uploadImage` — same endpoint, no new dependency
  /// (FormData/MultipartFile come from the already-imported dio package).
  Future<String> uploadImage(List<int> bytes, String filename) async {
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: filename),
    });
    final response = await _dio.post('/uploads/image', data: form);
    return response.data['url'] as String;
  }
}
