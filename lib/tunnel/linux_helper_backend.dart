/// Бэкенд туннеля для Linux.
///
/// TUN-устройство и настройка маршрутов требуют прав root, поэтому работа с
/// туннелем вынесена в отдельный привилегированный helper
/// (`native/helper-linux`). Приложение запускает его через `pkexec` (polkit):
/// пользователь один раз подтверждает запрос пароля, после чего helper держит
/// туннель и общается с приложением построчно JSON-командами по stdin/stdout.
///
/// Почему helper, а не сам Flutter-процесс с root: GUI и хранилище токена
/// (libsecret) должны работать от пользователя; root нужен только на время
/// настройки TUN и маршрутов. Если приложение упадёт, helper получит EOF на
/// stdin и свернёт туннель.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'tunnel_backend.dart';
import 'tunnel_types.dart';

class LinuxHelperBackend implements TunnelBackend {
  LinuxHelperBackend({String? helperPath, String? pkexecPath})
      : _helperOverride = helperPath,
        _pkexecPath = pkexecPath ?? _defaultPkexecPath();

  /// Явный путь к helper'у (тесты, нестандартная установка). Если задан —
  /// используется как есть, без поиска и авто-установки.
  final String? _helperOverride;
  final String _pkexecPath;

  /// Проверяли ли уже системную установку helper'а в этой сессии.
  bool _installChecked = false;

  final StreamController<TunnelState> _states =
      StreamController<TunnelState>.broadcast();

  Process? _process;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;

  /// Последние строки stderr helper/pkexec — для диагностики сбоев запуска.
  final List<String> _stderrTail = [];

  /// Ожидающий ответа запрос: helper обрабатывает команды по одной.
  Completer<Map<String, dynamic>>? _pending;

  TunnelState _state = TunnelState.down;
  String? _sessionName;

  @override
  Stream<TunnelState> get stateStream => _states.stream;

