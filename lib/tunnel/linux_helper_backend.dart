/// Бэкенд туннеля для Linux.
///
/// TUN-устройство и настройка маршрутов требуют прав root, поэтому работа с
/// туннелем вынесена в отдельный привилегированный helper
/// (`native/helper-linux`). Есть два способа до него дотянуться:
///
///  1. **Unix-сокет демона** (основной). Helper запущен системным сервисом
///     systemd (`jatare-helper.service`, root) и живёт постоянно, слушая
///     `/run/jatare/tunnel.sock`. Приложение подключается к сокету от имени
///     пользователя — **пароль не спрашивается**. Доступ решает демон по
///     `SO_PEERCRED` (UID в списке разрешённых, записан при установке).
///  2. **Процесс через `pkexec`** (fallback). Если systemd нет (или сервис не
///     установлен), приложение запускает helper напрямую через `pkexec`:
///     пользователь один раз подтверждает пароль, helper держит туннель и
///     живёт, пока открыт stdin (при закрытии приложения — EOF и сворачивание).
///
/// Протокол в обоих случаях один — построчный JSON (`up`/`down`/`stats`/
/// `state`/`quit`). Отличается только транспорт (сокет или stdin/stdout).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'split_tunnel.dart';
import 'tunnel_backend.dart';
import 'tunnel_types.dart';

class LinuxHelperBackend implements TunnelBackend {
  LinuxHelperBackend({
    String? helperPath,
    String? pkexecPath,
    String? socketPath,
    String? systemctlPath,
    bool? systemdAvailable,
  })  : _helperOverride = helperPath,
        _pkexecPath = pkexecPath ?? _defaultPkexecPath(),
        _socketPath = socketPath ?? defaultSocketPath,
        _systemctlOverride = systemctlPath,
        _systemdOverride = systemdAvailable;

  /// Явный путь к helper'у (тесты, нестандартная установка). Если задан —
  /// используется как есть, без поиска и авто-установки.
  final String? _helperOverride;
  final String _pkexecPath;
  final String _socketPath;
  final String? _systemctlOverride;

  /// Явный ответ на вопрос «есть ли systemd» (тесты). Если `null` — определяем
  /// по наличию `/run/systemd/system`.
  final bool? _systemdOverride;

  /// Проверяли ли уже авто-установку helper'а в этой сессии.
  bool _installChecked = false;

  /// Текущий транспорт к helper'у. `null` — ещё не установлен.
  _Transport? _transport;

