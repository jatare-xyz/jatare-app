import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../api/models.dart';
import 'awg_config.dart';

/// Состояние туннеля.
enum TunnelState { down, connecting, up, disconnecting }

/// Статистика туннеля: рукопожатие и трафик.
class TunnelStats {
  const TunnelStats({
    this.rxBytes = 0,
    this.txBytes = 0,
    this.lastHandshake,
  });

  final int rxBytes;
  final int txBytes;

  /// Время последнего рукопожатия. `null` — ещё не было.
  final DateTime? lastHandshake;

  factory TunnelStats.fromMap(Map<Object?, Object?> map) => TunnelStats(
        rxBytes: (map['rxBytes'] as num?)?.toInt() ?? 0,
        txBytes: (map['txBytes'] as num?)?.toInt() ?? 0,
        lastHandshake: map['lastHandshakeMs'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                (map['lastHandshakeMs'] as num).toInt(),
              ),
      );
}

/// Состояние соседних VPN в системе.
///
/// Нужно, чтобы заранее предупредить пользователя: если чужой VPN включён в
/// режиме «Always-on» (особенно с блокировкой соединений без VPN), наш туннель
/// поднять не получится.
class VpnConflict {
  const VpnConflict({
    this.otherVpnActive = false,
    this.alwaysOnOtherApp = false,
  });

  /// Сейчас поднят VPN-интерфейс другого приложения.
  final bool otherVpnActive;

  /// В настройках системы выбран постоянный VPN другого приложения.
  final bool alwaysOnOtherApp;

  /// Есть ли что сообщать пользователю.
  bool get hasConflict => otherVpnActive || alwaysOnOtherApp;
}

/// Мост к нативному AmneziaWG-туннелю (Android VpnService + amneziawg-go).
///
/// На Android реализован в Kotlin (`TunnelPlugin`), общается через
/// MethodChannel/EventChannel. На других платформах пока не поддержан —
/// методы бросают [UnsupportedError].
class JatareTunnel {
  JatareTunnel({MethodChannel? methodChannel, EventChannel? eventChannel})
      : _method = methodChannel ??
            const MethodChannel('xyz.jatare.app/tunnel'),
        _events = eventChannel ??
            const EventChannel('xyz.jatare.app/tunnel/events');

  final MethodChannel _method;
  final EventChannel _events;

  Stream<TunnelState> get stateStream => _events
      .receiveBroadcastStream()
      .map((event) => _stateFromName(event as String?))
      .handleError((_) {});

  /// Запрашивает разрешение системы на VPN. Возвращает `true`, если выдано.
  Future<bool> requestPermission() async {
    final granted = await _method.invokeMethod<bool>('requestPermission');
    return granted ?? false;
  }

  /// Состояние соседних VPN в системе: чужой активный и постоянный (Always-on).
  ///
  /// На не-Android и при недоступности нативной стороны возвращает пустое
  /// значение: проверка — подсказка, а не блокировка.
  Future<VpnConflict> vpnConflict() async {
    try {
      final map = await _method
          .invokeMethod<Map<Object?, Object?>>('getVpnStatus');
      if (map == null) return const VpnConflict();
      return VpnConflict(
        otherVpnActive: map['otherVpnActive'] as bool? ?? false,
        alwaysOnOtherApp: map['alwaysOnOtherApp'] as bool? ?? false,
      );
    } catch (_) {
      return const VpnConflict();
    }
  }

  /// Поднимает туннель по разобранному конфигу.
  ///
  /// Имя узла в `endpoint` резолвим заранее: ядро `amneziawg-go` принимает в
  /// UAPI только IP (`netip.ParseAddrPort`), имя хоста оно не понимает.
  Future<void> connect(VpnConfig config, {required String sessionName}) async {
    final endpoint = await _resolveEndpoint(config.endpoint);
    await _method.invokeMethod<void>('connect', {
      'config': buildAwgUserspaceConfig(config, endpointOverride: endpoint),
      'address': config.address,
      'dns': config.dns,
      'allowedIps': config.allowedIps,
      'mtu': config.mtu ?? 1280,
      'sessionName': sessionName,
    });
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
  Future<void> disconnect() async {
    await _method.invokeMethod<void>('disconnect');
  }

  /// Текущее состояние.
  Future<TunnelState> currentState() async {
    final name = await _method.invokeMethod<String>('getState');
    return _stateFromName(name);
  }

  /// Имя активной сессии туннеля. `null`, если туннель опущен.
  Future<String?> sessionName() =>
      _method.invokeMethod<String>('getSessionName');

  /// Текущая статистика.
  Future<TunnelStats> stats() async {
    final map = await _method.invokeMethod<Map<Object?, Object?>>('getStats');
    return map == null ? const TunnelStats() : TunnelStats.fromMap(map);
  }

  TunnelState _stateFromName(String? name) {
    switch (name) {
      case 'up':
        return TunnelState.up;
      case 'connecting':
        return TunnelState.connecting;
      case 'disconnecting':
        return TunnelState.disconnecting;
      default:
        return TunnelState.down;
    }
  }
}
