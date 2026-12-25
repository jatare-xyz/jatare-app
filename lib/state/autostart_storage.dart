import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Хранит настройки запуска приложения между сессиями.
///
/// Автоподключение (поднимать ли туннель при старте) — только наша настройка;
/// автозапуск, наоборот, живёт в системе (файл XDG-автозапуска или ключ
/// реестра), поэтому здесь он не хранится. Отдельного механизма настроек в
/// приложении нет — используем защищённое хранилище, как для выбранного
/// сервера и согласия на аналитику. Ошибки хранилища не критичны: без него
/// настройка просто не сохранится и при следующем запуске будет выключена.
class LaunchSettingsStorage {
  LaunchSettingsStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _autoconnectKey = 'autoconnect_on_start';

  final FlutterSecureStorage _storage;

  Future<bool> readAutoconnect() async {
    try {
      return await _storage.read(key: _autoconnectKey) == 'true';
    } catch (_) {
      return false;
    }
  }

  Future<void> writeAutoconnect(bool enabled) async {
    try {
      await _storage.write(key: _autoconnectKey, value: enabled ? 'true' : 'false');
    } catch (_) {
      // Не удалось сохранить — настройка останется только в памяти.
    }
  }
}
