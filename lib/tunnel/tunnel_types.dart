/// Общие типы слоя туннеля, не зависящие от платформы.
///
/// Их используют и фасад [JatareTunnel], и платформенные бэкенды (Android
/// MethodChannel, Linux helper), и UI (`TunnelController`).
library;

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

/// Параметры подключения, передаваемые платформенному бэкенду.
///
/// [config] — уже собранная UAPI-строка для ядра (см. [buildAwgUserspaceConfig]),
/// [address] — адрес интерфейса в CIDR (`10.8.3.3/32`), [allowedIps] — маршруты.
class TunnelConnectRequest {
  const TunnelConnectRequest({
    required this.config,
    required this.address,
    required this.dns,
    required this.allowedIps,
    required this.mtu,
    required this.sessionName,
  });

  final String config;
  final String address;
  final List<String> dns;
  final List<String> allowedIps;
  final int mtu;
  final String sessionName;
}

/// Ошибка поднятия туннеля с готовым для пользователя сообщением.
class TunnelException implements Exception {
  TunnelException(this.message);

  final String message;

  @override
  String toString() => 'TunnelException: $message';
}
