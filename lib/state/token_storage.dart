import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Хранилище токена устройства в защищённом хранилище ОС.
///
/// На Android — `EncryptedSharedPreferences` (Android Keystore), на iOS —
/// Keychain. Токен бессрочный до выхода, поэтому лежит до `clear()`.
class TokenStorage {
  TokenStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _tokenKey = 'device_token';

  final FlutterSecureStorage _storage;

  Future<String?> read() => _storage.read(key: _tokenKey);

  Future<void> write(String token) =>
      _storage.write(key: _tokenKey, value: token);

  Future<void> clear() => _storage.delete(key: _tokenKey);
}
