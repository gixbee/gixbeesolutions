import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../shared/models/business.dart';
import '../shared/models/business_subscription.dart';
import '../shared/models/service_subscription.dart';
import '../shared/models/shop_subscription.dart';
import 'auth_repository.dart';

final businessRepositoryProvider = Provider<BusinessRepository>((ref) {
  final dio = ref.watch(dioProvider);
  return BusinessRepository(dio);
});

/// Shared by the dashboard and ownership updates received outside it.
final myBusinessesProvider =
    FutureProvider.autoDispose<List<Business>>((ref) async {
  return ref.watch(businessRepositoryProvider).getBusinessDashboard();
});

/// Employer tools remain available without granting listing management.
final hiringBusinessesProvider =
    FutureProvider.autoDispose<List<Business>>((ref) {
  return ref.watch(businessRepositoryProvider).getHiringBusinesses();
});

final myOperatorAccessProvider =
    FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) {
  return ref.watch(businessRepositoryProvider).listOperators();
});

/// Owner-side roster, distinct from the current user's own invitations.
final businessOperatorsProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, businessId) {
  return ref
      .watch(businessRepositoryProvider)
      .listOperators(businessId: businessId);
});

final serviceSubscriptionProvider = FutureProvider.autoDispose
    .family<ServiceSubscription, String>((ref, id) async {
  Timer? timer;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  final result = await ref.watch(businessRepositoryProvider).serviceSubscription(id);
  final expiry = result.expiresAt;
  if (!disposed && result.status == 'ACTIVE' && expiry != null) {
    final left = expiry.difference(DateTime.now());
    // A 30-day delay exceeds the web timer's signed 32-bit millisecond limit.
    if (left > Duration.zero) {
      const maximum = Duration(days: 24);
      timer = Timer(left > maximum ? maximum : left, ref.invalidateSelf);
    }
  }
  return result;
});

final shopSubscriptionProvider = FutureProvider.autoDispose
    .family<ShopSubscription, String>((ref, id) async {
  Timer? timer;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  final result = await ref.watch(businessRepositoryProvider).shopSubscription(id);
  // Reload on plan expiry and the Indian calendar-day quota boundary.
  final now = DateTime.now().toUtc();
  const india = Duration(hours: 5, minutes: 30);
  final local = now.add(india);
  var next = DateTime.utc(local.year, local.month, local.day + 1).subtract(india);
  final expiry = result.expiresAt;
  if (expiry != null && expiry.isAfter(now) && expiry.isBefore(next)) {
    next = expiry;
  }
  if (!disposed) timer = Timer(next.difference(now), ref.invalidateSelf);
  return result;
});

/// Open calendars listen for a scoped change. Resume and reconnect invalidate
/// all watched calendars to recover missed changes.
final serviceCalendarRevisionProvider =
    Provider.autoDispose.family<Object, String>((ref, id) => Object());

/// Reconcile both sides of an invitation or ownership transfer. Only watched
/// lists reload, and the API remains the source of role and access information.
void invalidateBusinessAccess(WidgetRef ref, {String? businessId}) {
  if (businessId == null) {
    ref.invalidate(serviceCalendarRevisionProvider);
  } else {
    ref.invalidate(serviceCalendarRevisionProvider(businessId));
  }
  ref.invalidate(myBusinessesProvider);
  ref.invalidate(myOperatorAccessProvider);
  ref.invalidate(businessOperatorsProvider);
  ref.invalidate(shopSubscriptionProvider);
  ref.invalidate(serviceSubscriptionProvider);
}

class BusinessRepository {
  final Dio _dio;

  BusinessRepository(this._dio);

  Future<List<Map<String, dynamic>>> deletedBusinesses() async {
    final response = await _dio.get('/businesses/deleted');
    return List<Map<String, dynamic>>.from(response.data as List);
  }

  Future<void> archiveBusiness(String id) async {
    await _dio.post('/businesses/$id/archive');
  }

  Future<void> restoreBusiness(String id) async {
    await _dio.post('/businesses/$id/restore');
  }

  Future<Business> updateBusiness(String id, Map<String, dynamic> data) async {
    if (data.containsKey('hiringProfile') &&
        HiringEmployerKind.fromProfile(data['hiringProfile'])?.enabled != true) {
      throw StateError('Only direct employers can resubmit a hiring profile.');
    }
    final response = await _dio.patch('/businesses/$id', data: data);
    return Business.fromJson(response.data);
  }

  Future<Business> registerBusiness(Business business) async {
    if (business.type == 'HIRING' && !business.hiringEnabled) {
      throw StateError('Only direct employers can register for hiring.');
    }
    final res = await _dio.post('/businesses', data: business.toJson());
    return Business.fromJson(res.data);
  }

