import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/app/autostart.dart';

/// Фейковый `reg`-процесс: запоминает вызовы и отдаёт заданный код возврата.
class _FakeReg {
  final List<List<String>> calls = [];
  int exitCode = 0;

  Future<ProcessResult> run(String executable, List<String> arguments) async {
    calls.add([executable, ...arguments]);
    return ProcessResult(0, exitCode, '', '');
  }
}

void main() {
  group('autostartDesktopEntry', () {
    test('содержит Exec с аргументом автозапуска', () {
      final entry = autostartDesktopEntry(executable: '/opt/jatare/jatare_app');
      expect(entry, contains('Exec=/opt/jatare/jatare_app --autostart'));
      expect(entry, contains('Type=Application'));
      expect(entry, contains('X-GNOME-Autostart-enabled=true'));
    });

    test('путь с пробелами экранируется', () {
      final entry = autostartDesktopEntry(executable: '/home/a b/jatare_app');
      expect(entry, contains('Exec="/home/a b/jatare_app" --autostart'));
    });

    test('кавычки и обратные слэши экранируются', () {
      final entry = autostartDesktopEntry(executable: r'/tmp/a"b\c');
      expect(entry, contains(r'Exec="/tmp/a\"b\\c" --autostart'));
    });
  });

  group('launchedAutomatically', () {
    test('без аргументов — обычный запуск', () {
      expect(launchedAutomatically(const []), isFalse);
    });

    test('с --autostart — запуск системой', () {
      expect(launchedAutomatically([autostartArgument]), isTrue);
    });
  });

  group('LinuxAutostart', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('jatare-autostart');
    });

    tearDown(() async {
      if (temp.existsSync()) await temp.delete(recursive: true);
    });

    test(r'путь файла — $XDG_CONFIG_HOME/autostart/jatare.desktop', () {
      final manager = LinuxAutostart(
        executablePath: '/opt/jatare/jatare_app',
        environment: {'XDG_CONFIG_HOME': temp.path, 'HOME': temp.path},
      );
      expect(
        manager.desktopFilePath,
        '${temp.path}/autostart/jatare.desktop',
      );
    });

    test('по умолчанию выключен, включается и выключается', () async {
      final manager = LinuxAutostart(
        executablePath: '/opt/jatare/jatare_app',
        environment: {'XDG_CONFIG_HOME': temp.path, 'HOME': temp.path},
      );

      expect(await manager.isEnabled(), isFalse);

      expect(await manager.setEnabled(true), isTrue);
      expect(await manager.isEnabled(), isTrue);

      final content = File(manager.desktopFilePath).readAsStringSync();
      expect(content, contains('/opt/jatare/jatare_app --autostart'));

      expect(await manager.setEnabled(false), isTrue);
      expect(await manager.isEnabled(), isFalse);
    });

    test('AppImage: Exec ведёт на образ, а не на временный каталог', () {
      final manager = LinuxAutostart(
        environment: {
          'XDG_CONFIG_HOME': temp.path,
          'HOME': temp.path,
          'APPIMAGE': '/home/user/Jatare-0.7.0-x86_64.AppImage',
        },
      );
      return manager.setEnabled(true).then((ok) {
        expect(ok, isTrue);
        final content = File(manager.desktopFilePath).readAsStringSync();
        expect(
          content,
          contains('/home/user/Jatare-0.7.0-x86_64.AppImage --autostart'),
        );
      });
    });
  });

  group('windowsAutostartAddArgs', () {
    test('пишет в HKCU Run с аргументом автозапуска', () {
      final args = windowsAutostartAddArgs(executable: r'C:\Program Files\Jatare\jatare_app.exe');
      expect(args.first, 'add');
      expect(args, contains(windowsAutostartRunKey));
      expect(args, contains('REG_SZ'));
      expect(
        args,
        contains(r'"C:\Program Files\Jatare\jatare_app.exe" --autostart'),
      );
    });
  });

  group('WindowsAutostart', () {
    test('по умолчанию выключен (reg query даёт ненулевой код)', () async {
      final reg = _FakeReg()..exitCode = 1;
      final manager = WindowsAutostart(
        executablePath: r'C:\Jatare\jatare_app.exe',
        runner: reg.run,
      );

      expect(await manager.isEnabled(), isFalse);
      expect(reg.calls.single, containsAll(['reg', 'query']));
    });

    test('включение вызывает reg add с путём и аргументом', () async {
      final reg = _FakeReg();
      final manager = WindowsAutostart(
        executablePath: r'C:\Jatare\jatare_app.exe',
        runner: reg.run,
      );

      expect(await manager.setEnabled(true), isTrue);
      final call = reg.calls.single;
      expect(call.first, 'reg');
      expect(call, contains('add'));
      expect(call, contains(r'"C:\Jatare\jatare_app.exe" --autostart'));
    });

    test('выключение вызывает reg delete', () async {
      final reg = _FakeReg();
      final manager = WindowsAutostart(
        executablePath: r'C:\Jatare\jatare_app.exe',
        runner: reg.run,
      );

      expect(await manager.setEnabled(false), isTrue);
      final call = reg.calls.single;
      expect(call, contains('delete'));
      expect(call, contains('/f'));
    });

    test('сбой reg → false', () async {
      final reg = _FakeReg()..exitCode = 1;
      final manager = WindowsAutostart(
        executablePath: r'C:\Jatare\jatare_app.exe',
        runner: reg.run,
      );

      expect(await manager.setEnabled(true), isFalse);
    });
  });

  group('macosAutostartPlist', () {
    test('содержит путь, аргумент автозапуска и RunAtLoad', () {
      final plist = macosAutostartPlist(executable: '/Applications/Jatare.app');
      expect(plist, contains('<string>/Applications/Jatare.app</string>'));
      expect(plist, contains('<string>$autostartArgument</string>'));
      expect(plist, contains('<key>RunAtLoad</key>'));
      expect(plist, contains('<string>$macosAutostartLabel</string>'));
    });
  });

  group('MacosAutostart', () {
    test('по умолчанию выключен (plist нет)', () async {
      final dir = Directory.systemTemp.createTempSync('jatare-mac-auto-test');
      addTearDown(() => dir.deleteSync(recursive: true));

      final manager = MacosAutostart(
        executablePath: '/Applications/Jatare.app',
        environment: {'HOME': dir.path, 'UID': '501'},
        runner: _FakeReg().run,
      );

      expect(await manager.isEnabled(), isFalse);
      expect(manager.plistPath, '${dir.path}/Library/LaunchAgents/$macosAutostartLabel.plist');
    });

    test('включение пишет plist и грузит агент', () async {
      final dir = Directory.systemTemp.createTempSync('jatare-mac-auto-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final launchctl = _FakeReg();

      final manager = MacosAutostart(
        executablePath: '/Applications/Jatare.app',
        environment: {'HOME': dir.path, 'UID': '501'},
        runner: launchctl.run,
      );

      expect(await manager.setEnabled(true), isTrue);
      expect(File(manager.plistPath).existsSync(), isTrue);
      expect(
        File(manager.plistPath).readAsStringSync(),
        contains('/Applications/Jatare.app'),
      );
      // Последний вызов — bootstrap в домен gui/501.
      final bootstrap = launchctl.calls.last;
      expect(bootstrap, contains('bootstrap'));
      expect(bootstrap, contains('gui/501'));
    });

    test('выключение удаляет plist', () async {
      final dir = Directory.systemTemp.createTempSync('jatare-mac-auto-test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final launchctl = _FakeReg();

      final manager = MacosAutostart(
        executablePath: '/Applications/Jatare.app',
        environment: {'HOME': dir.path, 'UID': '501'},
        runner: launchctl.run,
      );

      await manager.setEnabled(true);
      expect(await manager.setEnabled(false), isTrue);
      expect(File(manager.plistPath).existsSync(), isFalse);
    });
  });
}
