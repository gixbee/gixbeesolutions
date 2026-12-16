import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_repository.dart';

final operatorHiringRepositoryProvider =
    Provider((ref) => OperatorHiringRepository(ref.watch(dioProvider)));

typedef HiringOpening = ({String kind, String id});
typedef OperatorHiringPage = ({
  List<Map<String, dynamic>> items,
  bool hasMore,
});

class OperatorHiringRepository {
  const OperatorHiringRepository(this._dio);
  final Dio _dio;

  String _path(String businessId) => '/businesses/$businessId/operator-hiring';

  Future<OperatorHiringPage> page(
      String businessId, HiringOpening? opening, int offset) async {
    final base = _path(businessId);
    final response = await _dio.get<Map<String, dynamic>>(
      opening == null ? base : '$base/${opening.kind}/${opening.id}',
      queryParameters: {'offset': offset},
    );
    final data = response.data!;
    return (
      items: (data['items'] as List).cast<Map<String, dynamic>>(),
      hasMore: data['hasMore'] == true,
    );
  }

  Future<void> setShortlisted(String businessId, String interestId,
      {required bool shortlisted, required int revision}) async {
    await _dio.patch('${_path(businessId)}/shortlist/$interestId',
        data: {'shortlisted': shortlisted, 'revision': revision});
  }
}
