/// Бэкенд туннеля для Windows.
///
/// TUN-устройство (Wintun) и настройка маршрутов/DNS требуют прав
/// администратора, поэтому работа с туннелем вынесена в отдельный
/// привилегированный helper (`native/helper-windows`). Основной режим — **служба
/// Windows** (`jatare-helper`, LocalSystem, автозапуск), которая живёт постоянно
/// и слушает Unix-сокет `%ProgramData%\Jatare\tunnel.sock`.
///
/// Приложение (GUI) подключается к сокету от имени обычного пользователя —
/// **пароль не спрашивается**. Служба устанавливается один раз: при первом
/// подключении, если сокета нет, приложение повышает права через UAC
/// (PowerShell `Start-Process -Verb RunAs`) и запускает `jatare-helper
/// install-service`.
///
/// Протокол обмена — построчный JSON, тот же, что и на Linux
/// (`native/helper-linux`): `up`/`down`/`stats`/`state`/`quit`. Транспорт — тот
/// же Unix-сокет, поэтому Dart-сторона во многом повторяет
/// [LinuxHelperBackend].
///
/// Есть и fallback без службы: helper запускается напрямую и общается по
/// stdin/stdout (годится для отладки; для создания TUN всё равно нужны права
/// администратора — приложение тогда должно быть запущено с повышенными
/// правами).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'split_tunnel.dart';
import 'tunnel_backend.dart';
import 'tunnel_types.dart';

class WindowsHelperBackend implements TunnelBackend {
  WindowsHelperBackend({
    String? helperPath,
    String? socketPath,
    bool? serviceAvailable,
  })  : _helperOverride = helperPath,
        _socketPath = socketPath ?? defaultSocketPath,
        _serviceAvailableOverride = serviceAvailable;

  /// Явный путь к helper'у (тесты, нестандартная установка).
  final String? _helperOverride;
  final String _socketPath;

  /// Явный ответ на вопрос «есть ли служба» (тесты). Если `null` — определяем
  /// по наличию сокета.
  final bool? _serviceAvailableOverride;

  /// Проверяли ли уже установку службы в этой сессии.
  bool _installChecked = false;

  /// Текущий транспорт к helper'у. `null` — ещё не установлен.
  _Transport? _transport;

  /// Транспорт через сокет службы активен (а не fallback через процесс).
  bool _viaSocket = false;

  final StreamController<TunnelState> _states =
      StreamController<TunnelState>.broadcast();

  /// Ожидающий ответа запрос: helper обрабатывает команды по одной.
  Completer<Map<String, dynamic>>? _pending;

  TunnelState _state = TunnelState.down;
  String? _sessionName;
  String? _tunnelAddress;

  @override
  Stream<TunnelState> get stateStream => _states.stream;

  @override
  Future<bool> requestPermission() async {
    // На Windows «разрешение» — это либо подключение к службе (пароля нет),
    // либо разовое подтверждение UAC при установке службы. Поднимаем транспорт
    // заранее: если пользователь отклонит запрос или helper недоступен, бросаем
    // [TunnelException] с понятным текстом.
    await _ensureStarted();
    return true;
  }

  @override
  Future<VpnConflict> vpnConflict() async {
    // Windows позволяет несколько TUN-интерфейсов и не имеет Android-модели
    // «один VPN на систему» в том же виде — отдельного конфликта нет.
    return const VpnConflict();
  }

  // Раздельного туннелирования на Windows пока нет (задел на будущее).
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
  Future<void> connect(TunnelConnectRequest request) async {
    _setState(TunnelState.connecting);
    try {
      await _ensureStarted();
      await _send({
        'cmd': 'up',
        'ifname': 'Jatare',
        'config': request.config,
        'addresses': [request.address],
        'dns': request.dns,
        'routes': request.allowedIps,
        'mtu': request.mtu,
        'sessionName': request.sessionName,
      });
      _sessionName = request.sessionName;
      _tunnelAddress = request.address;
      _setState(TunnelState.up);
    } on TunnelException catch (e) {
      _setState(TunnelState.down);
      throw TunnelException(_friendlyError(e.message));
    } catch (e) {
      _setState(TunnelState.down);
      rethrow;
    }
  }

  /// Поясняет типовую ошибку прав. Если служба не поднята, helper запускается
  /// без прав администратора и падает при создании TUN с «Access is denied» —
  /// вместо сырого текста подсказываем, что делать.
  String _friendlyError(String message) =>
      windowsFriendlyError(message, viaSocket: _viaSocket);

  @override
  Future<void> disconnect() async {
    _setState(TunnelState.disconnecting);
    try {
      // Транспорта может не быть (старт приложения), а туннель — поднят
      // службой. Пробуем подключиться к сокету, чтобы корректно опустить его.
      if (_transport == null) {
        await _trySocket();
      }
      if (_transport != null) {
        await _send({'cmd': 'down'});
      }
    } catch (_) {
      // Служба могла быть недоступна — всё равно показываем «отключено».
    } finally {
      _sessionName = null;
      _tunnelAddress = null;
      _setState(TunnelState.down);
    }
  }

