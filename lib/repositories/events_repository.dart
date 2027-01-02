import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'auth_repository.dart';

const eventServices = <String, String>{
  'HALL': 'Hall',
  'CATERING': 'Catering',
  'DECORATION': 'Decor',
  'PHOTOGRAPHY': 'Photography',
  'DJ': 'Music / DJ',
  'MAKEUP': 'Makeup',
  'MEHENDI': 'Mehendi',
  'INVITATIONS': 'Invitations',
};

final eventsRepositoryProvider = Provider<EventsRepository>(
  (ref) => EventsRepository(ref.watch(dioProvider)),
);

class EventsRepository {
  EventsRepository(this._dio);
  final Dio _dio;

  Future<List<Map<String, dynamic>>> makeupStudios({
    required String cityId,
    required String day,
    String? vendorId,
    String? category,
    String? gender,
    List<String> events = const [],
    List<String> serviceIds = const [],
    int minPrice = 0,
    int? maxPrice,
    int? limit,
    int? offset,
  }) async {
    final response = await _dio.get('/events/catalogues', queryParameters: {
      'serviceType': 'MAKEUP',
      'cityId': cityId,
      'day': day,
      if (vendorId != null)
        'vendorId': vendorId
      else ...{
        'choice': serviceIds.isEmpty ? 'PACKAGE' : 'ITEM',
        'gender': gender,
        if (serviceIds.isNotEmpty) 'serviceIds': serviceIds.join(','),
        if (serviceIds.isEmpty) 'packageCategory': category,
        if (events.isNotEmpty) 'events': events.join(','),
        if (minPrice > 0) 'minPrice': minPrice,
        if (maxPrice != null) 'maxPrice': maxPrice,
        if (limit != null) 'limit': limit,
        if (offset != null) 'offset': offset,
      },
    });
    return List<Map<String, dynamic>>.from(response.data as List);
  }

  Future<void> reviewMakeup(String quoteId, int stars, String text) async {
    await _dio.post('/events/quotes/$quoteId/makeup-review',
        data: {'stars': stars, 'text': text});
  }

  Future<List<Map<String, dynamic>>> makeupRequests(String businessId) async {
    final response = await _dio.get('/events/vendor/makeup/$businessId/requests');
    return List<Map<String, dynamic>>.from(response.data as List);
  }

  Future<void> declineMakeupRequest(String businessId, String planId) async {
    await _dio.post('/events/vendor/makeup/$businessId/requests/$planId/decline');
  }

  Future<List<Map<String, dynamic>>> plans({String? businessId}) =>
      _plans(businessId, studio: false);

  Future<List<Map<String, dynamic>>> studioPlans(String businessId) =>
      _plans(businessId, studio: true);

  Future<List<Map<String, dynamic>>> _plans(String? businessId,
      {required bool studio}) async {
    final response = await _dio.get(
      businessId == null ? '/events' : '/events/vendor/inbox',
      queryParameters: businessId == null
          ? null
          : {'businessId': businessId, if (studio) 'studio': true},
    );
    return (response.data as List)
        .map((v) => Map<String, dynamic>.from(v as Map))
        .toList();
  }

  Future<Map<String, dynamic>> detail(String id) async =>
      Map<String, dynamic>.from((await _dio.get('/events/$id')).data as Map);

  Future<Map<String, dynamic>?> photographyDiscussion(String businessId) async {
    final response = await _dio.get('/events/photography/discussion/$businessId');
    return response.data == null
        ? null
        : Map<String, dynamic>.from(response.data as Map);
  }

  Future<Map<String, dynamic>> create(Map<String, dynamic> data) async =>
      Map<String, dynamic>.from(
          (await _dio.post('/events', data: data)).data as Map);

