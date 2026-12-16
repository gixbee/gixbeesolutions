import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_repository.dart';

final businessTransferRepositoryProvider =
    Provider((ref) => BusinessTransferRepository(ref.watch(dioProvider)));

typedef TransferPage = ({
  List<BusinessTransfer> items,
  bool hasMore,
  bool canStart,
});

enum TransferAction { verify, resend, accept, decline, cancel, complete }

class BusinessTransfer {
  BusinessTransfer.fromJson(Map<String, dynamic> json)
      : id = json['id'] as String,
        businessName = json['businessName'] as String,
        businessType = json['businessType'] as String,
        status = json['status'] as String,
        outgoing = switch (json['direction']) {
          'OUTGOING' => true,
          'INCOMING' => false,
          _ => throw const FormatException('Invalid transfer direction'),
        },
        counterparty = _participant(json),
        canComplete = json['canComplete'] == true,
        updatedAt = _time(json['updatedAt']),
        expiresAt = _time(json['expiresAt']),
        holdUntil = _time(json['holdUntil']),
        otpExpiresAt = _time(json['otpExpiresAt']),
        resendAvailableAt = _time(json['resendAvailableAt']);

  final String id, businessName, businessType, status, counterparty;
  final bool outgoing, canComplete;
  final DateTime? updatedAt,
      expiresAt,
      holdUntil,
      otpExpiresAt,
      resendAvailableAt;

  bool get active =>
      const {'PENDING_OTP', 'PENDING_ACCEPTANCE', 'HOLD'}.contains(status);

  static DateTime? _time(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toLocal() : null;

  static String _participant(Map<String, dynamic> json) {
    final name = (json['counterpartyName'] as String?)?.trim() ?? '';
    final digits =
        (json['phoneHint'] as String? ?? '').replaceAll(RegExp(r'\D'), '');
    return [
      name.isEmpty ? 'Gixbee user' : name,
      if (digits.length >= 4) '•••• ${digits.substring(digits.length - 4)}',
    ].join('  ');
  }
}

class BusinessTransferRepository {
  BusinessTransferRepository(this._dio);
  final Dio _dio;
  static const _path = '/businesses/ownership-transfers';
  static const pageSize = 20;

  Future<TransferPage> list({String? businessId, required int offset}) async {
    final response = await _dio.get<Map<String, dynamic>>(
      _path,
      queryParameters: {
        'offset': offset,
        if (businessId != null) 'businessId': businessId,
      },
    );
    final data = response.data!;
    return (
      items: (data['items'] as List)
          .cast<Map<String, dynamic>>()
          .map(BusinessTransfer.fromJson)
          .toList(),
      hasMore: data['hasMore'] == true,
      canStart: data['canStart'] == true,
    );
  }

  Future<void> start(String businessId, String phone) async {
    await _dio.post('/businesses/$businessId/transfer', data: {'phone': phone});
  }

  Future<void> act(String id, TransferAction action, {String? otp}) async {
    await _dio.post('$_path/$id/${action.name}', data: {
      if (action == TransferAction.verify) 'otp': otp,
    });
  }
}
