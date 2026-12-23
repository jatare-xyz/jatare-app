import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analytics/analytics.dart';
import '../api/models.dart';
import '../tunnel/jatare_tunnel.dart';
import 'analytics.dart';
import 'session.dart';
import 'servers.dart';

export '../tunnel/tunnel_types.dart'
    show TunnelState, TunnelStats, VpnConflict, TunnelException;

/// Обёртка над нативным туннелем.
final tunnelProvider = Provider<JatareTunnel>((ref) {
  final tunnel = JatareTunnel();
  ref.onDispose(tunnel.dispose);
  return tunnel;
});

/// Состояние подключения и статистика.
class TunnelStatus {
  const TunnelStatus({
    this.state = TunnelState.down,
    this.stats = const TunnelStats(),
    this.error,
    this.activeConfig,
    this.sessionName,
    this.tunnelAddress,
  });

  final TunnelState state;
  final TunnelStats stats;
  final String? error;
  final VpnConfig? activeConfig;

  /// Имя активной сессии. Может быть известно и без полного конфига — например,
  /// когда приложение перезапустили, а туннель остался поднятым системой.
  final String? sessionName;

  /// IP-адрес активного интерфейса туннеля (`10.8.3.3/32`). Известен, пока
  /// туннель поднят; после перезапуска приложения восстанавливается от
  /// нативного слоя.
  final String? tunnelAddress;

  bool get isUp => state == TunnelState.up;
  bool get isBusy =>
      state == TunnelState.connecting || state == TunnelState.disconnecting;

  /// Подпись сервера под кнопкой: полный конфиг, иначе имя сессии.
  String? get serverLabel =>
      activeConfig?.server.displayFullTitle ?? sessionName;

  /// IP-адрес интерфейса туннеля: из полного конфига, иначе — сохранённый
  /// нативным слоем. `null`, если неизвестен или туннель опущен.
  String? get address => activeConfig?.address ?? tunnelAddress;

  TunnelStatus copyWith({
    TunnelState? state,
    TunnelStats? stats,
    String? error,
    bool clearError = false,
    VpnConfig? activeConfig,
    bool clearConfig = false,
    String? sessionName,
    bool clearSessionName = false,
    String? tunnelAddress,
    bool clearTunnelAddress = false,
  }) =>
      TunnelStatus(
        state: state ?? this.state,
        stats: stats ?? this.stats,
        error: clearError ? null : (error ?? this.error),
        activeConfig: clearConfig ? null : (activeConfig ?? this.activeConfig),
        sessionName: clearSessionName
            ? null
            : (sessionName ?? this.sessionName),
        tunnelAddress: clearTunnelAddress
            ? null
            : (tunnelAddress ?? this.tunnelAddress),
      );
}

/// Управляет жизненным циклом туннеля: подключение, отключение, статистика.
class TunnelController extends Notifier<TunnelStatus> {
  Timer? _statsTimer;
  StreamSubscription<TunnelState>? _stateSub;

  @override
  TunnelStatus build() {
    // Нативные события состояния: если систему опустила туннель (Always-on
    // выключили, сервис остановили), UI должен узнать об этом. А если туннель
    // поднят — узнаём, что подключение живо.
    _stateSub = ref.read(tunnelProvider).stateStream.listen((nativeState) {
      _onNativeState(nativeState);
    });
    ref.onDispose(() {
      _statsTimer?.cancel();
      _stateSub?.cancel();
    });
    // Приложение могло быть выгружено из памяти, пока туннель оставался
    // поднятым. Сверяемся с нативным слоем, чтобы не показывать «Не подключено»
    // при работающем соединении.
    unawaited(_restoreFromNative());
    return const TunnelStatus();
  }

  /// Синхронизирует состояние с нативным слоем при старте контроллера.
  Future<void> _restoreFromNative() async {
    final tunnel = _tunnel;
    try {
      final nativeState = await tunnel.currentState();
      if (nativeState == TunnelState.up) {
        final name = await tunnel.sessionName();
        final address = await tunnel.tunnelAddress();
        final stats = await tunnel.stats();
        state = state.copyWith(
          state: TunnelState.up,
          stats: stats,
          sessionName: name,
          tunnelAddress: address,
        );
        _startStats();
      } else if (nativeState == TunnelState.down &&
          state.state != TunnelState.down) {
        state = const TunnelStatus(state: TunnelState.down);
      }
    } catch (_) {
      // Нативная сторона недоступна (не Android) — оставляем состояние down.
    }
  }

