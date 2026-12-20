/// Версия приложения, зашиваемая при сборке пакетов.
///
/// Значения приходят из `--dart-define` (см. `tools/build-linux.sh`):
/// `APP_VERSION` — версия (`0.2.0`), `APP_BUILD` — номер сборки. Для сборок
/// без подстановки (обычный `flutter run`) версия пустая — показываем «dev».
library;

class AppVersion {
  const AppVersion._();

  /// Версия приложения (`0.2.0`). Пусто, если не задана при сборке.
  static const String version = String.fromEnvironment('APP_VERSION');

  /// Номер сборки (`1`). Пусто, если не задан.
  static const String build = String.fromEnvironment('APP_BUILD');

  /// Готовая подпись для UI, например «Версия 0.2.0 (сборка 3)».
  static String get label {
    if (version.isEmpty) return 'Версия разработки';
    if (build.isEmpty || build == '1') return 'Версия $version';
    return 'Версия $version (сборка $build)';
  }
}
