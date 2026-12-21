import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/tunnel/tunnel_types.dart';
import 'package:jatare_app/tunnel/windows_helper_backend.dart';
/// Тестовый демон-заглушка: слушает Unix-сокет и отвечает по тому же
/// JSON-протоколу, что и служба helper'а на Windows.
class _FakeDaemon {
  _FakeDaemon(this._server) {
    _server.listen(_onConnection);
  }

  final ServerSocket _server;
  final List<Map<String, dynamic>> received = [];
  String state = 'down';
  String sessionName = '';
  String tunnelAddress = '';

  static Future<_FakeDaemon> start(String socketPath) async {
    final server = await ServerSocket.bind(
      InternetAddress(socketPath, type: InternetAddressType.unix),
      0,
    );
    return _FakeDaemon(server);
  }

  void _onConnection(Socket socket) {
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      if (line.trim().isEmpty) return;
      final command = jsonDecode(line) as Map<String, dynamic>;
      received.add(command);
      socket.writeln(jsonEncode(_reply(command)));
    });
  }

  Map<String, dynamic> _reply(Map<String, dynamic> command) {
    switch (command['cmd']) {
      case 'up':
        state = 'up';
        sessionName = command['sessionName'] as String? ?? '';
        final addresses = command['addresses'] as List?;
        tunnelAddress = (addresses != null && addresses.isNotEmpty)
            ? addresses.first as String
            : (command['address'] as String? ?? '');
        return {
          'ok': true,
          'state': 'up',
          'sessionName': sessionName,
          'tunnelAddress': tunnelAddress,
        };
      case 'down':
        state = 'down';
        sessionName = '';
        tunnelAddress = '';
        return {'ok': true, 'state': 'down'};
      case 'state':
        return {
          'ok': true,
          'state': state,
          'sessionName': sessionName,
          'tunnelAddress': tunnelAddress,
        };
      case 'stats':
        return {
          'ok': true,
          'rxBytes': 4096,
          'txBytes': 8192,
          'lastHandshakeMs': 1700000000000,
        };
      case 'quit':
        return {'ok': true};
      default:
        return {'ok': false, 'error': 'неизвестная команда'};
    }
  }

  Future<void> close() => _server.close();
}