  /// Реакция на событие состояния из нативного слоя.
  void _onNativeState(TunnelState nativeState) {
    if (nativeState == TunnelState.down) {
      if (state.state != TunnelState.down) {
        _statsTimer?.cancel();
        state = const TunnelStatus(state: TunnelState.down);
      }
      return;
    }
    if (nativeState == TunnelState.up && !state.isUp) {
      // Туннель поднят нативно, но UI об этом не знал (например, после
      // перезапуска приложения). Восстанавливаем состояние и статистику.
      unawaited(_restoreFromNative());
    }
  }

  JatareTunnel get _tunnel => ref.read(tunnelProvider);

  /// Подключается к выбранному серверу: получает конфиг и поднимает туннель.
  Future<void> connect() async {
    final api = ref.read(apiProvider);
    if (api == null) {
      state = state.copyWith(error: 'Нужно войти в аккаунт');
      return;
    }

    final analytics = ref.read(analyticsProvider);
    final server = ref.read(selectedServerProvider);
    final startedAt = DateTime.now();
    state = state.copyWith(state: TunnelState.connecting, clearError: true);

    final tunnel = _tunnel;
    try {
      final granted = await tunnel.requestPermission();
      if (!granted) {
        analytics.event(
          AnalyticsEventName.connectFailed,
          props: {
            if (server != null) 'server_id': server.id,
            'reason': 'permission_denied',
          },
        );
        state = state.copyWith(
          state: TunnelState.down,
          error: 'Разрешение на VPN не выдано',
        );
        return;
      }

      final config = await api.issueConfig(serverId: server?.id);

      if (!config.isComplete) {
        analytics.event(
          AnalyticsEventName.connectFailed,
          props: {
            if (server != null) 'server_id': server.id,
            'reason': 'no_conf',
          },
        );
        state = state.copyWith(
          state: TunnelState.down,
          error: 'Конфиг неполный. Перевыпустите ключ.',
        );
        return;
      }

      await tunnel.connect(config, sessionName: config.server.displayFullTitle);
      state = state.copyWith(
        state: TunnelState.up,
        activeConfig: config,
        sessionName: config.server.displayFullTitle,
        tunnelAddress: config.address,
      );
      analytics.event(
        AnalyticsEventName.connectSuccess,
        props: {
          'server_id': config.server.id,
          'server_name': config.server.name,
          'is_cascade': config.server.isCascade,
          'duration_ms': DateTime.now().difference(startedAt).inMilliseconds,
        },
      );
      _startStats();
    } catch (e) {
      analytics.event(
        AnalyticsEventName.connectFailed,
        props: {
          if (server != null) 'server_id': server.id,
          'reason': _reasonCode(e),
        },
      );
      state = state.copyWith(
        state: TunnelState.down,
        error: _humanError(e),
      );
    }
  }

  /// Опускает туннель.
  Future<void> disconnect() async {
    final wasUp = state.isUp;
    state = state.copyWith(state: TunnelState.disconnecting);
    _statsTimer?.cancel();
    try {
      await _tunnel.disconnect();
    } finally {
      state = const TunnelStatus(state: TunnelState.down);
    }
    if (wasUp) {
      ref.read(analyticsProvider).event(AnalyticsEventName.disconnect);
    }
  }

  void _startStats() {
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (state.state != TunnelState.up) return;
      try {
        final stats = await _tunnel.stats();
        state = state.copyWith(stats: stats);
      } catch (_) {
        // Игнорируем разовые сбои опроса статистики.
      }
    });
  }

  String _humanError(Object e) {
    final text = e.toString();
    if (text.contains('no_subscription')) return 'Нужна активная подписка';
    if (text.contains('server_full')) return 'На сервере нет свободных мест';
    if (text.contains('no_servers')) return 'Нет доступных серверов';
    if (text.contains('server_error')) return 'Сервер временно не отвечает';
    if (e is TunnelException) return e.message;
    if (text.contains('TunnelException')) {
      return text.replaceFirst('TunnelException: ', '');
    }
    if (text.contains('ApiException')) {
      final match = RegExp(r'message: (.*)\)').firstMatch(text);
      return match?.group(1) ?? 'Не удалось подключиться';
    }
    return 'Не удалось подключиться';
  }

  /// Машинный код причины сбоя для аналитики (без свободного текста).
  String _reasonCode(Object e) {
    final text = e.toString();
    for (final code in const [
      'no_subscription', 'server_full', 'server_error', 'no_servers',
      'permission_denied', 'conflict', 'timeout', 'cancelled',
    ]) {
      if (text.contains(code)) return code;
    }
    return 'unknown';
  }
}

/// Провайдер состояния туннеля.
final tunnelControllerProvider =
    NotifierProvider<TunnelController, TunnelStatus>(TunnelController.new);
