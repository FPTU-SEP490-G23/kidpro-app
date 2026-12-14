import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Thin wrapper around flutter_secure_storage for JWT tokens.
class SecureStorageHelper {
  static const _storage = FlutterSecureStorage();
  static const _accessKey = 'access_token';
  static const _refreshKey = 'refresh_token';
  static const _roleKey = 'user_role';
  static const _userIdKey = 'user_id';

  // Access Token
  static Future<void> saveAccessToken(String token) =>
      _storage.write(key: _accessKey, value: token);

  static Future<String?> getAccessToken() =>
      _storage.read(key: _accessKey);

  // Refresh Token
  static Future<void> saveRefreshToken(String token) =>
      _storage.write(key: _refreshKey, value: token);

  static Future<String?> getRefreshToken() =>
      _storage.read(key: _refreshKey);

  // Role
  static Future<void> saveRole(String role) =>
      _storage.write(key: _roleKey, value: role);

  static Future<String?> getRole() =>
      _storage.read(key: _roleKey);

  // User ID
  static Future<void> saveUserId(String id) =>
      _storage.write(key: _userIdKey, value: id);

  static Future<String?> getUserId() =>
      _storage.read(key: _userIdKey);

  // Display name + e-mail of the signed-in account (shown offline / before /me answers)
  static const _fullNameKey = 'user_full_name';
  static const _emailKey = 'user_email';
  static Future<void> saveDisplayInfo({String? fullName, String? email}) async {
    if (fullName != null && fullName.trim().isNotEmpty) {
      await _storage.write(key: _fullNameKey, value: fullName.trim());
    }
    if (email != null && email.trim().isNotEmpty) {
      await _storage.write(key: _emailKey, value: email.trim());
    }
  }

  static Future<String?> getFullName() => _storage.read(key: _fullNameKey);
  static Future<String?> getEmail() => _storage.read(key: _emailKey);

  // Custom Base URL (IP/Host)
  static const _baseUrlKey = 'custom_base_url';
  static Future<void> saveCustomBaseUrl(String url) =>
      _storage.write(key: _baseUrlKey, value: url);

  static Future<String?> getCustomBaseUrl() =>
      _storage.read(key: _baseUrlKey);

  // Clear all on logout
  static Future<void> clearAll() async {
    final customUrl = await getCustomBaseUrl();
    await _storage.deleteAll();
    if (customUrl != null) {
      await saveCustomBaseUrl(customUrl); // Preserve server IP across logouts
    }
  }
}
