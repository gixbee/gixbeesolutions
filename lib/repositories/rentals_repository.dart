import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'auth_repository.dart';
import 'cities_repository.dart';
import 'worker_repository.dart';

final rentalsRepositoryProvider = Provider<RentalsRepository>((ref) {
  return RentalsRepository(ref.watch(dioProvider));
});

/// A null store ID browses nearby stores. A store ID browses its inventory.
final rentalCatalogProvider = AsyncNotifierProvider.autoDispose
    .family<RentalCatalogController, RentalCatalog, String?>(
        RentalCatalogController.new);

class RentalCatalog {
  const RentalCatalog(this.rows, this.page,
      {required this.hasMore, this.loading = false, this.failed = false});

  final List<Map<String, dynamic>> rows;
  final int page;
  final bool hasMore;
  final bool loading;
  final bool failed;
}

class RentalCatalogController extends AsyncNotifier<RentalCatalog> {
  RentalCatalogController(this.storeId);

  final String? storeId;
  static const _size = 30;
  late Future<List<Map<String, dynamic>>> Function(int page) _load;

  @override
  Future<RentalCatalog> build() async {
    final location = ref.watch(selectedLocationProvider);
    final city = ref.watch(currentCityProvider);
    final repo = ref.watch(rentalsRepositoryProvider);
    if (storeId == '' ||
        (storeId == null && location == null && city == null)) {
      return const RentalCatalog([], 1, hasMore: false);
    }
    _load = (page) => storeId == null
        ? repo.getStores(
            lat: location?.lat,
            lng: location?.lng,
            cityId: city?.id,
            page: page,
            limit: _size,
          )
        : repo.getItems(
            lat: location?.lat,
            lng: location?.lng,
            cityId: city?.id,
            businessId: storeId,
            page: page,
            limit: _size,
          );
    final rows = await _load(1);
    return RentalCatalog(rows, 1, hasMore: rows.length == _size);
  }

  Future<void> loadMore() async {
    final old = state.value;
    if (state.isLoading || old == null || old.loading || !old.hasMore) return;
    final pending =
        RentalCatalog(old.rows, old.page, hasMore: true, loading: true);
    state = AsyncData(pending);
    try {
      final rows = await _load(old.page + 1);
      // A location change or refresh may have replaced the first page.
      if (!ref.mounted || state.isLoading || state.value != pending) return;
      final seen = old.rows.map((row) => row['id']).toSet();
      final added = rows.where((row) => seen.add(row['id'])).toList();
      state = AsyncData(RentalCatalog(
        [...old.rows, ...added],
        old.page + 1,
        hasMore: rows.length == _size && added.isNotEmpty,
      ));
    } catch (_) {
      if (!ref.mounted || state.isLoading || state.value != pending) return;
      state = AsyncData(
          RentalCatalog(old.rows, old.page, hasMore: true, failed: true));
    }
  }
}

/// Public rentals catalog — scoped to the customer's GPS / city.
final rentalItemsProvider =
    FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final location = ref.watch(selectedLocationProvider);
  final city = ref.watch(currentCityProvider);
  if (location == null && city == null) return <Map<String, dynamic>>[];
  return ref.watch(rentalsRepositoryProvider).getItems(
        lat: location?.lat,
        lng: location?.lng,
        cityId: city?.id,
      );
});

/// Rentals: customers browse + reserve date ranges; owners list items and
/// confirm/handover/complete reservations. Identity rides the JWT.
class RentalsRepository {
  final Dio _dio;

  RentalsRepository(this._dio);

