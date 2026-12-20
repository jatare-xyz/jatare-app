import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/tunnel/linux_helper_backend.dart';
import 'package:jatare_app/tunnel/tunnel_types.dart';

void main() {
  group('LinuxHelperBackend', () {
    test('без helper бросает понятную ошибку', () async {
      final backend = LinuxHelperBackend(
        helperPath: '/nonexistent/jatare-helper',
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
      final helper = File(
        '${Directory.systemTemp.path}/jatare-helper-probe',
      );
      helper.writeAsStringSync('#!/bin/sh\nexit 0\n');
      addTearDown(() {
        if (helper.existsSync()) helper.deleteSync();
      });

      final backend = LinuxHelperBackend(
        helperPath: helper.path,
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

    test('по умолчанию конфликтов VPN нет', () async {
      final backend = LinuxHelperBackend(
        helperPath: '/nonexistent/jatare-helper',
      );
      addTearDown(backend.dispose);

      final conflict = await backend.vpnConflict();
      expect(conflict.hasConflict, isFalse);
    });

    test('начальное состояние — down', () async {
      final backend = LinuxHelperBackend(
        helperPath: '/nonexistent/jatare-helper',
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

    test('не зависает, если helper завершился без ответа', () async {
      final dir = Directory.systemTemp.createTempSync('jatare-test');
      addTearDown(() => dir.deleteSync(recursive: true));

      // Фейковый helper: сразу выходит, ничего не ответив (как при отмене pkexec).
      final helper = File('${dir.path}/jatare-helper')
        ..writeAsStringSync('#!/bin/sh\nexit 1\n');
      helper.statSync();

      // Фейковый pkexec: просто запускает переданную программу.
      final pkexec = File('${dir.path}/pkexec')
        ..writeAsStringSync('#!/bin/sh\nexec "\$@"\n');
      Process.runSync('chmod', ['+x', helper.path, pkexec.path]);

      final backend = LinuxHelperBackend(
        helperPath: helper.path,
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
