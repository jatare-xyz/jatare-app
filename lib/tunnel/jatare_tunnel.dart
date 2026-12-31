import 'dart:io';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import 'awg_config.dart';
import 'linux_helper_backend.dart';
import 'macos_helper_backend.dart';
import 'method_channel_backend.dart';
import 'split_tunnel.dart';
import 'tunnel_backend.dart';
import 'tunnel_types.dart';
import 'windows_helper_backend.dart';

export 'tunnel_types.dart'
    show TunnelState, TunnelStats, VpnConflict, TunnelConnectRequest,
        TunnelException;
export 'split_tunnel.dart'
    show SplitTunnelMode, SplitTunnelConfig, AppInfo, SplitTunnelModeWire,
        effectivePackages;

/// Мост к нативному AmneziaWG-туннелю.
///
/// Выбирает платформенный бэкенд:
///  - Android — `MethodChannelBackend` (Kotlin `VpnService` + `amneziawg-go`);
///  - Linux — `LinuxHelperBackend` (привилегированный helper через `pkexec`/сокет);
///  - Windows — `WindowsHelperBackend` (служба + Unix-сокет);
///  - macOS — `MacosHelperBackend` (launchd-демон + Unix-сокет);
///  - остальные платформы — заглушка, методы бросают [UnsupportedError].
///
/// Общая логика (резолв адреса узла, сборка UAPI-строки) живёт здесь, бэкенды
/// получают уже готовые параметры.
class JatareTunnel {
  JatareTunnel({TunnelBackend? backend}) : _backend = backend ?? _createBackend();

  final TunnelBackend _backend;

  static TunnelBackend _createBackend() {
    if (kIsWeb) return _UnsupportedBackend();
    if (Platform.isAndroid) return MethodChannelBackend();
    if (Platform.isLinux) return LinuxHelperBackend();
    if (Platform.isWindows) return WindowsHelperBackend();
    if (Platform.isMacOS) return MacosHelperBackend();
    return _UnsupportedBackend();
  }

  /// Поддерживается ли нативный туннель на текущей платформе.
  static bool get isSupported {
    if (kIsWeb) return false;
    return Platform.isAndroid ||
        Platform.isLinux ||
        Platform.isWindows ||
        Platform.isMacOS;
  }

  /// Поддерживается ли раздельное туннелирование на текущей платформе.
  /// Пока — только Android.
  static bool get isSplitTunnelSupported {
    if (kIsWeb) return false;
    return Platform.isAndroid;
  }

  /// Установленные приложения для экрана раздельного туннелирования.
  Future<List<AppInfo>> listApps() => _backend.listApps();

  /// Иконка приложения PNG-байтами. `null`, если недоступна.
  Future<Uint8List?> appIcon(String packageName) =>
      _backend.appIcon(packageName);

  /// Текущая настройка раздельного туннелирования.
  Future<SplitTunnelConfig> splitTunnel() => _backend.getSplitTunnel();

  /// Сохраняет настройку раздельного туннелирования.
  Future<void> setSplitTunnel(SplitTunnelConfig config) =>
      _backend.setSplitTunnel(config);

  Stream<TunnelState> get stateStream => _backend.stateStream;

  /// Запрашивает разрешение системы на VPN. Возвращает `true`, если выдано.
  Future<bool> requestPermission() => _backend.requestPermission();

  /// Состояние соседних VPN в системе: чужой активный и постоянный (Always-on).
  ///
  /// На не-Android и при недоступности нативной стороны возвращает пустое
  /// значение: проверка — подсказка, а не блокировка.
  Future<VpnConflict> vpnConflict() => _backend.vpnConflict();

  /// Поднимает туннель по разобранному конфигу.
  ///
  /// Имя узла в `endpoint` резолвим заранее: ядро `amneziawg-go` принимает в
  /// UAPI только IP (`netip.ParseAddrPort`), имя хоста оно не понимает.
  Future<void> connect(VpnConfig config, {required String sessionName}) async {
    final endpoint = await _resolveEndpoint(config.endpoint);
    await _backend.connect(
      TunnelConnectRequest(
        config: buildAwgUserspaceConfig(config, endpointOverride: endpoint),
        address: config.address,
        dns: config.dns,
        allowedIps: config.allowedIps,
        mtu: config.mtu ?? 1280,
        sessionName: sessionName,
      ),
    );
  }

  /// Резолвит `host:port` в `ip:port`. При неудаче возвращает исходное значение.
  Future<String?> _resolveEndpoint(String endpoint) async {
    final trimmed = endpoint.trim();
    final colon = trimmed.lastIndexOf(':');
    if (colon <= 0) return null;
    final host = trimmed.substring(0, colon);
    final port = trimmed.substring(colon + 1);
    // Уже IP — резолв не нужен.
    if (InternetAddress.tryParse(host) != null) return trimmed;
    try {
      final addresses = await InternetAddress.lookup(host);
      final ipv4 = addresses.firstWhere(
        (a) => a.type == InternetAddressType.IPv4,
        orElse: () => addresses.first,
      );
      return '${ipv4.address}:$port';
    } catch (_) {
      return null;
    }
  }

  /// Опускает туннель.
  Future<void> disconnect() => _backend.disconnect();

  /// Текущее состояние.
  Future<TunnelState> currentState() => _backend.currentState();

  /// Имя активной сессии туннеля. `null`, если туннель опущен.
  Future<String?> sessionName() => _backend.sessionName();

  /// IP-адрес активного интерфейса туннеля. `null`, если туннель опущен.
  Future<String?> tunnelAddress() => _backend.tunnelAddress();

  /// Текущая статистика.
  Future<TunnelStats> stats() => _backend.stats();

  /// Освобождает ресурсы бэкенда.
  void dispose() => _backend.dispose();
}

/// Заглушка для платформ без нативной поддержки туннеля.
class _UnsupportedBackend implements TunnelBackend {
  @override
  Stream<TunnelState> get stateStream => const Stream<TunnelState>.empty();

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<VpnConflict> vpnConflict() async => const VpnConflict();

  @override
  bool get splitTunnelSupported => false;

  @override
  Future<List<AppInfo>> listApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName) async => null;

  @override
  Future<SplitTunnelConfig> getSplitTunnel() async => const SplitTunnelConfig();

  @override
  Future<void> setSplitTunnel(SplitTunnelConfig config) async {}

  @override
  Future<void> connect(TunnelConnectRequest request) =>
      throw UnsupportedError('Туннель не поддержан на этой платформе');

  @override
  Future<void> disconnect() async {}

  @override
  Future<TunnelState> currentState() async => TunnelState.down;

  @override
  Future<String?> sessionName() async => null;

  @override
  Future<String?> tunnelAddress() async => null;

  @override
  Future<TunnelStats> stats() async => const TunnelStats();

  @override
  void dispose() {}
}