  Future<List<Map<String, dynamic>>> discover(
    String service,
    String cityId, {
    String? day,
    String? vendorId,
    String? packageCategory,
    String? choice,
    int? minPrice,
    int? maxPrice,
    int? limit,
    int? offset,
  }) async {
    if (service == 'HALL') return discoverHalls(cityId: cityId, day: day);
    final response = await _dio.get(
      '/events/catalogues',
      queryParameters: {
        'cityId': cityId,
        if (day != null) 'day': day,
        'serviceType': service,
        if (vendorId != null) 'vendorId': vendorId,
        if (packageCategory != null) 'packageCategory': packageCategory,
        if (choice != null) 'choice': choice,
        if (minPrice != null) 'minPrice': minPrice,
        if (maxPrice != null) 'maxPrice': maxPrice,
        if (limit != null) 'limit': limit,
        if (offset != null) 'offset': offset,
      },
    );
    return (response.data as List)
        .map((value) => Map<String, dynamic>.from(value as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> discoverHalls({
    String? day,
    String? cityId,
    String? districtId,
  }) async {
    final response = await _dio.get('/halls/discover', queryParameters: {
      if (cityId != null) 'cityId': cityId,
      if (districtId != null) 'districtId': districtId,
      if (day != null) 'day': day,
    });
    return (response.data as List)
        .map((value) => Map<String, dynamic>.from(value as Map))
        .toList();
  }

  Future<Map<String, dynamic>> hallDetails(String hallId, String day) async {
    final response = await _dio
        .get('/halls/$hallId/customer', queryParameters: {'day': day});
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<List<Map<String, dynamic>>> savedHalls() async {
    final response = await _dio.get('/halls/saved');
    return (response.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<void> setHallSaved(String hallId, {required bool saved}) async {
    final path = '/halls/$hallId/saved';
    if (saved) {
      await _dio.put(path);
    } else {
      await _dio.delete(path);
    }
  }

  /// Active Indian states and districts from the hiring location master.
  Future<Map<String, dynamic>> serviceGeography() async {
    final response = await _dio.get('/hiring/locations/geography');
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<Map<String, dynamic>> catalogue(
      String businessId, String service) async {
    final response = await _dio.get('/events/catalogues/$businessId/$service');
    return Map<String, dynamic>.from(response.data as Map);
  }

  /// Each session occupies its own calendar interval. The studio view also
  /// returns private booking details, history and temporarily reserved times.
  Future<List<Map<String, dynamic>>> studioCalendar(String businessId) async {
    final response = await _dio.get(
      '/events/vendor/calendar/$businessId/overview',
      queryParameters: {'service': 'PHOTOGRAPHY', 'studio': true},
    );
    return (response.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> saveStudioBooking(
    String businessId,
    Map<String, dynamic> data, {
    String? id,
  }) async {
    final path = '/events/vendor/calendar/$businessId/photography';
    final response = id == null
        ? await _dio.post(path, data: data)
        : await _dio.put('$path/$id', data: data);
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<void> studioBookingAction(
      String businessId, String id, Map<String, dynamic> data) async {
    await _dio.post('/events/vendor/calendar/$businessId/photography/$id/action',
        data: data);
  }

  Future<void> setStudioBlock(String businessId, Map<String, dynamic> data) async {
    await _dio.post('/events/vendor/calendar/$businessId/photography/block',
        data: data);
  }

  Future<void> declineStudioRequest(String businessId, String planId) async {
    await _dio.post('/events/vendor/photography/$businessId/requests/$planId/decline');
  }

  /// Confirmed photography bookings plus manually entered outside shoots.
  /// Server-side owner authorization is required for this endpoint.
  Future<List<Map<String, dynamic>>> photographyCalendar(
          String businessId) =>
      vendorCalendarOverview(businessId);

  /// Confirmed quotes are filtered by the selected service. Outside bookings
  /// stay on the shared calendar for photography, catering and decoration.
  Future<List<Map<String, dynamic>>> vendorCalendarOverview(
      String businessId, {String service = 'PHOTOGRAPHY'}) async {
    final response = await _dio.get(
      '/events/vendor/calendar/$businessId/overview',
      queryParameters:
          service == 'PHOTOGRAPHY' ? null : {'service': service},
    );
    return (response.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> makeupCalendar(String businessId, String month) async {
    final response = await _dio.get('/events/vendor/calendar/$businessId/makeup',
        queryParameters: {'month': month});
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<void> saveMakeupDay(String businessId, String date, String status, String note) async {
    await _dio.put('/events/vendor/calendar/$businessId/makeup',
        data: {'date': date, 'status': status, 'note': note});
  }

  Future<void> saveMakeupBooking(String businessId, Map<String, dynamic> booking,
      {String? entryId}) async {
    final path = '/events/vendor/calendar/$businessId/makeup';
    if (entryId == null) {
      await _dio.post(path, data: booking);
    } else {
      await _dio.put('$path/$entryId', data: booking);
    }
  }

  Future<List<Map<String, dynamic>>> vendorCalendar(String businessId) async {
    final response = await _dio.get('/events/vendor/calendar/$businessId');
    return (response.data as List)
        .map((entry) => Map<String, dynamic>.from(entry as Map))
        .toList();
  }

  Future<void> addCalendarBooking(
      String businessId, String title, DateTime start, DateTime end) async {
    await _dio.post('/events/vendor/calendar/$businessId', data: {
      'title': title,
      'startAt': start.toUtc().toIso8601String(),
      'endAt': end.toUtc().toIso8601String(),
    });
  }

  Future<void> updateCalendarBooking(
      String businessId, String id, String title,
      DateTime start, DateTime end) async {
    await _dio.put('/events/vendor/calendar/$businessId/$id', data: {
      'title': title,
      'startAt': start.toUtc().toIso8601String(),
      'endAt': end.toUtc().toIso8601String(),
    });
  }

  Future<void> cancelCalendarBooking(String businessId, String id) async {
    await _dio.delete('/events/vendor/calendar/$businessId/$id');
  }

  Future<List<Map<String, dynamic>>> calendarBookingHistory(String businessId, String id) async {
    final response = await _dio.get('/events/vendor/calendar/$businessId/$id/history');
    return (response.data as List)
        .map((entry) => Map<String, dynamic>.from(entry as Map))
        .toList();
  }

  /// Marks or clears one civil day on the vendor interval calendar.
  /// The server stores an IST midnight-to-midnight row titled Unavailable.
  Future<void> setUnavailable(String businessId, DateTime date,
      {required bool blocked}) async {
    final key =
        '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    if (blocked) {
      await _dio.post('/events/vendor/calendar/$businessId/unavailable',
          data: {'date': key});
    } else {
      await _dio.delete('/events/vendor/calendar/$businessId/unavailable',
          queryParameters: {'date': key});
    }
  }

  Future<Map<String, dynamic>> saveCatalogue(
    String businessId,
    String service,
    int revision,
    Map<String, dynamic> catalogue,
  ) async {
    final response = await _dio.put('/events/catalogues/$businessId/$service',
        data: {'revision': revision, 'catalogue': catalogue});
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<void> offer(String id, Map<String, dynamic> data) async {
    await _dio.post('/events/$id/quotes', data: data);
  }

  Future<void> action(String quoteId, String action,
      [Map<String, dynamic> data = const {}]) async {
    await _dio.post('/events/quotes/$quoteId/$action', data: data);
  }

  Future<List<Map<String, dynamic>>> quoteMilestones(String quoteId) async {
    final response = await _dio.get('/events/quotes/$quoteId/milestones');
    return (response.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<List<Map<String, dynamic>>> createQuoteMilestones(
      String quoteId, List<Map<String, dynamic>> milestones) async {
    final response = await _dio.post(
      '/events/quotes/$quoteId/milestones',
      data: {'milestones': milestones},
    );
    return (response.data as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> acknowledgeQuoteMilestone(
      String quoteId, String milestoneId) async {
    final response = await _dio.post(
      '/events/quotes/$quoteId/milestones/$milestoneId/ack',
      data: const {},
    );
    return Map<String, dynamic>.from(response.data as Map);
  }

  /// Private, authenticated photography delivery history (no public /uploads URL).
  Future<List<Map<String, dynamic>>> deliveryVersions(
      String quoteId, String milestoneId) async {
    final res = await _dio.get('/events/quotes/$quoteId/deliveries/$milestoneId');
    return (res.data as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> uploadDelivery(
      String quoteId, String milestoneId, String name,
      Uint8List content, String note) async {
    final res = await _dio.post(
      '/events/quotes/$quoteId/deliveries/$milestoneId',
      data: FormData.fromMap({
        'file': MultipartFile.fromBytes(content, filename: name),
        'note': note,
      }),
    );
    return Map<String, dynamic>.from(res.data as Map);
  }

  Future<Uint8List> downloadDelivery(String quoteId, String fileId) async {
    final response = await _dio.get<List<int>>(
      '/events/quotes/$quoteId/deliveries/file/$fileId',
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(response.data ?? const <int>[]);
  }

  Future<void> reviewDelivery(String quoteId, String milestoneId,
      String decision, String feedback) async {
    await _dio.post('/events/quotes/$quoteId/deliveries/$milestoneId/review',
      data: {'decision': decision, 'feedback': feedback});
  }

  Future<List<Map<String, dynamic>>> paymentReports(
      String quoteId, String milestoneId) async {
    final res = await _dio.get('/events/quotes/$quoteId/payments/$milestoneId');
    return (res.data as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<List<Map<String, dynamic>>> paymentEvidence(
      String quoteId, String milestoneId) async {
    final res = await _dio.get(
      '/events/quotes/$quoteId/payments/$milestoneId/evidence');
    return (res.data as List)
        .map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> uploadPaymentEvidence(String quoteId, String milestoneId,
      String fileName, Uint8List content) async {
    await _dio.post('/events/quotes/$quoteId/payments/$milestoneId/evidence',
      data: FormData.fromMap({
        'file': MultipartFile.fromBytes(content, filename: fileName),
      }));
  }

  Future<Uint8List> downloadPaymentEvidence(String quoteId, String fileId) async {
    final response = await _dio.get<List<int>>(
      '/events/quotes/$quoteId/payments/evidence/$fileId',
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(response.data ?? const <int>[]);
  }

  Future<void> reportDirectPayment(String quoteId, String milestoneId,
      {required String method, required String reference,
       required String note}) async {
    await _dio.post('/events/quotes/$quoteId/payments/$milestoneId',
      data: {'method': method, 'reference': reference, 'note': note});
  }

  Future<void> reviewDirectPayment(String quoteId, String milestoneId,
      String decision, String note) async {
    await _dio.post('/events/quotes/$quoteId/payments/$milestoneId/review',
      data: {'decision': decision, 'note': note});
  }

  Future<List<Map<String, dynamic>>> quoteDisputes(String quoteId) async {
    final res = await _dio.get('/events/quotes/$quoteId/disputes');
    return (res.data as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<void> openQuoteDispute(String quoteId, String milestoneId,
      String reason) async {
    await _dio.post('/events/quotes/$quoteId/disputes',
      data: {'milestoneId': milestoneId, 'reason': reason});
  }

  Future<void> disputeMessage(String quoteId, String disputeId,
      String message) async {
    await _dio.post('/events/quotes/$quoteId/disputes/$disputeId/message',
      data: {'message': message});
  }

  Future<void> resolveQuoteDispute(String quoteId, String disputeId,
      String resolution, String note) async {
    await _dio.post('/events/quotes/$quoteId/disputes/$disputeId/resolve',
      data: {'resolution': resolution, 'note': note});
  }

  Future<void> cancel(String id) async {
    await _dio.post('/events/$id/cancel');
  }
}

String eventError(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map) {
      final message = data['message'] ?? data['error'];
      if (message is String) return message;
    }
  }
  return 'Unable to save or load this event. Please try again.';
}

String eventDate(dynamic value) {
  final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (date == null) return 'Date unavailable';
  return '${date.day}/${date.month}/${date.year} '
      '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

String eventGuests(dynamic count) => count == 1 ? '1 guest' : '$count guests';

String eventMoney(dynamic value) =>
    '₹${(num.tryParse(value?.toString() ?? '') ?? 0).toStringAsFixed(2)}';