  @override
  Future<TunnelState> currentState() async {
    // Если транспорта ещё нет (старт приложения), но служба слушает сокет —
    // подключаемся, чтобы узнать состояние: туннель мог остаться поднятым,
    // пока GUI перезапускали.
    if (_transport == null) {
      await _trySocket();
    }
    if (_transport != null && _transport!.isConnected) {
      try {
        final reply = await _send({'cmd': 'state'});
        final name = reply['sessionName'] as String?;
        if (name != null && name.isNotEmpty) _sessionName = name;
        final address = reply['tunnelAddress'] as String?;
        if (address != null && address.isNotEmpty) _tunnelAddress = address;
        final state = _stateFromName(reply['state'] as String?);
        _state = state;
        if (state == TunnelState.down) {
          _sessionName = null;
          _tunnelAddress = null;
        }
        return state;
      } catch (_) {
        // Транспорт отвалился — сообщаем «down».
      }
    }
    return _state;
  }

  @override
  Future<String?> sessionName() async => _sessionName;

  @override
  Future<String?> tunnelAddress() async => _tunnelAddress;

  @override
  Future<TunnelStats> stats() async {
    if (_transport == null || !_transport!.isConnected) {
      return const TunnelStats();
    }
    try {
      final reply = await _send({'cmd': 'stats'});
      return TunnelStats(
        rxBytes: (reply['rxBytes'] as num?)?.toInt() ?? 0,
        txBytes: (reply['txBytes'] as num?)?.toInt() ?? 0,
        lastHandshake: (reply['lastHandshakeMs'] as num?) == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(
                (reply['lastHandshakeMs'] as num).toInt(),
              ),
      );
    } catch (_) {
      return const TunnelStats();
    }
  }

  @override
  void dispose() {
    final transport = _transport;
    _transport = null;
    if (transport != null) {
      // Закрываем транспорт, но НЕ просим helper опустить туннель: в режиме
      // службы туннель должен переживать закрытие GUI.
      unawaited(transport.close());
    }
    unawaited(_states.close());
  }

  // --- Установление транспорта ---

  /// Поднимает транспорт к helper'у, если его ещё нет.
  ///
  /// Порядок: сокет службы → установка/запуск службы (UAC) → fallback через
  /// stdin/stdout.
  Future<void> _ensureStarted() async {
    if (_transport != null && _transport!.isConnected) return;

    // 1. Служба уже запущена — подключаемся к сокету (пароля нет).
    if (await _connectAndVerifySocket()) return;

    // 2. Службы нет — ставим её (один раз за установку, через UAC) и пробуем
    //    подключиться снова (службе нужно мгновение, чтобы открыть сокет).
    if (_serviceAvailable()) {
      await _installService();
      if (await _connectWithRetry()) return;
    }

    // 3. Fallback: запускаем helper напрямую (stdin/stdout). Для создания TUN
    //    приложение должно быть запущено с правами администратора.
    await _startProcess();
  }

  /// Есть ли служба на этой системе (тесты могут переопределить).
  bool _serviceAvailable() {
    final override = _serviceAvailableOverride;
    if (override != null) return override;
    // Признак — наличие сокета службы; если его нет, ставим службу.
    return true;
  }

  /// Устанавливает службу через UAC (PowerShell `Start-Process -Verb RunAs`).
  /// Пароль спрашивается один раз; при отказе бросаем понятную ошибку.
  Future<void> _installService() async {
    if (_installChecked) return;
    _installChecked = true;

    final helper = await _resolveHelper();
    final powershell = _powershellPath();
    if (powershell == null) {
      throw TunnelException(
        'Не найден PowerShell — установить компонент туннеля нельзя.',
      );
    }

    // Start-Process -Verb RunAs показывает диалог UAC; -Wait ждёт завершения
    // установки. Если пользователь отклонит запрос, процесс вернёт ненулевой
    // код (или PowerShell выбросит ошибку).
    final script = '\$ErrorActionPreference = "Stop"; '
        'Start-Process -FilePath \'${_psQuote(helper)}\' '
        '-ArgumentList \'install-service\' -Verb RunAs -Wait';

    try {
      final result = await Process.run(
        powershell,
        ['-NoProfile', '-NonInteractive', '-Command', script],
      );
      if (result.exitCode != 0) {
        final detail = (result.stderr as String).trim();
        throw TunnelException(
          detail.isEmpty
              ? 'Не удалось установить компонент туннеля (UAC отклонён?).'
              : 'Не удалось установить компонент туннеля: $detail',
        );
      }
    } on TunnelException {
      rethrow;
    } catch (e) {
      throw TunnelException('Не удалось установить компонент туннеля: $e');
    }
  }