  List<Map<String, dynamic>> _asList(dynamic data) =>
      (data as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  /// Category and budget counts must include listings beyond the first page.
  Future<List<Map<String, dynamic>>> districtCatalog(
      String districtId, CancelToken cancelToken) async {
    const limit = 100;
    final items = <String, Map<String, dynamic>>{};
    for (var page = 1;; page++) {
      final response = await _dio.get('/rentals/catalog',
          queryParameters: {
            'districtId': districtId,
            'page': page,
            'limit': limit,
          },
          cancelToken: cancelToken);
      final rows = _asList(response.data);
      final before = items.length;
      for (final row in rows) {
        items[row['id'].toString()] = row;
      }
      if (rows.length < limit || items.length == before) break;
    }
    return items.values.toList();
  }

  // ── Catalog / items ─────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> getStores({
    double? lat,
    double? lng,
    String? cityId,
    int page = 1,
    int limit = 100,
  }) async {
    final res = await _dio.get('/rentals/stores', queryParameters: {
      'page': page,
      'limit': limit,
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      if (cityId != null && cityId.isNotEmpty) 'cityId': cityId,
    });
    return _asList(res.data);
  }

  Future<List<Map<String, dynamic>>> getItems({
    double? lat,
    double? lng,
    String? cityId,
    String? businessId,
    int page = 1,
    int limit = 100,
  }) async {
    final res = await _dio.get('/rentals', queryParameters: {
      'page': page,
      'limit': limit,
      if (lat != null) 'lat': lat,
      if (lng != null) 'lng': lng,
      if (cityId != null && cityId.isNotEmpty) 'cityId': cityId,
      if (businessId != null && businessId.isNotEmpty) 'businessId': businessId,
    });
    return _asList(res.data);
  }

  /// Item + `bookedRanges` [{start,end}] so the date picker can block them.
  Future<Map<String, dynamic>> getItemDetail(String id) async {
    final res = await _dio.get('/rentals/$id');
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<Map<String, dynamic>>> getMyItems({String? businessId}) async {
    final res = await _dio.get('/rentals/my-items',
        queryParameters: {if (businessId != null) 'businessId': businessId});
    return _asList(res.data);
  }

  Future<void> createItem({
    required String name,
    required double hourlyRate,
    double? dailyRate,
    int minHoursToRent = 1,
    String? description,
    List<Map<String, String>>? specifications,
    Map<String, dynamic>? rentalTerms,
    int? bufferMinutes,
    bool isAvailable = true,
    String? imageUrl,
    List<String>? imageUrls,
    required String businessId,
    int quantity = 1,
    required String pickupAddress,
    double? pickupLat,
    double? pickupLng,
    bool deliveryAvailable = false,
    double deliveryFee = 0,
    double depositPerUnit = 0,
    double advanceAmount = 0,
    double advancePercent = 0,
    String pickupInstructions = '',
    double lateFeePerHour = 0,
    String condition = 'GOOD',
    String category = 'OTHER',
    String cancellationPolicy = 'FLEXIBLE',
    String? availableFrom,
    String? availableUntil,
    List<int>? availableWeekdays,
    int? slotStartMinute,
    int? slotEndMinute,
  }) async {
    await _dio.post('/rentals', data: {
      'name': name,
      'businessId': businessId,
      'quantity': quantity,
      'pickupAddress': pickupAddress,
      if (pickupLat != null) 'pickupLat': pickupLat,
      if (pickupLng != null) 'pickupLng': pickupLng,
      'deliveryAvailable': deliveryAvailable,
      'deliveryFee': deliveryFee,
      'depositPerUnit': depositPerUnit,
      'advanceAmount': advanceAmount,
      'advancePercent': advancePercent,
      'pickupInstructions': pickupInstructions,
      'lateFeePerHour': lateFeePerHour,
      'condition': condition,
      'category': category,
      'cancellationPolicy': cancellationPolicy,
      if (availableFrom != null) 'availableFrom': availableFrom,
      if (availableUntil != null) 'availableUntil': availableUntil,
      'availableWeekdays': availableWeekdays ?? const [1, 2, 3, 4, 5, 6, 7],
      if (slotStartMinute != null) 'slotStartMinute': slotStartMinute,
      if (slotEndMinute != null) 'slotEndMinute': slotEndMinute,
      'hourlyRate': hourlyRate,
      if (dailyRate != null) 'dailyRate': dailyRate,
      'minHoursToRent': minHoursToRent,
      if (description != null && description.isNotEmpty)
        'description': description,
      if (specifications != null) 'specifications': specifications,
      if (rentalTerms != null) 'rentalTerms': rentalTerms,
      if (bufferMinutes != null) 'bufferMinutes': bufferMinutes,
      'isAvailable': isAvailable,
      if (imageUrl != null) 'imageUrl': imageUrl,
      if (imageUrls != null) 'imageUrls': imageUrls,
    });
  }

  Future<void> updateItem(String id, Map<String, dynamic> data) async {
    await _dio.patch('/rentals/$id', data: data);
  }

  /// Item photo upload (shared /uploads/image endpoint) → stored URL.
  Future<String> uploadImage(List<int> bytes, String filename) async {
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(bytes, filename: filename),
    });
    final response = await _dio.post('/uploads/image', data: form);
    return response.data['url'] as String;
  }

  // ── Reservations ────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> reserve({
    required String itemId,
    required DateTime start,
    required DateTime end,
    int quantity = 1,
    String fulfillment = 'PICKUP',
    String deliveryAddress = '',
    String? pricingMode,
    String? tripType,
    bool nightHalt = false,
    bool licenceConfirmed = false,
  }) async {
    final res = await _dio.post('/rentals/$itemId/reserve', data: {
      if (pricingMode != null) 'pricingMode': pricingMode,
      if (tripType != null) 'tripType': tripType,
      if (nightHalt) 'nightHalt': true,
      if (licenceConfirmed) 'licenceConfirmed': true,
      'startTime': start.toUtc().toIso8601String(),
      'endTime': end.toUtc().toIso8601String(),
      'quantity': quantity,
      'fulfillment': fulfillment,
      'deliveryAddress': deliveryAddress,
    });
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<List<Map<String, dynamic>>> myReservations({int offset = 0}) async {
    final res = await _dio
        .get('/rentals/reservations/my', queryParameters: {'offset': offset});
    return _asList(res.data);
  }

  Future<List<Map<String, dynamic>>> ownerReservations(
      {String? businessId}) async {
    final records = <String, Map<String, dynamic>>{};
    for (var offset = 0;; offset += 100) {
      final res =
          await _dio.get('/rentals/reservations/owner', queryParameters: {
        if (businessId != null) 'businessId': businessId,
        'offset': offset,
      });
      final rows = _asList(res.data);
      final previous = records.length;
      for (final row in rows) {
        records[row['id'].toString()] = row;
      }
      if (rows.length < 100 || previous == records.length) break;
    }
    return records.values.toList();
  }

  Future<Map<String, dynamic>> calendar(String businessId, String month) async {
    final result = await _dio.get<Map<String, dynamic>>('/rentals/calendar',
        queryParameters: {'businessId': businessId, 'month': month});
    return result.data!;
  }

  Future<List<Map<String, dynamic>>> offlineBookings(String businessId) async {
    final result = await _dio.get('/rentals/calendar/offline',
        queryParameters: {'businessId': businessId});
    return _asList(result.data);
  }

  Future<void> addOfflineBooking(Map<String, dynamic> data) async {
    await _dio.post('/rentals/calendar/offline', data: data);
  }

  Future<void> changeCalendar(
      String businessId, String path, Map<String, dynamic> data) async {
    await _dio.patch('/rentals/calendar/$path',
        data: {...data, 'businessId': businessId});
  }

  Future<Map<String, dynamic>> createAdvanceOrder(String reservationId) async {
    final res =
        await _dio.post('/rentals/reservations/$reservationId/advance-order');
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<void> verifyOtp(String reservationId, String kind, String code,
      {Map<String, dynamic>? usage}) async {
    await _dio.post('/rentals/reservations/$reservationId/otp', data: {
      'kind': kind,
      'code': code,
      if (usage != null) 'usage': usage,
      if (usage?['note'] != null) 'note': usage!['note'],
    });
  }

  Future<void> settle(String reservationId,
      {double lateFee = 0, double damageAmount = 0}) async {
    await _dio.post('/rentals/reservations/$reservationId/settle', data: {
      'lateFee': lateFee,
      'damageAmount': damageAmount,
    });
  }

  Future<void> decide(String reservationId, String action,
      {String? note}) async {
    // action: confirm | reject | start | complete | cancel
    try {
      await _dio.patch('/rentals/reservations/$reservationId/$action',
          data: note == null ? null : {'note': note});
    } catch (e) {
      debugPrint('Reservation $action failed: $e');
      rethrow;
    }
  }

  Future<void> acknowledge(String id, String action) async {
    await _dio.patch('/rentals/reservations/$id/ack/$action');
  }
}
