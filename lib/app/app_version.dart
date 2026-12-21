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

  /// Задана ли версия при сборке. У dev-сборок (`flutter run`) версии нет —
  /// сравнивать нечего, обновление не предлагаем.
  static bool get isKnown => version.isNotEmpty;
}

/// Сравнивает версии вида `0.5.2`. Возвращает `-1`, `0` или `1`.
///
/// Разбор терпимый: нечисловые хвосты сегмента (например, `2-beta`) берём как
/// число из ведущих цифр, отсутствующие сегменты считаем нулями. Пустая строка —
/// версия `0.0.0`.
int compareVersions(String a, String b) {
  final left = _versionParts(a);
  final right = _versionParts(b);
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) return l < r ? -1 : 1;
  }
  return 0;
}

/// Появилась ли более свежая версия: `latest` строго новее `current`.
///
/// Если `current` пуст (dev-сборка без версии) — сравнивать нечего, `false`.
bool isNewerVersion(String current, String latest) {
  if (current.trim().isEmpty) return false;
  return compareVersions(latest, current) > 0;
}

List<int> _versionParts(String version) {
  final trimmed = version.trim();
  if (trimmed.isEmpty) return const [0];
  return trimmed.split('.').map((segment) {
    final match = RegExp(r'^\d+').firstMatch(segment.trim());
    return match == null ? 0 : int.parse(match.group(0)!);
  }).toList(growable: false);
}
