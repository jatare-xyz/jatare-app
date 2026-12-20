/// Интерфейс платформенного бэкенда туннеля.
///
/// Реализации: Android (`MethodChannelBackend` → Kotlin `TunnelPlugin`) и Linux
/// (`LinuxHelperBackend` → привилегированный helper через `pkexec`).
library;

import 'tunnel_types.dart';

abstract class TunnelBackend {
  /// Поток состояния туннеля (нативные события).
  Stream<TunnelState> get stateStream;

  /// Запрашивает у системы разрешение на VPN. `true`, если выдано.
  Future<bool> requestPermission();

  /// Состояние соседних VPN в системе.
  Future<VpnConflict> vpnConflict();

  /// Поднимает туннель.
  Future<void> connect(TunnelConnectRequest request);

  /// Опускает туннель.
  Future<void> disconnect();

  /// Текущее состояние.
  Future<TunnelState> currentState();

  /// Имя активной сессии туннеля. `null`, если туннель опущен.
  Future<String?> sessionName();

  /// Текущая статистика.
  Future<TunnelStats> stats();

  /// Освобождает ресурсы бэкенда.
  void dispose();
}