  @override
  Future<bool> requestPermission() async {
    // На Linux «разрешение» — это подтверждение polkit при запуске helper.
    // Поднимаем его заранее: если пользователь отклонит запрос или helper
    // недоступен, бросаем [TunnelException] с понятным текстом (UI покажет его
    // через TunnelController). Повторных запросов пароля не будет: helper
    // живёт до выхода из приложения.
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
      });
      _sessionName = request.sessionName;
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
      if (_process != null) {
        await _send({'cmd': 'down'});
      }
    } finally {
      _sessionName = null;
      _setState(TunnelState.down);
    }
  }

  @override
  Future<TunnelState> currentState() async => _state;

  @override
  Future<String?> sessionName() async => _sessionName;

  @override
  Future<TunnelStats> stats() async {
    if (_process == null) return const TunnelStats();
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
    final process = _process;
    _process = null;
    unawaited(_stdoutSub?.cancel());
    unawaited(_stderrSub?.cancel());
    _stdoutSub = null;
    _stderrSub = null;
    if (process != null) {
      try {
        process.stdin.writeln(jsonEncode({'cmd': 'quit'}));
        unawaited(process.stdin.flush());
        process.stdin.close();
      } catch (_) {
        // Поток уже закрыт.
      }
      process.kill();
    }
    unawaited(_states.close());
  }

  // --- Запуск и общение с helper ---

  /// Поднимает helper, если он ещё не запущен.
  Future<void> _ensureStarted() async {
    if (_process != null) return;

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
        // pkexec сам покажет диалог подтверждения; stdin/stdout — наш канал.
        mode: ProcessStartMode.normal,
      );
    } catch (e) {
      throw TunnelException('Не удалось запустить туннель: $e');
    }

    _process = process;
    _stderrTail.clear();

    _stdoutSub = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onLine, onError: (_) {});
    _stderrSub = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onStderr, onError: (_) {});
    unawaited(process.exitCode.then(_onExit));

    // Проверяем, что helper действительно отвечает (polkit подтверждён).
    try {
      await _send({'cmd': 'state'}).timeout(const Duration(seconds: 60));
    } on TimeoutException {
      _killProcess();
      throw TunnelException('Истекло время ожидания подтверждения доступа.');
    } on TunnelException {
      _killProcess();
      throw TunnelException(_startFailureMessage());
    }
  }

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

  void _onStderr(String line) {
    if (line.trim().isEmpty) return;
    _stderrTail.add(line);
    if (_stderrTail.length > 10) _stderrTail.removeAt(0);
  }

  void _onExit(int code) {
    _process = null;
    _sessionName = null;
    _setState(TunnelState.down);
    // Если helper завершился, не ответив (например, пользователь отклонил
    // запрос pkexec), разбудим ожидающий запрос — иначе он зависнет до
    // таймаута. Завершаем значением, а не ошибкой: на момент выхода слушатель
    // может ещё не быть подписан, и ошибка стала бы «необработанной».
    _failPending(_startFailureMessage());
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
    final process = _process;
    if (process == null) {
      throw TunnelException('Туннель не запущен.');
    }
    if (_pending != null) {
      throw TunnelException('Предыдущая команда ещё выполняется.');
    }

    final completer = Completer<Map<String, dynamic>>();
    _pending = completer;
    try {
      process.stdin.writeln(jsonEncode(command));
      await process.stdin.flush();
    } catch (e) {
      // Процесс мог уже завершиться (EOF/сломанный канал): не бросаем здесь,
      // а «проваливаем» ожидание значением — иначе ошибка completer'а останется
      // необработанной. Ждём всегда через completer.future ниже.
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

  String _startFailureMessage() {
    final detail = _stderrTail.join('\n').trim();
    if (detail.contains('Not authorized') ||
        detail.contains('not authorized') ||
        detail.contains('dismissed')) {
      return 'Запрос на доступ к туннелю отклонён.';
    }
    return detail.isEmpty
        ? 'Не удалось поднять туннель (pkexec).'
        : 'Не удалось поднять туннель: $detail';
  }

  void _killProcess() {
    final process = _process;
    _process = null;
    unawaited(_stdoutSub?.cancel());
    unawaited(_stderrSub?.cancel());
    _stdoutSub = null;
    _stderrSub = null;
    process?.kill();
  }

  void _setState(TunnelState next) {
    if (_state == next) return;
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }

  /// Ищет helper туннеля. Порядок:
  ///  1) явный путь (тесты, нестандартная установка);
  ///  2) системная установка `/usr/lib/jatare/jatare-helper` (пакеты и
  ///     AppImage после самоустановки);
  ///  3) рядом с исполняемым файлом приложения (распакованный бандл, dev-запуск).
  ///
  /// Особый случай — AppImage: внутри образа helper лежит рядом с бинарём по
  /// временному пути (`/tmp/.mount_…`), а pkexec требует стабильный путь для
  /// аннотации `exec.path` в polkit-политике. Поэтому helper один раз
  /// устанавливается в систему (см. [_installSystemHelper]).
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
    final isAppImage = Platform.environment['APPIMAGE']?.isNotEmpty ?? false;

    if (isAppImage && !_installChecked) {
      await _installSystemHelper(local);
      if (File(systemHelperPath).existsSync()) return systemHelperPath;
    }

    if (File(local).existsSync()) return local;
    throw TunnelException('Не найден компонент туннеля: $local');
  }

  /// Устанавливает helper и polkit-политику в систему через pkexec (AppImage).
  /// Пароль запрашивается один раз; при отказе бросаем понятную ошибку.
  Future<void> _installSystemHelper(String local) async {
    _installChecked = true;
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

  /// Путь к helper'у рядом с исполняемым файлом приложения (в бандле).
  static String _defaultHelperPath() {
    final dir = File(Platform.resolvedExecutable).parent.path;
    return '$dir/$helperFileName';
  }

  /// Системный путь helper'а — тот же, что используют пакеты и polkit-политика.
  static const String systemHelperPath = '/usr/lib/jatare/$helperFileName';
  static const String helperFileName = 'jatare-helper';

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
}
