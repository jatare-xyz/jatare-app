/// Бэкенд туннеля для Android: MethodChannel/EventChannel к нативному слою.
///
/// Нативный слой — Kotlin (`TunnelPlugin`), который управляет `VpnService` и
/// ядром `amneziawg-go` через JNI.
library;

import 'package:flutter/services.dart';

import 'split_tunnel.dart';
import 'tunnel_backend.dart';
import 'tunnel_types.dart';

class MethodChannelBackend implements TunnelBackend {
  MethodChannelBackend({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  })  : _method = methodChannel ??
            const MethodChannel('xyz.jatare.app/tunnel'),
        _events = eventChannel ??
            const EventChannel('xyz.jatare.app/tunnel/events');

  final MethodChannel _method;
  final EventChannel _events;

  @override
  Stream<TunnelState> get stateStream => _events
      .receiveBroadcastStream()
      .map((event) => _stateFromName(event as String?))
      .handleError((_) {});

  @override
  Future<bool> requestPermission() async {
    final granted = await _method.invokeMethod<bool>('requestPermission');
    return granted ?? false;
  }

  @override
  Future<VpnConflict> vpnConflict() async {
    try {
      final map =
          await _method.invokeMethod<Map<Object?, Object?>>('getVpnStatus');
      if (map == null) return const VpnConflict();
      return VpnConflict(
        otherVpnActive: map['otherVpnActive'] as bool? ?? false,
        alwaysOnOtherApp: map['alwaysOnOtherApp'] as bool? ?? false,
      );
    } catch (_) {
      return const VpnConflict();
    }
  }

  @override
  Future<void> connect(TunnelConnectRequest request) async {
    await _method.invokeMethod<void>('connect', {
      'config': request.config,
      'address': request.address,
      'dns': request.dns,
      'allowedIps': request.allowedIps,
      'mtu': request.mtu,
      'sessionName': request.sessionName,
    });
  }

  @override
  Future<void> disconnect() async {
    await _method.invokeMethod<void>('disconnect');
  }

  @override
  Future<TunnelState> currentState() async {
    final name = await _method.invokeMethod<String>('getState');
    return _stateFromName(name);
  }

  @override
  Future<String?> sessionName() =>
      _method.invokeMethod<String>('getSessionName');

  @override
  Future<String?> tunnelAddress() =>
      _method.invokeMethod<String>('getTunnelAddress');

  @override
  Future<TunnelStats> stats() async {
    final map = await _method.invokeMethod<Map<Object?, Object?>>('getStats');
    return map == null ? const TunnelStats() : TunnelStats.fromMap(map);
  }

  @override
  bool get splitTunnelSupported => true;

  @override
  Future<List<AppInfo>> listApps() async {
    final list = await _method.invokeMethod<List<Object?>>('listApps');
    if (list == null) return const [];
    return [
      for (final item in list)
        if (item is Map) AppInfo.fromMap(item.cast<Object?, Object?>()),
    ];
  }

  @override
  Future<Uint8List?> appIcon(String packageName) async {
    final bytes =
        await _method.invokeMethod<Uint8List>('getAppIcon', {'package': packageName});
    return bytes;
  }

  @override
  Future<SplitTunnelConfig> getSplitTunnel() async {
    final map =
        await _method.invokeMethod<Map<Object?, Object?>>('getSplitTunnel');
    return map == null ? const SplitTunnelConfig() : SplitTunnelConfig.fromMap(map);
  }

  @override
  Future<void> setSplitTunnel(SplitTunnelConfig config) async {
    await _method.invokeMethod<void>('setSplitTunnel', config.toMap());
  }

  @override
  void dispose() {}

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
