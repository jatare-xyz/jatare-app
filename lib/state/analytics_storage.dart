import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Состояние согласия на аналитику и крэш-репорты.
enum ConsentStatus {
  /// Пользователь ещё не отвечал — нужно показать экран согласия.
  unknown,

  /// Согласие дано: события и крэши отправляются.
  granted,

  /// Согласие не дано (или отозвано): ничего не отправляется.
  denied,
}

/// Хранит выбор пользователя между запусками (в защищённом хранилище, как
/// токен и выбранный сервер). Отсутствие значения — [ConsentStatus.unknown].
class AnalyticsConsentStorage {
  AnalyticsConsentStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'analytics_consent';

  final FlutterSecureStorage _storage;

  Future<ConsentStatus> read() async {
    try {
      final value = await _storage.read(key: _key);
      return switch (value) {
        'granted' => ConsentStatus.granted,
        'denied' => ConsentStatus.denied,
        _ => ConsentStatus.unknown,
      };
    } catch (_) {
      // Хранилище недоступно (например, нет keyring) — считаем, что не спрашивали.
      return ConsentStatus.unknown;
    }
  }

  Future<void> write(ConsentStatus status) async {
    try {
      await _storage.write(key: _key, value: status.name);
    } catch (_) {
      // Не сохранилось — спросим при следующем запуске.
    }
  }
}
