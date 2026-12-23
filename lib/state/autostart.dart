import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/autostart.dart';
import '../state/autostart_storage.dart';

/// Менеджер автозапуска для текущей платформы.
final autostartManagerProvider =
    Provider<AutostartManager>((ref) => createAutostartManager());

/// Хранилище настроек запуска (автозапуск и автоподключение).
final launchStorageProvider =
    Provider<LaunchSettingsStorage>((ref) => LaunchSettingsStorage());

/// Состояние автозапуска и автоподключения для профиля.
class LaunchSettings {
  const LaunchSettings({
    this.autostart = false,
    this.autoconnect = false,
    this.loading = true,
    this.error,
  });

  /// Запускать приложение при входе в систему.
  final bool autostart;

  /// Автоматически подключаться к VPN при запуске приложения.
  final bool autoconnect;

  /// Настройки ещё читаются при старте.
  final bool loading;

  /// Текст последней ошибки переключения (для UI). `null` — всё хорошо.
  final String? error;

  LaunchSettings copyWith({
    bool? autostart,
    bool? autoconnect,
    bool? loading,
    String? error,
    bool clearError = false,
  }) =>
      LaunchSettings(
        autostart: autostart ?? this.autostart,
        autoconnect: autoconnect ?? this.autoconnect,
        loading: loading ?? this.loading,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Управляет автозапуском и автоподключением.
///
/// Автозапуск — это запись в системе (файл XDG-автозапуска на Linux, ключ
/// реестра на Windows), поэтому его фактическое состояние читаем у ОС, а не из
/// своего хранилища. Автоподключение — только наша настройка; её же читает
/// `main.dart` при старте, чтобы решить, поднимать ли туннель.
class LaunchSettingsController extends Notifier<LaunchSettings> {
  /// Пользователь уже менял настройки в этой сессии: результат асинхронного
  /// восстановления не должен затирать его выбор.
  bool _touched = false;

  @override
  LaunchSettings build() {
    unawaited(_restore());
    return const LaunchSettings();
  }

  @override
  bool updateShouldNotify(LaunchSettings previous, LaunchSettings next) => true;

  Future<void> _restore() async {
    final storage = ref.read(launchStorageProvider);
    final autoconnect = await storage.readAutoconnect();
    final autostart = await ref.read(autostartManagerProvider).isEnabled();
    if (_touched) {
      state = state.copyWith(loading: false);
      return;
    }
    state = state.copyWith(
      autostart: autostart,
      autoconnect: autoconnect,
      loading: false,
    );
  }

  /// Включает или выключает автозапуск приложения.
  Future<void> setAutostart(bool enabled) async {
    _touched = true;
    final manager = ref.read(autostartManagerProvider);
    final ok = await manager.setEnabled(enabled);
    if (!ok) {
      state = state.copyWith(
        error: 'Не удалось изменить автозапуск. Попробуйте позже.',
      );
      return;
    }
    // Состояние читаем у ОС: так UI не разойдётся с реальностью.
    final actual = await manager.isEnabled();
    state = state.copyWith(autostart: actual, clearError: true);
  }

  /// Включает или выключает автоподключение при запуске приложения.
  Future<void> setAutoconnect(bool enabled) async {
    _touched = true;
    state = state.copyWith(autoconnect: enabled, clearError: true);
    await ref.read(launchStorageProvider).writeAutoconnect(enabled);
  }
}

/// Провайдер настроек запуска.
final launchSettingsProvider =
    NotifierProvider<LaunchSettingsController, LaunchSettings>(
  LaunchSettingsController.new,
);
