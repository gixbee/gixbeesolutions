/// Keep stored agency profiles identifiable while only direct hiring is live.
enum HiringEmployerKind {
  direct('DIRECT'),
  staffing('STAFFING');

  const HiringEmployerKind(this.apiValue);
  final String apiValue;

  bool get enabled => this == direct;

  static HiringEmployerKind? fromProfile(Object? profile) {
    if (profile is! Map) return null;
    final value = profile['employerKind'];
    return values.where((k) => k.apiValue == value).firstOrNull;
  }
}

class Business {
  final String id;
  final String name;
  final String type;
  final String? description;
  final String? specialty;
  final Map<String, dynamic> rentalProfile;

  /// Older rental listings can have free-text specialties and mixed inventory.
  String? get rentalTrack => type == 'RENTAL' &&
          (specialty == 'equipment' || specialty == 'vehicle')
      ? specialty
      : null;

  List<String> get rentalPhotos => _parseStringList(rentalProfile['photos']);
  Set<String> get rentalAreaIds => _parseStringList(rentalProfile['serviceAreaIds']).toSet();
  final String? phone;
  final String? openingHours;
  final String? address;
  final String? coverImageUrl;
  final String? documentUrl;

  /// SERVICE subtype: HALL / CATERING / DECORATION / PHOTOGRAPHY.
  final String? serviceType;
  final List<String> eventServices;

  /// Optional service coverage, independent of the owner's browsing location.
  final String? cityId;

  /// A selected town can exist outside the active service cities.
  final String? locationId;
  final double? pinLat;
  final double? pinLng;

  /// Original geocoder components for validating a selected catalogue entry.
  final String? pinLocality;
  final String? pinState;
  final String ownerId;
  final String status;
  final DateTime? createdAt;
  final int pendingActionCount;

  /// User ids granted operator access to this unit (backend `operatorIds`,
  /// a TypeORM simple-array). Empty when none.
  final List<String> operatorIds;

  /// IST days projected from hall blocks or vendor Unavailable intervals.
  /// Empty when none. The businesses.offlineDays column is not this list.
  final List<DateTime> offlineDays;

  /// Hiring registration extras, or `{shopCategory}` for a shop.
  final Map<String, dynamic>? hiringProfile;

  String? get shopCategory => hiringProfile?['shopCategory']?.toString();

  bool get hiringEnabled =>
      type == 'HIRING' &&
      HiringEmployerKind.fromProfile(hiringProfile)?.enabled == true;

  bool get canHire => hiringEnabled && status == 'VERIFIED';

  Business({
    required this.id,
    required this.name,
    required this.type,
    this.description,
    this.specialty,
    this.rentalProfile = const {},
    this.phone,
    this.openingHours,
    this.address,
    this.coverImageUrl,
    this.documentUrl,
    this.serviceType,
    this.eventServices = const [],
    this.cityId,
    this.locationId,
    this.pinLat,
    this.pinLng,
    this.pinLocality,
    this.pinState,
    required this.ownerId,
    required this.status,
    this.createdAt,
    this.pendingActionCount = 0,
    this.operatorIds = const [],
    this.offlineDays = const [],
    this.hiringProfile,
  });

  factory Business.fromJson(Map<String, dynamic> json) {
    return Business(
      id: json['id'],
      name: json['name'],
      type: json['type'],
      description: json['description'],
      specialty: json['specialty'],
      rentalProfile: json['rentalProfile'] is Map
          ? Map<String, dynamic>.from(json['rentalProfile'] as Map)
          : const {},
      phone: json['phone'],
      openingHours: json['openingHours'],
      // Backend persists free-text as `location`; create payload still uses
      // `address`. Prefer address when present, else map location for reads.
      address: json['address'] ?? json['location'],
      coverImageUrl: json['coverImageUrl'] as String?,
      documentUrl: json['documentUrl'],
      serviceType: json['serviceType'] as String?,
      eventServices: _parseStringList(json['eventServices']),
      cityId: json['cityId'],
      locationId: json['locationId'],
      pinLat: (json['pinLat'] as num?)?.toDouble(),
      pinLng: (json['pinLng'] as num?)?.toDouble(),
      ownerId: json['owner']?['id'] ?? json['ownerId'] ?? '',
      status: json['status'] ?? 'PENDING',
      createdAt: json['createdAt'] != null ? DateTime.parse(json['createdAt']) : null,
      pendingActionCount: (json['pendingActionCount'] as num?)?.toInt() ?? 0,
      operatorIds: _parseStringList(json['operatorIds']),
      offlineDays: _parseDateList(json['offlineDays']),
      hiringProfile: json['hiringProfile'] is Map
          ? Map<String, dynamic>.from(json['hiringProfile'] as Map)
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'type': type,
      'description': description,
      'specialty': specialty,
      if (type == 'RENTAL' && rentalProfile.isNotEmpty) 'rentalProfile': rentalProfile,
      'phone': phone,
      if (type == 'SHOP' && openingHours?.isNotEmpty == true)
        'openingHours': openingHours,
      'address': address,
      'documentUrl': documentUrl,
      if (serviceType != null) 'serviceType': serviceType,
      'eventServices': eventServices,
      // Only send when set — the backend DTO validates cityId as a UUID.
      if (cityId != null) 'cityId': cityId,
      if (pinLat != null) 'pinLat': pinLat,
      if (pinLng != null) 'pinLng': pinLng,
      if (locationId != null) 'locationId': locationId,
      if (locationId != null && pinLocality != null && pinState != null) ...{
        'pinLocality': pinLocality,
        'pinState': pinState,
      },
      if (hiringProfile != null && hiringProfile!.isNotEmpty)
        'hiringProfile': hiringProfile,
    };
  }
}

/// Tolerant parse for the backend `operatorIds` simple-array, which can arrive
/// as a JSON list or (older rows) a comma-joined string.
List<String> _parseStringList(dynamic v) {
  if (v == null) return const [];
  if (v is List) {
    return v.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
  }
  if (v is String) {
    return v.isEmpty ? const [] : v.split(',').where((s) => s.isNotEmpty).toList();
  }
  return const [];
}

/// Tolerant parse for the backend `offlineDays` simple-json array of ISO date
/// strings. Unparseable entries are skipped rather than failing the whole list.
List<DateTime> _parseDateList(dynamic v) {
  if (v is List) {
    return v
        .map((e) => DateTime.tryParse(e.toString()))
        .whereType<DateTime>()
        .toList();
  }
  return const [];
}
