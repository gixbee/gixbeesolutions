import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

final authTokenServiceProvider = Provider((ref) => AuthTokenService());

class AuthTokenService extends ChangeNotifier {
  static const _accessKey = 'gixbee_auth_token';
  static const _refreshKey = 'gixbee_refresh_token';
  final _storage = const FlutterSecureStorage();

  String? _cachedAccessToken;
  String? _cachedRefreshToken;
  bool _hasReadAccess = false;
  bool _hasReadRefresh = false;
  int _session = 0;
  int get session => _session;
  bool get hasCachedToken => _cachedAccessToken?.isNotEmpty ?? false;
  String? registeredDevice;

  // Serialize secure-storage mutations. An in-flight renewal cannot write an
  // old token to disk after logout or after another account signs in.
  Future<void> _pendingWrite = Future.value();
  Future<void> _write(Future<void> Function() operation) {
    final result = _pendingWrite.then((_) => operation());
    _pendingWrite = result.catchError((Object _) {});
    return result;
  }

  // ── Access Token ──────────────────────────────────────────────

  Future<void> startSession(String token, String? refreshToken) {
    _session++;
    registeredDevice = null;
    _cachedAccessToken = token;
    _hasReadAccess = true;
    _cachedRefreshToken = refreshToken;
    _hasReadRefresh = true;
    notifyListeners();
    return _write(() async {
      await _storage.delete(key: _refreshKey);
      await _storage.write(key: _accessKey, value: token);
      if (refreshToken != null) {
        await _storage.write(key: _refreshKey, value: refreshToken);
      }
    });
  }

  Future<bool> renewToken(int session, String previous, String token) async {
    if (session != _session || previous != _cachedAccessToken) return false;
    await _write(() => _storage.write(key: _accessKey, value: token));
    if (session != _session || previous != _cachedAccessToken) return false;
    _cachedAccessToken = token;
    return true;
  }

  Future<String?> getToken() async {
    if (_hasReadAccess) return _cachedAccessToken;
    try {
      final stored = await _storage.read(key: _accessKey);
      if (!_hasReadAccess) _cachedAccessToken = stored;
      _hasReadAccess = true;
      return _cachedAccessToken;
    } catch (e) {
      debugPrint('[AuthToken] getToken failed: $e');
      return null;
    }
  }

  Future<bool> hasToken() async {
    final token = await getToken();
    return token != null && token.isNotEmpty;
  }

  Future<void> deleteToken() async {
    // Mark caches as read *before* touching disk so a concurrent getToken()
    // cannot reload the old JWT from storage and resurrect the session.
    _session++;
    registeredDevice = null;
    _cachedAccessToken = null;
    _cachedRefreshToken = null;
    _hasReadAccess = true;
    _hasReadRefresh = true;
    notifyListeners();
    await _write(() async {
      await _storage.delete(key: _accessKey);
      await _storage.delete(key: _refreshKey);
    });
  }

  // ── Refresh Token ─────────────────────────────────────────────

  Future<String?> getRefreshToken() async {
    if (_hasReadRefresh) return _cachedRefreshToken;
    try {
      final stored = await _storage.read(key: _refreshKey);
      if (!_hasReadRefresh) _cachedRefreshToken = stored;
      _hasReadRefresh = true;
      return _cachedRefreshToken;
    } catch (e) {
      debugPrint('[AuthToken] getRefreshToken failed: $e');
      // A temporarily locked keychain is not a revoked refresh credential.
      rethrow;
    }
  }
}
