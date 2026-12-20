import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../tunnel/jatare_tunnel.dart';
import 'tunnel.dart';

/// Список установленных приложений (для экрана раздельного туннелирования).
final installedAppsProvider = FutureProvider.autoDispose<List<AppInfo>>((ref) {
  final tunnel = ref.watch(tunnelProvider);
  if (!JatareTunnel.isSplitTunnelSupported) return Future.value(const []);
  return tunnel.listApps();
});

/// Состояние экрана раздельного туннелирования.
class SplitTunnelState {
  const SplitTunnelState({
    this.config = const SplitTunnelConfig(),
    this.loaded = false,
  });

  /// Текущая настройка (режим + выбранные пакеты).
  final SplitTunnelConfig config;

  /// Настройка прочитана из нативного слоя.
  final bool loaded;

  SplitTunnelMode get mode => config.mode;
  Set<String> get selected => config.packages;

  SplitTunnelState copyWith({
    SplitTunnelConfig? config,
    bool? loaded,
  }) =>
      SplitTunnelState(
        config: config ?? this.config,
        loaded: loaded ?? this.loaded,
      );
}

/// Управляет настройкой раздельного туннелирования.
///
/// Применение маршрутизации происходит нативно в момент подключения (читает
/// `SharedPreferences`), поэтому здесь только хранение выбора и запись в
/// нативный слой.
class SplitTunnelController extends Notifier<SplitTunnelState> {
  @override
  SplitTunnelState build() {
    unawaited(_load());
    return const SplitTunnelState();
  }

  Future<void> _load() async {
    try {
      final config = await ref.read(tunnelProvider).splitTunnel();
      state = SplitTunnelState(config: config, loaded: true);
    } catch (_) {
      // Нативная сторона недоступна — оставляем значения по умолчанию.
      state = state.copyWith(loaded: true);
    }
  }

  /// Переключает режим, сохраняя выбранные приложения.
  Future<void> setMode(SplitTunnelMode mode) async {
    state = state.copyWith(config: state.config.copyWith(mode: mode));
    await _save();
  }

  /// Добавляет/убирает приложение из выбранных.
  Future<void> toggle(String packageName) async {
    final next = Set<String>.of(state.selected);
    if (!next.remove(packageName)) next.add(packageName);
    state = state.copyWith(config: state.config.copyWith(packages: next));
    await _save();
  }

  /// Очищает список выбранных приложений.
  Future<void> clear() async {
    state = state.copyWith(config: state.config.copyWith(packages: const {}));
    await _save();
  }

  Future<void> _save() async {
    try {
      await ref.read(tunnelProvider).setSplitTunnel(state.config);
    } catch (_) {
      // Ошибку записи не показываем: применится при следующем подключении.
    }
  }
}

/// Провайдер настройки раздельного туннелирования.
final splitTunnelProvider =
    NotifierProvider<SplitTunnelController, SplitTunnelState>(
  SplitTunnelController.new,
);

/// Кэш иконок приложений: пакет → PNG-байты (или `null`, если нет иконки).
final appIconProvider =
    FutureProvider.autoDispose.family<Uint8List?, String>((ref, packageName) {
  final tunnel = ref.watch(tunnelProvider);
  if (!JatareTunnel.isSplitTunnelSupported) return Future.value(null);
  return tunnel.appIcon(packageName);
});