  Future<Map<String, dynamic>> discoverShops({
    String? businessId,
    String? districtId,
    String? locationId,
    String? cityId,
    bool hasPin = false,
  }) async {
    final result =
        await _dio.get('/businesses/shop-discovery', queryParameters: {
      if (businessId != null) 'businessId': businessId,
      if (districtId != null)
        'districtId': districtId
      else if (locationId != null)
        'locationId': locationId
      else if (cityId != null)
        'cityId': cityId
      else if (hasPin)
        'hasPin': true,
    });
    return Map<String, dynamic>.from(result.data as Map);
  }

  Future<List<Map<String, dynamic>>> shopDirectory(String category) async {
    final res = await _dio.get('/businesses/shop-directory',
        queryParameters: {'category': category});
    return (res.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> shopOffers({String? category, String? offerId}) async {
    final res = await _dio.get('/businesses/shop-offers',
        queryParameters: {
          if (category != null) 'category': category,
          if (offerId != null) 'offerId': offerId,
        });
    return (res.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> myShopOffers(String businessId) async {
    final res = await _dio.get('/businesses/$businessId/offers');
    return (res.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<ShopSubscription> shopSubscription(String id) async {
    final response = await _dio.get('/businesses/$id/subscription');
    return ShopSubscription.fromJson(response.data as Map);
  }

  Future<void> saveShopGallery(String id, List<String> photos) async {
    await _dio.patch('/businesses/$id/shop-gallery', data: {'photos': photos});
  }

  Future<ServiceSubscription> serviceSubscription(String id) async {
    final response = await _dio.get('/businesses/$id/service-subscription');
    return ServiceSubscription.fromJson(response.data as Map);
  }

  Future<Map<String, dynamic>> createShopOrder(
      String id, ShopPlan plan, String? grantId) =>
      createSubscriptionOrder(id, plan, grantId);

  Future<Map<String, dynamic>> createSubscriptionOrder(
      String id, BusinessPlan plan, String? grantId) async {
    final category = plan is ServicePlan ? 'service' : 'shop';
    final response = await _dio.post('/payments/$category-subscription/order', data: {
      'businessId': id,
      'planCode': plan.code,
      'grantId': grantId,
      'amountPaise': plan.amountPaise,
    });
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<List<Map<String, dynamic>>> shopOperatorSummary(String id) async {
    final response = await _dio.get('/businesses/$id/operator-summary');
    return List<Map<String, dynamic>>.from(response.data as List);
  }

  Future<void> endShopOffer(String id, String offerId) async {
    await _dio.post('/businesses/$id/offers/$offerId/end');
  }

  Future<void> cancelShopCoupon(String id, String claimId, {required String reason}) async {
    await _dio.post('/businesses/$id/offer-claims/$claimId/cancel', data: {'reason': reason});
  }

  Future<int> shopCoinBalance() async =>
      ((await _dio.get('/businesses/shop-coins')).data['balance'] as num).toInt();

  Future<Map<String, dynamic>> createShopCoinOrder() async {
    final response = await _dio.post('/payments/shop-coins/order');
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<Map<String, dynamic>> claimShopOffer(String offerId) async {
    final res = await _dio.post('/businesses/shop-offers/$offerId/claim', data: {'acceptCoins': 2});
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<Map<String, dynamic>>> shopOfferClaims({String? businessId}) async {
    final path = businessId == null
        ? '/businesses/shop-offer-claims'
        : '/businesses/$businessId/offer-claims';
    final res = await _dio.get(path);
    return (res.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<void> redeemShopOffer(String businessId, String claimId) async {
    await _dio.post('/businesses/$businessId/offer-claims/$claimId/redeem');
  }

  Future<void> saveShopOffer(String id, Map<String, dynamic> data) async {
    await _dio.post('/businesses/$id/shop-offers', data: data);
  }

  Future<void> updateShopOffer(String id, String offerId, Map<String, dynamic> data) async {
    await _dio.patch('/businesses/$id/shop-offers/$offerId', data: data);
  }

  Future<Map<String, dynamic>> shopProfile(String id) async {
    final response = await _dio.get('/businesses/$id/shop-profile');
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<Map<String, dynamic>> updateShopProfile(String id, Map<String, dynamic> fields) async {
    final response = await _dio.patch('/businesses/$id/shop-profile', data: fields);
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<void> setShopOperatorEnabled(String id, String userId, bool enabled) async {
    await _dio.patch('/businesses/$id/operators/$userId/access', data: {'enabled': enabled});
  }

  Future<void> createShopOffer(
      String businessId, Map<String, dynamic> body) async {
    await _dio.post('/businesses/$businessId/offers', data: body);
  }

  Future<void> sendShopEnquiry(Map<String, dynamic> body) async {
    await _dio.post('/businesses/shop-enquiries', data: body);
  }

  Future<List<Map<String, dynamic>>> shopEnquiries(String businessId) async {
    final res = await _dio.get('/businesses/$businessId/enquiries');
    return (res.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Business>> getMyBusinesses() async {
    final res = await _dio.get('/businesses/my');
    return (res.data as List).map((json) => Business.fromJson(json)).toList();
  }

  Future<List<Business>> getHiringBusinesses() async {
    final res = await _dio.get('/hiring/businesses');
    return (res.data as List).map((json) => Business.fromJson(json)).toList();
  }

  Future<List<Business>> getBusinessDashboard() async {
    final response = await _dio.get('/businesses/my',
        queryParameters: {'includePendingActions': true});
    return (response.data as List).map((json) => Business.fromJson(json)).toList();
  }

  Future<void> inviteOperator(String businessId, String phone, String role) async {
    await _dio.post('/businesses/$businessId/operators', data: {'phone': phone, 'role': role});
  }

  Future<List<Map<String, dynamic>>> listOperators({String? businessId}) async {
    final path = businessId == null
        ? '/businesses/my-operator-access'
        : '/businesses/$businessId/operators';
    final res = await _dio.get(path);
    return (res.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<void> updateOperatorRole(
      String businessId, String userId, String role) async {
    await _dio.patch('/businesses/$businessId/operators/$userId',
        data: {'role': role});
  }

  Future<void> removeOperator(String businessId, String userId) async {
    await _dio.delete('/businesses/$businessId/operators/$userId');
  }

  Future<Map<String, dynamic>> operatorSchedule(String businessId) async {
    final response = await _dio.get('/businesses/$businessId/operator-schedule');
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<void> respondToOperatorInvite(String businessId, {required bool accept}) async {
    await _dio.patch('/businesses/$businessId/operator-invitation', data: {'accept': accept});
  }

  Future<String> redeemAsOperator(String businessId, String code) async {
    final res = await _dio.post('/businesses/$businessId/operator-redemptions', data: {'code': code});
    return res.data['offerTitle'] as String;
  }

  /// Compatibility adapter. The server writes an interval, not the day column.
  Future<void> addOfflineDay(String businessId, DateTime date) async {
    await _dio.post('/businesses/$businessId/calendar/offline', data: {'date': date.toIso8601String()});
  }

  Future<void> removeOfflineDay(String businessId, DateTime date) async {
    await _dio.delete(
      '/businesses/$businessId/calendar/offline',
      queryParameters: {'date': date.toIso8601String()},
    );
  }

  /// Uploads document/image bytes to the backend and returns the stored URL
  /// (e.g. "/uploads/1234.jpg"). Uses MultipartFile.fromBytes so it works
  /// identically on web and mobile (fromFile is not supported on web).
  /// Hits the existing disk-storage endpoint used by talent uploads.
  Future<String> uploadImage(List<int> bytes, String filename) async {
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: filename),
    });
    final response = await _dio.post('/uploads/image', data: form);
    return response.data['url'] as String;
  }

  Future<String> uploadVerificationDocument(List<int> bytes, String filename) async {
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: filename),
    });
    final response = await _dio.post('/business-verification-uploads', data: form);
    return response.data['url'] as String;
  }

  /// Name/phone lookup so an operator can be picked by a human-readable query
  /// instead of pasting a raw user id (P106 operator picker). Hits the backend
  /// `GET /admin-user-list/search` (lean projection: id/name/phone/role/photo).
  /// An empty/whitespace query short-circuits to [] with no network call,
  /// matching the backend's own short-circuit. Errors bubble to the caller.
  Future<List<UserLookupResult>> searchUsers(String query,
      {int limit = 20}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final res = await _dio.get('/admin-user-list/search',
        queryParameters: {'q': q, 'limit': limit});
    return (res.data as List)
        .map((j) => UserLookupResult.fromJson(j as Map<String, dynamic>))
        .toList();
  }
}

/// Lean user-lookup result for the operator picker (P106). Mirrors the backend
/// `GET /admin-user-list/search` projection — no wallet/fcmToken/flags.
class UserLookupResult {
  final String id;
  final String name;
  final String? phoneNumber;
  final String? role;
  final String? profileImageUrl;

  const UserLookupResult({
    required this.id,
    required this.name,
    this.phoneNumber,
    this.role,
    this.profileImageUrl,
  });

  factory UserLookupResult.fromJson(Map<String, dynamic> json) =>
      UserLookupResult(
        id: json['id'] as String,
        name: (json['name'] ?? '') as String,
        phoneNumber: json['phoneNumber'] as String?,
        role: json['role'] as String?,
        profileImageUrl: json['profileImageUrl'] as String?,
      );
}