  /// Экранирует одиночные кавычки для PowerShell.
  String _psQuote(String value) => value.replaceAll("'", "''");

  String? _powershellPath() {
    for (final candidate in const [
      r'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe',
      r'C:\Windows\SysWOW64\WindowsPowerShell\v1.0\powershell.exe',
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  /// Подключается к сокету и проверяет, что служба отвечает.
  Future<bool> _connectAndVerifySocket() async {
    if (!await _trySocket()) return false;
    try {
      await _send({'cmd': 'state'}).timeout(const Duration(seconds: 10));
      return true;
    } catch (_) {
      _closeTransport();
      return false;
    }
  }

  /// Подключается к сокету с несколькими попытками: сразу после установки
  /// службе нужно мгновение, чтобы открыть сокет.
  Future<bool> _connectWithRetry() async {
    for (var attempt = 0; attempt < 10; attempt++) {
      if (await _connectAndVerifySocket()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  /// Пробует подключиться к сокету службы.
  Future<bool> _trySocket() async {
    try {
      final socket = await Socket.connect(
        InternetAddress(_socketPath, type: InternetAddressType.unix),
        0,
        timeout: const Duration(seconds: 2),
      );
      _useSocket(socket);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Устанавливает транспорт-сокет и подписывается на строки.
  void _useSocket(Socket socket) {
    _closeTransport();
    final transport = _SocketTransport(socket);
    _transport = transport;
    _viaSocket = true;
    transport.lines.listen(
      _onLine,
      onError: (_) {},
      onDone: () => _onTransportClosed(transport),
    );
  }

  /// Запускает helper напрямую (fallback, stdin/stdout) и проверяет ответ.
  Future<void> _startProcess() async {
    final helper = await _resolveHelper();

    final Process process;
    try {
      process = await Process.start(helper, const [], mode: ProcessStartMode.normal);
    } catch (e) {
      throw TunnelException('Не удалось запустить туннель: $e');
    }

    _closeTransport();
    final transport = _ProcessTransport(process);
    _transport = transport;
    _viaSocket = false;
    transport.lines.listen(
      _onLine,
      onError: (_) {},
      onDone: () => _onTransportClosed(transport),
    );
    transport.stderrLines.listen(transport.addStderr, onError: (_) {});

    try {
      await _send({'cmd': 'state'}).timeout(const Duration(seconds: 60));
    } on TimeoutException {
      _killTransport();
      throw TunnelException('Истекло время ожидания ответа туннеля.');
    } on TunnelException {
      final message = _startFailureMessage(transport);
      _killTransport();
      throw TunnelException(message);
    }
  }

  String _startFailureMessage(_ProcessTransport transport) {
    final detail = transport.stderrTail.join('\n').trim();
    if (detail.isNotEmpty) return 'Не удалось поднять туннель: $detail';
    return 'Не удалось поднять туннель. Запустите приложение от имени '
        'администратора или установите службу туннеля.';
  }

  // --- Обмен с helper ---

  /// Ответ helper построчно: разбираем JSON и отдаём ожидающему запросу.
  void _onLine(String line) {
    if (line.trim().isEmpty) return;
    Map<String, dynamic> json;
    try {
      json = jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final pending = _pending;
    if (pending != null && !pending.isCompleted) {
      _pending = null;
      pending.complete(json);
    }
  }

  /// Транспорт закрылся (EOF): сбрасываем его. Если был поднят туннель —
  /// сообщаем UI «down».
  void _onTransportClosed(_Transport transport) {
    if (!identical(_transport, transport)) return;
    _transport = null;
    _viaSocket = false;
    _sessionName = null;
    _tunnelAddress = null;
    _setState(TunnelState.down);
    _failPending('Соединение с туннелем закрыто.');
  }

  /// Завершает ожидающий запрос ошибкой-значением (см. [_send]).
  void _failPending(String message) {
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete({'ok': false, 'error': message});
    }
  }

  /// Отправляет команду и ждёт ответа.
  Future<Map<String, dynamic>> _send(Map<String, Object?> command) async {
    final transport = _transport;
    if (transport == null || !transport.isConnected) {
      throw TunnelException('Туннель не запущен.');
    }
    if (_pending != null) {
      throw TunnelException('Предыдущая команда ещё выполняется.');
    }

    final completer = Completer<Map<String, dynamic>>();
    _pending = completer;
    try {
      await transport.write(jsonEncode(command));
    } catch (e) {
      _failPending('Не удалось отправить команду туннелю: $e');
    }

    final reply = await completer.future;
    if (reply['ok'] != true) {
      throw TunnelException(
        reply['error'] as String? ?? 'Туннель сообщил об ошибке.',
      );
    }
    return reply;
  }

  void _killTransport() {
    _closeTransport();
  }

  void _closeTransport() {
    final transport = _transport;
    _transport = null;
    _viaSocket = false;
    if (transport != null) {
      unawaited(transport.close());
    }
  }

  void _setState(TunnelState next) {
    if (_state == next) return;
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }

  /// Ищет helper туннеля. Порядок:
  ///  1) явный путь (тесты, нестандартная установка);
  ///  2) рядом с исполняемым файлом приложения (бандл);
  ///  3) системная установка `%ProgramFiles%\Jatare\jatare-helper.exe`.
  Future<String> _resolveHelper() async {
    final override = _helperOverride;
    if (override != null) {
      if (!File(override).existsSync()) {
        throw TunnelException('Не найден компонент туннеля: $override');
      }
      return override;
    }

    final local = _defaultHelperPath();
    if (File(local).existsSync()) return local;
    if (File(systemHelperPath).existsSync()) return systemHelperPath;
    throw TunnelException('Не найден компонент туннеля: $local');
  }

  /// Путь к helper'у рядом с исполняемым файлом приложения (в бандле).
  static String _defaultHelperPath() {
    final dir = File(Platform.resolvedExecutable).parent.path;
    return '$dir\\$helperFileName';
  }

  /// Системный путь helper'а (куда его кладёт установка службы).
  static String get systemHelperPath {
    final base = Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
    return '$base\\Jatare\\$helperFileName';
  }

  static const String helperFileName = 'jatare-helper.exe';

  /// Сокет службы туннеля (`%ProgramData%\Jatare\tunnel.sock`).
  static String get defaultSocketPath {
    final base = Platform.environment['ProgramData'] ?? r'C:\ProgramData';
    return '$base\\Jatare\\tunnel.sock';
  }

  /// Имя службы в SCM.
  static const String serviceName = 'jatare-helper';

  /// Транспорт через сокет активен (а не fallback через процесс).
  bool get isViaSocket => _viaSocket;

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

/// Поясняет типовую ошибку прав при поднятии туннеля.
///
/// Если служба не поднята (`viaSocket == false`), helper запускается без прав
/// администратора и падает при создании TUN с `ERROR_ACCESS_DENIED`
/// («Access is denied»). В этом случае к сырому тексту добавляем подсказку.
/// Чистая функция — покрыта тестами.
String windowsFriendlyError(String message, {required bool viaSocket}) {
  final denied = message.contains('Access is denied') ||
      message.contains('отказано в доступе');
  if (!denied || viaSocket) return message;
  return 'Не удалось поднять туннель: служба Jatare не запущена, а без неё '
      'нужны права администратора. Переустановите приложение или запустите '
      'его от имени администратора.\n($message)';
}

/// Транспорт к helper'у: сокет службы или процесс (fallback).
abstract class _Transport {
  Stream<String> get lines;
  Stream<String> get stderrLines;
  Future<void> write(String line);
  Future<void> close();
  bool get isConnected;
}

/// Транспорт через Unix-сокет службы.
class _SocketTransport implements _Transport {
  _SocketTransport(this._socket);

  final Socket _socket;
  bool _closed = false;

  @override
  Stream<String> get lines => _socket
      .cast<List<int>>()
      .transform(utf8.decoder)
      .transform(const LineSplitter());

  @override
  Stream<String> get stderrLines => const Stream<String>.empty();

  @override
  bool get isConnected => !_closed;

  @override
  Future<void> write(String line) async {
    _socket.writeln(line);
    await _socket.flush();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _socket.close();
    } catch (_) {
      // Сокет уже закрыт.
    }
  }
}

/// Транспорт через процесс helper'а (запущенный напрямую).
class _ProcessTransport implements _Transport {
  _ProcessTransport(this._process);

  final Process _process;
  bool _closed = false;

  /// Последние строки stderr — для диагностики сбоев запуска.
  final List<String> stderrTail = [];

  void addStderr(String line) {
    if (line.trim().isEmpty) return;
    stderrTail.add(line);
    if (stderrTail.length > 10) stderrTail.removeAt(0);
  }

  @override
  Stream<String> get lines =>
      _process.stdout.transform(utf8.decoder).transform(const LineSplitter());

  @override
  Stream<String> get stderrLines =>
      _process.stderr.transform(utf8.decoder).transform(const LineSplitter());

  @override
  bool get isConnected => !_closed;

  @override
  Future<void> write(String line) async {
    _process.stdin.writeln(line);
    await _process.stdin.flush();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      _process.stdin.writeln(jsonEncode({'cmd': 'quit'}));
      await _process.stdin.flush();
      await _process.stdin.close();
    } catch (_) {
      // Поток уже закрыт.
    }
    _process.kill();
  }
}
