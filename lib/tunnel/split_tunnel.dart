/// Раздельное туннелирование: типы и чистая логика выбора приложений.
///
/// Само применение маршрутизации — нативное (`VpnService.Builder`,
/// `addAllowedApplication`/`addDisallowedApplication`). Здесь живут модель
/// настроек и функция [effectivePackages], повторяющая логику Kotlin-стороны
/// (`SplitTunnel.kt`), — чтобы UI мог предупредить о граничных случаях, не
/// дёргая нативный слой.
library;

/// Режим раздельного туннелирования.
///
///  - [off] — через VPN идёт весь трафик (поведение по умолчанию);
///  - [include] — через VPN идут только выбранные приложения;
///  - [exclude] — выбранные приложения идут мимо VPN.
enum SplitTunnelMode { off, include, exclude }

extension SplitTunnelModeWire on SplitTunnelMode {
  /// Строка для нативного слоя.
  String get wire => switch (this) {
        SplitTunnelMode.off => 'off',
        SplitTunnelMode.include => 'include',
        SplitTunnelMode.exclude => 'exclude',
      };

  /// Человекочитаемое название режима.
  String get label => switch (this) {
        SplitTunnelMode.off => 'Выключено',
        SplitTunnelMode.include => 'Только выбранные',
        SplitTunnelMode.exclude => 'Все, кроме выбранных',
      };

  static SplitTunnelMode fromWire(String? value) => switch (value) {
        'include' => SplitTunnelMode.include,
        'exclude' => SplitTunnelMode.exclude,
        _ => SplitTunnelMode.off,
      };
}

/// Установленное приложение из системного списка.
class AppInfo {
  const AppInfo({
    required this.packageName,
    required this.label,
    this.isSystem = false,
  });

  final String packageName;
  final String label;

  /// Системное приложение (Android `FLAG_SYSTEM`).
  final bool isSystem;

  factory AppInfo.fromMap(Map<Object?, Object?> map) => AppInfo(
        packageName: map['package'] as String? ?? '',
        label: map['label'] as String? ?? '',
        isSystem: map['isSystem'] as bool? ?? false,
      );

  /// Первая буква названия — для аватара-заглушки, пока иконка не загружена.
  String get initial {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return '?';
    return trimmed.substring(0, 1).toUpperCase();
  }
}

/// Настройка раздельного туннелирования: режим и выбранные пакеты.
class SplitTunnelConfig {
  const SplitTunnelConfig({
    this.mode = SplitTunnelMode.off,
    this.packages = const {},
  });

  final SplitTunnelMode mode;
  final Set<String> packages;

  factory SplitTunnelConfig.fromMap(Map<Object?, Object?> map) =>
      SplitTunnelConfig(
        mode: SplitTunnelModeWire.fromWire(map['mode'] as String?),
        packages: {
          for (final pkg in (map['packages'] as List? ?? const []))
            pkg.toString(),
        },
      );

  Map<String, Object?> toMap() => {
        'mode': mode.wire,
        'packages': packages.toList(),
      };

  SplitTunnelConfig copyWith({
    SplitTunnelMode? mode,
    Set<String>? packages,
  }) =>
      SplitTunnelConfig(
        mode: mode ?? this.mode,
        packages: packages ?? this.packages,
      );

  /// Пустой включающий список: через VPN не пойдёт ни одно приложение.
  /// Нужно для предупреждения в UI.
  bool get isEmptyInclude =>
      mode == SplitTunnelMode.include &&
      effectivePackages(mode: mode, packages: packages).isEmpty;
}

/// Набор пакетов, которые реально попадут в маршрутизацию.
///
/// Повторяет [SplitTunnel.effectivePackages] на Kotlin-стороне:
///  - [SplitTunnelMode.off] — пусто;
///  - [SplitTunnelMode.include] — выбранные без собственного пакета;
///  - [SplitTunnelMode.exclude] — выбранные как есть.
Set<String> effectivePackages({
  required SplitTunnelMode mode,
  required Set<String> packages,
  String selfPackage = 'xyz.jatare.app',
}) =>
    switch (mode) {
      SplitTunnelMode.off => const {},
      SplitTunnelMode.include => packages.difference({selfPackage}),
      SplitTunnelMode.exclude => packages,
    };
