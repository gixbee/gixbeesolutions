enum SkillType { manual, digital, care, education }

class Worker {
  final String id;
  final String name;
  final String title;
  final String bio;
  final String imageUrl;
  final double rating;
  final int completedJobs;
  final int reviewCount;
  final bool isFeatured;
  final double hourlyRate;

  /// Rates for the individual services visible on this profile. Older
  /// directory responses only contain a single representative hourly rate.
  final Map<String, double> hourlyRates;

  String get rateSummary => hourlyRates.isEmpty
      ? '₹${hourlyRate.toStringAsFixed(0)}/hr'
      : hourlyRates.entries
          .map((e) => '${e.key} ₹${e.value.toStringAsFixed(0)}/hr')
          .join(' · ');

  final List<String> skills;
  final List<String> availabilityTags;
  final SkillType primaryType;
  final String status;

  /// Straight-line distance from the user in km, set by the `/workers/nearby`
  /// backend (haversine). Null on the plain `/workers` list, which carries no
  /// location — the UI falls back to a deterministic placeholder then.
  final double? distanceKm;

  Worker({
    required this.id,
    required this.name,
    required this.title,
    required this.bio,
    required this.imageUrl,
    required this.rating,
    required this.completedJobs,
    required this.reviewCount,
    required this.isFeatured,
    required this.hourlyRate,
    this.hourlyRates = const {},
    required this.skills,
    required this.availabilityTags,
    required this.primaryType,
    required this.status,
    this.distanceKm,
  });

  /// A booking can identify the current worker without a full profile.
  Worker.forBooking({
    required String id,
    required String name,
    required String title,
    String imageUrl = '',
  }) : this(
          id: id,
          name: name,
          title: title,
          imageUrl: imageUrl,
          bio: '',
          rating: 0,
          completedJobs: 0,
          reviewCount: 0,
          isFeatured: false,
          hourlyRate: 0,
          skills: const [],
          availabilityTags: const [],
          primaryType: SkillType.manual,
          status: 'available',
        );

  factory Worker.fromMap(Map<String, dynamic> map) {
    final rates = map['hourlyRates'] as Map? ?? const {};
    return Worker(
      id: map['id'],
      name: map['name'],
      title: map['title'],
      bio: map['bio'],
      imageUrl: (map['image_url'] as String?)?.trim() ?? '',
      rating: (map['rating'] as num).toDouble(),
      completedJobs: map['completed_jobs'] ?? 0,
      reviewCount: map['review_count'] ?? 0,
      isFeatured: map['is_featured'] ?? false,
      hourlyRate: (map['hourly_rate'] as num).toDouble(),
      hourlyRates: {
        for (final entry in rates.entries)
          if (entry.value is num)
            entry.key as String: (entry.value as num).toDouble(),
      },
      skills: List<String>.from(map['skills'] ?? []),
      availabilityTags: List<String>.from(map['availability_tags'] ?? []),
      primaryType: SkillType.values.firstWhere(
        (e) => e.toString().split('.').last == map['primary_type'],
        orElse: () => SkillType.manual,
      ),
      status: map['status'] ?? 'available',
      distanceKm: (map['distance_km'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'title': title,
      'bio': bio,
      'image_url': imageUrl,
      'rating': rating,
      'completed_jobs': completedJobs,
      'review_count': reviewCount,
      'is_featured': isFeatured,
      'hourly_rate': hourlyRate,
      if (hourlyRates.isNotEmpty) 'hourlyRates': hourlyRates,
      'skills': skills,
      'availability_tags': availabilityTags,
      'primary_type': primaryType.toString().split('.').last,
      'status': status,
      if (distanceKm != null) 'distance_km': distanceKm,
    };
  }
}
