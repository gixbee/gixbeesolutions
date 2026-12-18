/// Coerce API / JSON truthy values for booking boolean flags (`isPaid`, etc.).
bool bookingFlagTrue(dynamic v) =>
    v == true || v == 'true' || v == 1 || v == '1';

/// A reassignment can change the counterpart while status stays ACCEPTED.
/// Never pair the old profile or contact actions with a new operator ID.
Map? bookingOperator(Map booking, Map? live) {
  final previous = booking['operator'] is Map ? booking['operator'] as Map : null;
  if (live?['accessRevoked'] == true) return null;
  if (live == null || !live.containsKey('operatorId')) return previous;
  final id = live['operatorId'];
  if (id == null) return null;
  if (previous?['id'] == id) return previous;
  return {'id': id, 'name': live['operatorName']};
}
