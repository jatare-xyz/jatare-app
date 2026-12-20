import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Хранит выбранный сервер между запусками приложения.
///
/// Отдельного механизма настроек в приложении нет, а защищённое хранилище уже
/// настроено на Android (Keystore) и Linux (Secret Service) — используем его же.
/// Ошибки хранилища не критичны: если оно недоступно, выбор просто не
/// сохранится, и при следующем запуске покажется рекомендуемый сервер.
class ServerSelectionStorage {
  ServerSelectionStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'selected_server_id';

  final FlutterSecureStorage _storage;

  Future<int?> read() async {
    try {
      final raw = await _storage.read(key: _key);
      return raw == null ? null : int.tryParse(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(int serverId) async {
    try {
      await _storage.write(key: _key, value: '$serverId');
    } catch (_) {
      // Не удалось сохранить — выбор останется только в памяти.
    }
  }

  Future<void> clear() async {
    try {
      await _storage.delete(key: _key);
    } catch (_) {
      // Хранилище недоступно — чистить нечего.
    }
  }
}
