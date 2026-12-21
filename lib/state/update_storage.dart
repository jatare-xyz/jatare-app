import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Помнит, для какой версии пользователь скрыл плашку обновления.
///
/// Чтобы плашка не появлялась при каждом запуске, запоминаем версию, которую
/// пользователь закрыл: пока предлагается та же версия — не показываем. Как
/// только выйдет новая — плашка снова появится. Отдельного хранилища настроек
/// в приложении нет, используем защищённое (как для выбранного сервера); ошибки
/// не критичны — тогда плашка просто снова покажется.
class UpdateDismissStorage {
  UpdateDismissStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'dismissed_update_version';

  final FlutterSecureStorage _storage;

  Future<String?> read() async {
    try {
      return await _storage.read(key: _key);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String version) async {
    try {
      await _storage.write(key: _key, value: version);
    } catch (_) {
      // Не сохранилось — плашка появится снова при следующем запуске.
    }
  }
}
