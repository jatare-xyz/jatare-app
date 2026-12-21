/// Интерфейс платформенного бэкенда туннеля.
///
/// Реализации: Android (`MethodChannelBackend` → Kotlin `TunnelPlugin`) и Linux
/// (`LinuxHelperBackend` → привилегированный helper через `pkexec`).
library;

import 'dart:typed_data';

import 'split_tunnel.dart';
import 'tunnel_types.dart';

abstract class TunnelBackend {
  /// Поток состояния туннеля (нативные события).
  Stream<TunnelState> get stateStream;

  /// Запрашивает у системы разрешение на VPN. `true`, если выдано.
  Future<bool> requestPermission();

  /// Состояние соседних VPN в системе.
  Future<VpnConflict> vpnConflict();

  /// Поддерживает ли платформа раздельное туннелирование.
  bool get splitTunnelSupported;

  /// Установленные приложения для экрана раздельного туннелирования.
  Future<List<AppInfo>> listApps();

  /// Иконка приложения PNG-байтами. `null`, если недоступна.
  Future<Uint8List?> appIcon(String packageName);

  /// Текущая настройка раздельного туннелирования.
  Future<SplitTunnelConfig> getSplitTunnel();

  /// Сохраняет настройку раздельного туннелирования.
  Future<void> setSplitTunnel(SplitTunnelConfig config);

  /// Поднимает туннель.
  Future<void> connect(TunnelConnectRequest request);

  /// Опускает туннель.
  Future<void> disconnect();

  /// Текущее состояние.
  Future<TunnelState> currentState();

  /// Имя активной сессии туннеля. `null`, если туннель опущен.
  Future<String?> sessionName();

  /// IP-адрес активного интерфейса туннеля (`10.8.3.3/32`). `null`, если
  /// туннель опущен или адрес неизвестен.
  Future<String?> tunnelAddress();

  /// Текущая статистика.
  Future<TunnelStats> stats();

  /// Освобождает ресурсы бэкенда.
  void dispose();
}
