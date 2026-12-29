Map<String, dynamic> servicePlanFixture(String code,
    {int usedPackages = 0,
    int usedPhotos = 0,
    List<String> operators = const [],
    int pending = 0}) {
  final paid = code != 'FREE';
  Map<String, dynamic> plan(
          String key, int price, int packages, int photos, int seats) =>
      {
        'code': key,
        'pricePaise': price,
        'validityDays': price == 0 ? 0 : 30,
        'packages': packages,
        'photos': photos,
        'operators': seats,
        'onlineCalendar': price > 0,
        'offlineCalendar': price > 0,
        if (price > 0 && (key != 'STARTER' || code != 'PRO')) ...{
          'action': !paid
              ? 'PURCHASE'
              : key == code
                  ? 'RENEW'
                  : 'UPGRADE',
          'amountPaise': key == 'PRO' && code == 'STARTER' ? 8000 : price,
        }
      };
  return {
    'planCode': code,
    'status': paid ? 'ACTIVE' : 'FREE',
    if (paid) ...{
      'grantId': 'grant',
      'startsAt': '2035-01-01T00:00:00Z',
      'expiresAt': '2035-01-31T00:00:00Z',
    },
    'usage': {
      'packages': usedPackages,
      'photos': usedPhotos,
      'activeOperators': operators.length,
      'pendingOperators': pending,
      'operatorIds': operators,
    },
    'plans': [
      plan('FREE', 0, 3, 3, 0),
      plan('STARTER', 19900, 8, 6, 2),
      plan('PRO', 39900, 20, 12, 5),
    ],
  };
}