void main() {
  late Directory dir;
  late String socketPath;
  late _FakeDaemon daemon;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('jatare-win-socket-test');
    socketPath = '${dir.path}/tunnel.sock';
    daemon = await _FakeDaemon.start(socketPath);
  });

  tearDown(() async {
    await daemon.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  WindowsHelperBackend backendViaSocket() {
    return WindowsHelperBackend(
      socketPath: socketPath,
      // Службу не ставим: проверяем именно путь через сокет.
      serviceAvailable: false,
      helperPath: '/nonexistent/jatare-helper.exe',
    );
  }

  group('WindowsHelperBackend (сокет службы)', () {
    test('подключается к сокету без пароля', () async {
      final backend = backendViaSocket();
      addTearDown(backend.dispose);

      expect(await backend.requestPermission(), isTrue);
      expect(backend.isViaSocket, isTrue);
    });

    test('connect поднимает туннель и запоминает имя сессии', () async {
      final backend = backendViaSocket();
      addTearDown(backend.dispose);

      await backend.connect(
        const TunnelConnectRequest(
          config: 'private_key=abc\n',
          address: '10.0.0.2/32',
          dns: ['1.1.1.1'],
          allowedIps: ['0.0.0.0/0'],
          mtu: 1280,
          sessionName: 'DE1',
        ),
      );

      expect(await backend.currentState(), TunnelState.up);
      expect(await backend.sessionName(), 'DE1');
      expect(await backend.tunnelAddress(), '10.0.0.2/32');
      final up = daemon.received.firstWhere((c) => c['cmd'] == 'up');
      expect(up['sessionName'], 'DE1');
      expect(up['addresses'], ['10.0.0.2/32']);
      expect(up['ifname'], 'Jatare');
    });

    test('disconnect опускает туннель', () async {
      final backend = backendViaSocket();
      addTearDown(backend.dispose);

      await backend.connect(
        const TunnelConnectRequest(
          config: 'x',
          address: '10.0.0.2/32',
          dns: [],
          allowedIps: [],
          mtu: 1280,
          sessionName: 'DE1',
        ),
      );
      await backend.disconnect();

      expect(await backend.currentState(), TunnelState.down);
      expect(await backend.sessionName(), isNull);
      expect(await backend.tunnelAddress(), isNull);
    });

    test('stats читает трафик и рукопожатие', () async {
      final backend = backendViaSocket();
      addTearDown(backend.dispose);
      await backend.requestPermission();

      final stats = await backend.stats();
      expect(stats.rxBytes, 4096);
      expect(stats.txBytes, 8192);
      expect(stats.lastHandshake, isNotNull);
    });

    test('currentState восстанавливает состояние из службы', () async {
      daemon.state = 'up';
      daemon.sessionName = 'RU1';
      daemon.tunnelAddress = '10.8.3.3/32';

      final backend = backendViaSocket();
      addTearDown(backend.dispose);

      expect(await backend.currentState(), TunnelState.up);
      expect(await backend.sessionName(), 'RU1');
      expect(await backend.tunnelAddress(), '10.8.3.3/32');
    });

    test('по умолчанию конфликтов VPN нет', () async {
      final backend = backendViaSocket();
      addTearDown(backend.dispose);
      final conflict = await backend.vpnConflict();
      expect(conflict.hasConflict, isFalse);
    });
  });

  group('WindowsHelperBackend (пути и ошибки)', () {
    test('без helper и сокета бросает понятную ошибку', () async {
      final backend = WindowsHelperBackend(
        helperPath: '/nonexistent/jatare-helper.exe',
        socketPath: '/nonexistent/tunnel.sock',
        serviceAvailable: false,
      );
      addTearDown(backend.dispose);

      await expectLater(
        backend.requestPermission(),
        throwsA(
          isA<TunnelException>().having(
            (e) => e.message,
            'message',
            contains('компонент туннеля'),
          ),
        ),
      );
    });

    test('начальное состояние — down', () async {
      final backend = WindowsHelperBackend(
        helperPath: '/nonexistent/jatare-helper.exe',
        socketPath: '/nonexistent/tunnel.sock',
        serviceAvailable: false,
      );
      addTearDown(backend.dispose);

      expect(await backend.currentState(), TunnelState.down);
      expect(await backend.sessionName(), isNull);
    });

    test('имя службы и имя файла helper’а', () {
      expect(WindowsHelperBackend.serviceName, 'jatare-helper');
      expect(WindowsHelperBackend.helperFileName, 'jatare-helper.exe');
    });

    test('раздельное туннелирование не поддержано', () {
      final backend = WindowsHelperBackend(
        socketPath: '/nonexistent/tunnel.sock',
        serviceAvailable: false,
      );
      addTearDown(backend.dispose);
      expect(backend.splitTunnelSupported, isFalse);
      expect(backend.listApps(), completion(isEmpty));
    });
  });

  group('windowsFriendlyError', () {
    test('через сокет службы текст не меняется', () {
      const raw = 'не удалось создать TUN: Error creating interface: '
          'Access is denied.';
      expect(windowsFriendlyError(raw, viaSocket: true), raw);
    });

    test('без службы «Access is denied» дополняется подсказкой', () {
      const raw = 'не удалось создать TUN: Error creating interface: '
          'Access is denied.';
      final message = windowsFriendlyError(raw, viaSocket: false);
      expect(message, contains('служба Jatare не запущена'));
      expect(message, contains('права администратора'));
      expect(message, contains(raw));
    });

    test('без службы русская формулировка тоже распознаётся', () {
      final message = windowsFriendlyError(
        'не удалось создать TUN: отказано в доступе',
        viaSocket: false,
      );
      expect(message, contains('служба Jatare не запущена'));
    });

    test('прочие ошибки не меняются', () {
      const raw = 'ядро отвергло конфиг: invalid key';
      expect(windowsFriendlyError(raw, viaSocket: false), raw);
    });
  });
}
