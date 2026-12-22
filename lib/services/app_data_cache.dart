/// In-memory app-side cache for master data and location search pages.
/// Does not replace on-device secure storage for tokens or private profiles.
class AppDataCache {
  AppDataCache._();
  static final AppDataCache instance = AppDataCache._();

  static const Duration locationPageTtl = Duration(hours: 24);
  static const Duration hiringSnapshotTtl = Duration(hours: 24);

  int? _hiringMasterVersion;
  int? _locationMasterVersion;

  Map<String, dynamic>? _hiringSnapshotActive;
  DateTime? _hiringSnapshotAt;

  final _locationPages = <String, LocationPage>{};
  static const int _maxLocationPages = 32;

  void setServerVersions({
    int? hiringMaster,
    int? locationMaster,
  }) {
    if (hiringMaster != null && hiringMaster != _hiringMasterVersion) {
      _hiringMasterVersion = hiringMaster;
      _hiringSnapshotActive = null;
      _hiringSnapshotAt = null;
    }
    if (locationMaster != null && locationMaster != _locationMasterVersion) {
      _locationMasterVersion = locationMaster;
      _locationPages.clear();
    }
  }

  int? get hiringMasterVersion => _hiringMasterVersion;
  int? get locationMasterVersion => _locationMasterVersion;

  Map<String, dynamic>? get hiringSnapshotActive => _hiringSnapshotActive;

  bool hiringSnapshotFresh(int cacheVersion) {
    if (_hiringSnapshotActive == null || _hiringSnapshotAt == null) {
      return false;
    }
    if (_hiringMasterVersion != cacheVersion) return false;
    return DateTime.now().difference(_hiringSnapshotAt!) < hiringSnapshotTtl;
  }

  void putHiringSnapshot(Map<String, dynamic> body, int cacheVersion) {
    _hiringMasterVersion = cacheVersion;
    _hiringSnapshotActive = body;
    _hiringSnapshotAt = DateTime.now();
  }

  // The search endpoint validates the ETag against the current master version.
  // A cache hit alone must never authorize reuse of an old list of places.
  LocationPage? locationPage(String key) {
    final entry = _locationPages.remove(key);
    if (entry == null) return null;
    if (DateTime.now().difference(entry.fetchedAt) > locationPageTtl) {
      return null;
    }
    _locationPages[key] = entry;
    return entry;
  }

  void putLocationPage(
      String key, List<Map<String, dynamic>> items, String? etag) {
    _locationPages.remove(key);
    if (etag == null || etag.isEmpty || items.isEmpty) return;
    _locationPages[key] = LocationPage(
      items: items,
      etag: etag,
      fetchedAt: DateTime.now(),
    );
    while (_locationPages.length > _maxLocationPages) {
      _locationPages.remove(_locationPages.keys.first);
    }
  }

  void clearUserScoped() {
    // Reserved for per-user preference caches keyed by user id.
  }

  void clearHiringSnapshot() {
    _hiringSnapshotActive = null;
    _hiringSnapshotAt = null;
  }

  void clearAll() {
    clearHiringSnapshot();
    _locationPages.clear();
    _hiringMasterVersion = null;
    _locationMasterVersion = null;
  }
}

class LocationPage {
  final List<Map<String, dynamic>> items;
  final String etag;
  final DateTime fetchedAt;

  LocationPage({
    required this.items,
    required this.etag,
    required this.fetchedAt,
  });
}