  /// Транспорт через сокет демона активен (а не fallback через pkexec).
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
    // На Linux «разрешение» — это либо подключение к демону (пароля нет),
    // либо подтверждение polkit при запуске helper'а через pkexec. Поднимаем
    // транспорт заранее: если пользователь отклонит запрос или helper
    // недоступен, бросаем [TunnelException] с понятным текстом.
    await _ensureStarted();
    return true;
  }

  @override
  Future<VpnConflict> vpnConflict() async {
    // На Linux одновременно можно поднять несколько TUN-интерфейсов, поэтому
    // отдельного конфликта «чужой VPN» нет — проверка это подсказка, а не
    // блокировка.
    return const VpnConflict();
  }

  // Раздельного туннелирования на Linux пока нет (задел на будущее).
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
        'ifname': 'jatare0',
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
    } catch (e) {
      _setState(TunnelState.down);
      rethrow;
    }
  }

  @override
  Future<void> disconnect() async {
    _setState(TunnelState.disconnecting);
    try {
      // Транспорта может не быть (старт приложения), а туннель — поднят
      // демоном. Пробуем подключиться к сокету, чтобы корректно опустить его.
      if (_transport == null) {
        await _trySocket();
      }
      if (_transport != null) {
        await _send({'cmd': 'down'});
      }
    } catch (_) {
      // Демон мог быть недоступен — всё равно показываем «отключено».
    } finally {
      _sessionName = null;
      _tunnelAddress = null;
      _setState(TunnelState.down);
    }
  }

  @override
  Future<TunnelState> currentState() async {
    // Если транспорта ещё нет (старт приложения), но демон слушает сокет —
    // подключаемся к нему, чтобы узнать состояние: туннель мог остаться
    // поднятым, пока GUI перезапускали. Fallback через pkexec здесь не
    // поднимаем (не хотим просить пароль ради проверки).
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
      // демона туннель должен переживать закрытие GUI (это и есть смысл
      // постоянного сервиса). В fallback-режиме через pkexec закрытие
      // stdin/kill процесса и так сворачивает туннель (нет демона).
      unawaited(transport.close());
    }
    unawaited(_states.close());
  }

  // --- Установление транспорта ---

  /// Поднимает транспорт к helper'у, если его ещё нет.
  ///
  /// Порядок: сокет демона → подготовка сервиса (AppImage: установка helper;
  /// пакеты: регистрация UID) → запуск сервиса systemd → fallback через pkexec.
  Future<void> _ensureStarted() async {
    if (_transport != null && _transport!.isConnected) return;

    // 1. Демон уже запущен — подключаемся к сокету (пароля нет).
    if (await _connectAndVerifySocket()) return;

    // 2. Есть systemd — готовим сервис (при необходимости) и поднимаем его.
    if (_systemdAvailable()) {
      await _prepareService();
      await _systemctlStart();
      if (await _connectAndVerifySocket()) return;
    }

    // 3. Fallback: запускаем helper напрямую через pkexec (пароль).
    await _startPkexec();
  }

  /// Готовит systemd-сервис: у AppImage — ставит helper/юнит (если их нет),
  /// у пакетов — регистрирует UID текущего пользователя. Обе операции идут
  /// через pkexec и запрашивают пароль **один раз за установку**; дальше
  /// сервис уже разрешает пользователя без пароля.
  Future<void> _prepareService() async {
    final local = _defaultHelperPath();
    final isAppImage = Platform.environment['APPIMAGE']?.isNotEmpty ?? false;

    // AppImage: helper/юнит живут внутри образа по временному пути — ставим их
    // в систему один раз.
    if (isAppImage) {
      if (!_installChecked) {
        _installChecked = true;
        final helperMissing = !File(systemHelperPath).existsSync();
        final unitMissing = !File(systemdUnitPath).existsSync();
        if (File(local).existsSync() && (helperMissing || unitMissing)) {
          await _installSystemHelper(local);
        }
      }
      return;
    }

    // Пакеты: helper уже в системе. Регистрируем UID, если его ещё нет в
    // списке разрешённых (иначе демон не пустит к сокету).
    if (File(systemHelperPath).existsSync() && !await _uidAllowed()) {
      await _registerUid();
    }
  }

  /// Разрешён ли UID текущего пользователя демоном (читаем список
  /// `/etc/jatare/allowed-uids`). Файл world-readable; если его нет — нет.
  Future<bool> _uidAllowed() async {
    try {
      final file = File(allowedUIDsPath);
      if (!file.existsSync()) return false;
      final uid = await _currentUid();
      if (uid == null) return false;
      final content = await file.readAsString();
      for (final line in content.split('\n')) {
        if (line.trim() == uid) return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// UID текущего процесса (через `id -u`; приложение работает от
  /// пользователя, поэтому команда доступна).
  Future<String?> _currentUid() async {
    try {
      final result = await Process.run('id', ['-u']);
      if (result.exitCode != 0) return null;
      final uid = (result.stdout as String).trim();
      return uid.isEmpty ? null : uid;
    } catch (_) {
      return null;
    }
  }

  /// Регистрирует UID текущего пользователя через pkexec: `install-service`
  /// пишет список разрешённых UID (из PKEXEC_UID) и перезапускает сервис.
  Future<void> _registerUid() async {
    if (!File(_pkexecPath).existsSync()) return;
    try {
      final result = await Process.run(
        _pkexecPath,
        [systemHelperPath, 'install-service'],
      );
      if (result.exitCode != 0) {
        final detail = (result.stderr as String).trim();
        _systemctlError = detail.isEmpty
            ? 'не удалось зарегистрировать пользователя в демоне'
            : detail;
      }
    } catch (e) {
      _systemctlError = 'не удалось зарегистрировать пользователя: $e';
    }
  }

  /// Подключается к сокету и проверяет, что демон отвечает. `false` — сокета
  /// нет, подключение отклонено (чужой UID) или демон молчит.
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

  /// Пробует подключиться к сокету демона. `false`, если сокета нет или
  /// подключение отклонено.
  Future<bool> _trySocket() async {
    if (!File(_socketPath).existsSync()) {
      // Сокета может не быть по разным причинам; всё равно пробуем подключиться
      // (Unix-сокет мог быть создан между проверкой и подключением).
      try {
        final socket = await Socket.connect(
          InternetAddress(_socketPath, type: InternetAddressType.unix),
          0,
          timeout: const Duration(milliseconds: 500),
        );
        _useSocket(socket);
        return true;
      } catch (_) {
        return false;
      }
    }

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

  /// Запускает helper через pkexec (fallback) и проверяет, что он отвечает.
  Future<void> _startPkexec() async {
    final helper = await _resolveHelper();
    if (!File(_pkexecPath).existsSync()) {
      throw TunnelException(
        'Не найден pkexec. Установите polkit, чтобы включать VPN.',
      );
    }

    final Process process;
    try {
      process = await Process.start(
        _pkexecPath,
        [helper],
        mode: ProcessStartMode.normal,
      );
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

    // Проверяем, что helper отвечает (polkit подтверждён).
    try {
      await _send({'cmd': 'state'}).timeout(const Duration(seconds: 60));
    } on TimeoutException {
      _killTransport();
      throw TunnelException('Истекло время ожидания подтверждения доступа.');
    } on TunnelException {
      final message = _startFailureMessage(transport);
      _killTransport();
      throw TunnelException(message);
    }
  }

  /// Запускает сервис systemd. Ошибку не бросаем: если сервис не поднялся,
  /// перейдём к fallback через pkexec.
  Future<void> _systemctlStart() async {
    final ctl = _systemctlPath();
    if (ctl == null) return;
    try {
      final result = await Process.run(ctl, ['start', '$serviceName.service']);
      if (result.exitCode != 0) {
        final detail = (result.stderr as String).trim();
        if (detail.isNotEmpty) {
          // Диагностика пригодится, если и pkexec-путь не сработает.
          _systemctlError = detail;
        }
      }
    } catch (_) {
      // systemctl недоступен — просто идём дальше.
    }
  }

  String? _systemctlError;

  /// Устанавливает helper, polkit-политику и systemd-сервис в систему через
  /// pkexec (AppImage). Пароль запрашивается один раз; при отказе бросаем
  /// понятную ошибку.
  Future<void> _installSystemHelper(String local) async {
    if (!File(local).existsSync()) {
      throw TunnelException('Не найден компонент туннеля: $local');
    }
    try {
      final result = await Process.run(_pkexecPath, [local, 'install-helper']);
      if (result.exitCode != 0) {
        final detail = (result.stderr as String).trim();
        throw TunnelException(
          detail.isEmpty
              ? 'Не удалось установить компонент туннеля.'
              : 'Не удалось установить компонент туннеля: $detail',
        );
      }
    } catch (e) {
      if (e is TunnelException) rethrow;
      throw TunnelException('Не удалось установить компонент туннеля: $e');
    }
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

  /// Транспорт закрылся (EOF): сбрасываем его, чтобы следующая команда
  /// переустановила соединение. Если был поднят туннель — сообщаем UI «down».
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
      // Процесс мог уже завершиться (EOF/сломанный канал): не бросаем здесь,
      // а «проваливаем» ожидание значением — иначе ошибка completer'а останется
      // необработанной.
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

  String _startFailureMessage(_ProcessTransport transport) {
    final detail = transport.stderrTail.join('\n').trim();
    if (detail.contains('Not authorized') ||
        detail.contains('not authorized') ||
        detail.contains('dismissed')) {
      return 'Запрос на доступ к туннелю отклонён.';
    }
    if (detail.isNotEmpty) return 'Не удалось поднять туннель: $detail';
    final ctlError = _systemctlError;
    if (ctlError != null && ctlError.isNotEmpty) {
      return 'Не удалось поднять туннель: $ctlError';
    }
    return 'Не удалось поднять туннель (pkexec).';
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

  /// Ищет helper туннеля (для fallback-пути через pkexec). Порядок:
  ///  1) явный путь (тесты, нестандартная установка);
  ///  2) системная установка `/usr/lib/jatare/jatare-helper` (пакеты и
  ///     AppImage после самоустановки);
  ///  3) рядом с исполняемым файлом приложения (распакованный бандл, dev-запуск).
  Future<String> _resolveHelper() async {
    final override = _helperOverride;
    if (override != null) {
      if (!File(override).existsSync()) {
        throw TunnelException('Не найден компонент туннеля: $override');
      }
      return override;
    }

    if (File(systemHelperPath).existsSync()) return systemHelperPath;

    final local = _defaultHelperPath();
    if (File(local).existsSync()) return local;
    throw TunnelException('Не найден компонент туннеля: $local');
  }

  /// Путь к helper'у рядом с исполняемым файлом приложения (в бандле).
  static String _defaultHelperPath() {
    final dir = File(Platform.resolvedExecutable).parent.path;
    return '$dir/$helperFileName';
  }

  /// Есть ли systemd как рабочий init. Признак — каталог `/run/systemd/system`
  /// (его нет на системах без systemd, даже если бинарь systemctl установлен).
  bool _systemdAvailable() {
    final override = _systemdOverride;
    if (override != null) return override;
    return Directory('/run/systemd/system').existsSync() &&
        _systemctlPath() != null;
  }

  String? _systemctlPath() {
    final override = _systemctlOverride;
    if (override != null) {
      return File(override).existsSync() ? override : null;
    }
    for (final candidate in const [
      '/usr/bin/systemctl',
      '/bin/systemctl',
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  /// Системный путь helper'а — тот же, что используют пакеты и polkit-политика.
  static const String systemHelperPath = '/usr/lib/jatare/$helperFileName';
  static const String helperFileName = 'jatare-helper';

  /// Сокет демона туннеля (создаёт systemd через RuntimeDirectory=jatare).
  static const String defaultSocketPath = '/run/jatare/tunnel.sock';

  /// Файл со списком разрешённых UID демона (world-readable).
  static const String allowedUIDsPath = '/etc/jatare/allowed-uids';

  /// Системный путь systemd-юнита демона.
  static const String systemdUnitPath =
      '/usr/lib/systemd/system/jatare-helper.service';

  /// Имя systemd-сервиса демона.
  static const String serviceName = 'jatare-helper';

  /// Транспорт через сокет активен (а не fallback через pkexec). Полезно для
  /// диагностики и тестов.
  bool get isViaSocket => _viaSocket;

  static String _defaultPkexecPath() {
    for (final candidate in const [
      '/usr/bin/pkexec',
      '/usr/local/bin/pkexec',
      '/bin/pkexec',
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
    return '/usr/bin/pkexec';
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

/// Транспорт к helper'у: сокет демона или процесс через pkexec.
abstract class _Transport {
  /// Строки ответов helper (построчный JSON).
  Stream<String> get lines;

  /// Строки stderr (только у процесса; у сокета пусто).
  Stream<String> get stderrLines;

  /// Отправляет одну строку-команду helper'у.
  Future<void> write(String line);

  /// Закрывает транспорт.
  Future<void> close();

  /// Открыт ли транспорт (для сокета — подключён; для процесса — жив).
  bool get isConnected;
}

/// Транспорт через Unix-сокет демона.
class _SocketTransport implements _Transport {
  _SocketTransport(this._socket);

  final Socket _socket;
  bool _closed = false;

  @override
  Stream<String> get lines =>
      _socket.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());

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

/// Транспорт через процесс helper'а (запущенный через pkexec).
class _ProcessTransport implements _Transport {
  _ProcessTransport(this._process);

  final Process _process;
  bool _closed = false;

  /// Последние строки stderr — для диагностики сбоев запуска (например,
  /// отклонённого запроса pkexec).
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
