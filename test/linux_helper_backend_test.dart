import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/tunnel/linux_helper_backend.dart';
import 'package:jatare_app/tunnel/tunnel_types.dart';

/// Тестовый демон-заглушка: слушает Unix-сокет и отвечает по тому же
/// JSON-протоколу, что настоящий helper.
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
      final reply = _reply(command);
      socket.writeln(jsonEncode(reply));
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
          'rxBytes': 1024,
          'txBytes': 2048,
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
    dir = Directory.systemTemp.createTempSync('jatare-socket-test');
    socketPath = '${dir.path}/tunnel.sock';
    daemon = await _FakeDaemon.start(socketPath);
  });

  tearDown(() async {
    await daemon.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  LinuxHelperBackend backendViaSocket({bool systemd = false}) {
    return LinuxHelperBackend(
      socketPath: socketPath,
      // systemd выключаем: проверяем именно путь через сокет.
      systemdAvailable: systemd,
      systemctlPath: '/nonexistent/systemctl',
      helperPath: '/nonexistent/jatare-helper',
      pkexecPath: '/nonexistent/pkexec',
    );
  }

  group('LinuxHelperBackend (сокет демона)', () {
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
      expect(stats.rxBytes, 1024);
      expect(stats.txBytes, 2048);
      expect(stats.lastHandshake, isNotNull);
    });

    test('currentState восстанавливает состояние из демона', () async {
      // Демон уже поднял туннель (GUI перезапустили).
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

  group('LinuxHelperBackend (fallback и ошибки)', () {
    test('без helper бросает понятную ошибку', () async {
      final backend = LinuxHelperBackend(
        helperPath: '/nonexistent/jatare-helper',
        socketPath: '/nonexistent/tunnel.sock',
        systemdAvailable: false,
        pkexecPath: '/usr/bin/pkexec',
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

    test('без pkexec бросает ошибку про polkit', () async {
      final helper = File('${dir.path}/jatare-helper');
      helper.writeAsStringSync('#!/bin/sh\nexit 0\n');

      final backend = LinuxHelperBackend(
        helperPath: helper.path,
        socketPath: '/nonexistent/tunnel.sock',
        systemdAvailable: false,
        pkexecPath: '/nonexistent/pkexec',
      );
      addTearDown(backend.dispose);

      await expectLater(
        backend.requestPermission(),
        throwsA(
          isA<TunnelException>().having(
            (e) => e.message,
            'message',
            contains('pkexec'),
          ),
        ),
      );
    });

    test('начальное состояние — down', () async {
      final backend = LinuxHelperBackend(
        helperPath: '/nonexistent/jatare-helper',
        socketPath: '/nonexistent/tunnel.sock',
        systemdAvailable: false,
      );
      addTearDown(backend.dispose);

      expect(await backend.currentState(), TunnelState.down);
      expect(await backend.sessionName(), isNull);
    });

    test('системный путь helper’а — /usr/lib/jatare/jatare-helper', () {
      expect(
        LinuxHelperBackend.systemHelperPath,
        '/usr/lib/jatare/jatare-helper',
      );
    });

    test('сокет демона — /run/jatare/tunnel.sock', () {
      expect(
        LinuxHelperBackend.defaultSocketPath,
        '/run/jatare/tunnel.sock',
      );
    });

    test('не зависает, если helper завершился без ответа', () async {
      final helper = File('${dir.path}/jatare-helper')
        ..writeAsStringSync('#!/bin/sh\nexit 1\n');
      helper.statSync();

      // Фейковый pkexec: просто запускает переданную программу.
      final pkexec = File('${dir.path}/pkexec')
        ..writeAsStringSync('#!/bin/sh\nexec "\$@"\n');
      Process.runSync('chmod', ['+x', helper.path, pkexec.path]);

      final backend = LinuxHelperBackend(
        helperPath: helper.path,
        socketPath: '/nonexistent/tunnel.sock',
        systemdAvailable: false,
        pkexecPath: pkexec.path,
      );
      addTearDown(backend.dispose);

      await expectLater(
        backend.requestPermission().timeout(const Duration(seconds: 10)),
        throwsA(isA<TunnelException>()),
      );
    });
  });

  group('TunnelException', () {
    test('печатается с понятным префиксом', () {
      expect(
        TunnelException('нет прав').toString(),
        'TunnelException: нет прав',
      );
    });
  });
}
