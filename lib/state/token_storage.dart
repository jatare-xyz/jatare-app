import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Хранилище токена устройства в защищённом хранилище ОС.
///
/// На Android — `EncryptedSharedPreferences` (Android Keystore), на iOS —
/// Keychain, на Linux — Secret Service (GNOME Keyring / KWallet через
/// `libsecret`). Токен бессрочный до выхода, поэтому лежит до `clear()`.
///
/// На Linux защищённое хранилище может быть недоступно (нет запущенного
/// keyring или `libsecret`): тогда операции не должны ронять приложение —
/// трактуем ошибку как «токена нет», чтобы пользователь мог войти заново.
class TokenStorage {
  TokenStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _tokenKey = 'device_token';

  final FlutterSecureStorage _storage;

  Future<String?> read() async {
    try {
      return await _storage.read(key: _tokenKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String token) async {
    try {
      await _storage.write(key: _tokenKey, value: token);
    } catch (_) {
      // Не удалось сохранить (например, нет keyring) — сессия будет только
      // в памяти до перезапуска.
    }
  }

  Future<void> clear() async {
    try {
      await _storage.delete(key: _tokenKey);
    } catch (_) {
      // Хранилище недоступно — чистить нечего.
    }
  }
}
