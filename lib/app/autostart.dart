/// Автозапуск приложения при входе в систему (Linux, Windows и macOS).
///
/// Включение и выключение автозапуска — операция уровня ОС:
///
///  * **Linux** — файл XDG-автозапуска `~/.config/autostart/jatare.desktop`;
///    его читают рабочие окружения (GNOME, KDE, XFCE и т. д.).
///  * **Windows** — значение в ключе реестра
///    `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` (то же, что пишет
///    «Параметры → Приложения → Автозагрузка»).
///  * **macOS** — LaunchAgent `~/Library/LaunchAgents/xyz.jatare.jatare_app.plist`
///    (`RunAtLoad`), который launchd запускает при входе пользователя.
///
/// Во всех случаях приложение запускается с аргументом [autostartArgument]
/// (`--autostart`): окно не показывается сразу (работаем в трее), а туннель
/// поднимается, если включено автоподключение (см. `main.dart`).
///
/// По умолчанию автозапуск выключен — запись создаётся только по явному
/// действию пользователя в профиле.
library;

import 'dart:io';

/// Аргумент командной строки, с которым система запускает приложение при входе.
const String autostartArgument = '--autostart';

/// Имя записи автозапуска (файл `jatare.desktop`, значение в реестре).
const String autostartId = 'jatare';

/// Имя приложения в записи автозапуска.
const String autostartDisplayName = 'Jatare';

/// Запущено ли приложение автоматически при входе в систему.
///
/// Система запускает его с аргументом [autostartArgument] — по нему мы
/// понимаем, что окно показывать сразу не нужно.
bool launchedAutomatically(List<String> arguments) =>
    arguments.contains(autostartArgument);

/// Поддерживаются ли настройки запуска (автозапуск и автоподключение) на
/// текущей платформе.
bool get launchSettingsSupported =>
    Platform.isLinux || Platform.isWindows || Platform.isMacOS;

/// Запускает внешнюю команду. Вынесено отдельно, чтобы подменять в тестах.
typedef ProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Управление автозапуском приложения при входе в систему.
abstract class AutostartManager {
  /// Поддерживается ли автозапуск на текущей платформе (Linux/Windows).
  bool get supported;

  /// Включён ли автозапуск сейчас (по состоянию ОС, а не по нашему хранилищу).
  Future<bool> isEnabled();

  /// Включает или выключает автозапуск. `true` — получилось.
  Future<bool> setEnabled(bool enabled);
}

/// Менеджер автозапуска для текущей платформы.
///
/// На неподдерживаемых платформах (Android, iOS, web) возвращает заглушку: в
/// профиле блок «Запуск» просто не показывается.
AutostartManager createAutostartManager() {
  if (Platform.isLinux) return LinuxAutostart();
  if (Platform.isWindows) return WindowsAutostart();
  if (Platform.isMacOS) return MacosAutostart();
  return const UnsupportedAutostart();
}

/// Заглушка для платформ без автозапуска.
class UnsupportedAutostart implements AutostartManager {
  const UnsupportedAutostart();

  @override
  bool get supported => false;

  @override
  Future<bool> isEnabled() async => false;

  @override
  Future<bool> setEnabled(bool enabled) async => false;
}

// --- Linux: XDG autostart ---------------------------------------------------

/// Автозапуск через XDG-автозапуск (`~/.config/autostart/*.desktop`).
class LinuxAutostart implements AutostartManager {
  LinuxAutostart({
    String? executablePath,
    Map<String, String>? environment,
  })  : _environment = environment ?? Platform.environment,
        _executable = executablePath ??
            _defaultExecutable(environment ?? Platform.environment);

  final String _executable;
  final Map<String, String> _environment;

  @override
  bool get supported => true;

  /// Путь файла автозапуска: `$XDG_CONFIG_HOME/autostart/jatare.desktop`
  /// (или `~/.config/autostart/jatare.desktop`).
  String get desktopFilePath {
    final configHome = (_environment['XDG_CONFIG_HOME'] ?? '').trim();
    if (configHome.isNotEmpty) {
      return '$configHome/autostart/$autostartId.desktop';
    }
    final home = (_environment['HOME'] ?? '').trim();
    return '$home/.config/autostart/$autostartId.desktop';
  }

  @override
  Future<bool> isEnabled() async {
    try {
      return File(desktopFilePath).existsSync();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> setEnabled(bool enabled) async {
    final file = File(desktopFilePath);
    try {
      if (!enabled) {
        if (file.existsSync()) await file.delete();
        return true;
      }
      await file.parent.create(recursive: true);
      await file.writeAsString(autostartDesktopEntry(executable: _executable));
      return true;
    } catch (_) {
      // Каталог недоступен на запись и т. п. — автозапуск не включится.
      return false;
    }
  }

  /// Путь к исполняемому файлу приложения.
  ///
  /// Внутри AppImage `Platform.resolvedExecutable` указывает на временный
  /// каталог распаковки (`/tmp/.mount_…`) — он исчезнет после выхода. Поэтому
  /// для AppImage берём путь к самому образу из переменной `APPIMAGE`.
  static String _defaultExecutable(Map<String, String> environment) {
    final appImage = (environment['APPIMAGE'] ?? '').trim();
    if (appImage.isNotEmpty) return appImage;
    return Platform.resolvedExecutable;
  }
}

/// Содержимое `.desktop`-файла автозапуска.
///
/// Чистая функция — покрыта тестами. Путь к приложению и аргументы
/// экранируются по правилам Desktop Entry.
String autostartDesktopEntry({
  required String executable,
  String name = autostartDisplayName,
}) {
  final exec = '${_quoteDesktopArg(executable)} $autostartArgument';
  return '[Desktop Entry]\n'
      'Type=Application\n'
      'Version=1.0\n'
      'Name=$name\n'
      'GenericName=VPN\n'
      'Comment=VPN на протоколе AmneziaWG\n'
      'Exec=$exec\n'
      'Icon=$autostartId\n'
      'Terminal=false\n'
      'StartupWMClass=xyz.jatare.jatare_app\n'
      'X-GNOME-Autostart-enabled=true\n'
      'Hidden=false\n';
}

/// Экранирует аргумент для строки `Exec=` (правила Desktop Entry Spec).
String _quoteDesktopArg(String value) {
  final needsQuoting = value.isEmpty ||
      value.contains(RegExp(r'''[\s"'\\$`()|&;<>*?\[\]{}~!#]'''));
  if (!needsQuoting) return value;
  final escaped = value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
  return '"$escaped"';
}

// --- Windows: ключ реестра Run ----------------------------------------------

/// Ключ реестра, из которого Windows запускает программы при входе.
const String windowsAutostartRunKey =
    r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';

/// Автозапуск через ключ реестра `Run` (HKCU — только текущий пользователь,
/// права администратора не нужны).
class WindowsAutostart implements AutostartManager {
  WindowsAutostart({
    String? executablePath,
    ProcessRunner? runner,
  })  : _executable = executablePath ?? Platform.resolvedExecutable,
        _run = runner ?? Process.run;

  final String _executable;
  final ProcessRunner _run;

  @override
  bool get supported => true;

  @override
  Future<bool> isEnabled() async {
    try {
      final result = await _run(
        'reg',
        ['query', windowsAutostartRunKey, '/v', autostartId],
      );
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> setEnabled(bool enabled) async {
    try {
      final result = enabled
          ? await _run('reg', windowsAutostartAddArgs(executable: _executable))
          : await _run(
              'reg',
              ['delete', windowsAutostartRunKey, '/v', autostartId, '/f'],
            );
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}

/// Аргументы `reg add` для включения автозапуска. Чистая функция (тесты).
List<String> windowsAutostartAddArgs({required String executable}) => [
      'add',
      windowsAutostartRunKey,
      '/v',
      autostartId,
      '/t',
      'REG_SZ',
      '/d',
      '"$executable" $autostartArgument',
      '/f',
    ];

// --- macOS: LaunchAgent -----------------------------------------------------

/// Идентификатор LaunchAgent автозапуска (Label и имя файла).
const String macosAutostartLabel = 'xyz.jatare.jatare_app';

/// Автозапуск через LaunchAgent (`~/Library/LaunchAgents/*.plist`). launchd
/// запускает приложение при входе пользователя — права администратора не нужны.
class MacosAutostart implements AutostartManager {
  MacosAutostart({
    String? executablePath,
    Map<String, String>? environment,
    ProcessRunner? runner,
  })  : _executable = executablePath ?? Platform.resolvedExecutable,
        _environment = environment ?? Platform.environment,
        _run = runner ?? Process.run;

  final String _executable;
  final Map<String, String> _environment;
  final ProcessRunner _run;

  @override
  bool get supported => true;

  /// Путь plist: `~/Library/LaunchAgents/<label>.plist`.
  String get plistPath {
    final home = (_environment['HOME'] ?? '').trim();
    return '$home/Library/LaunchAgents/$macosAutostartLabel.plist';
  }

  @override
  Future<bool> isEnabled() async {
    try {
      return File(plistPath).existsSync();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> setEnabled(bool enabled) async {
    final file = File(plistPath);
    try {
      if (!enabled) {
        // Выгружаем агент и удаляем plist.
        await _launchctl(['bootout', 'gui/${await _uid()}/$macosAutostartLabel']);
        if (file.existsSync()) await file.delete();
        return true;
      }
      await file.parent.create(recursive: true);
      await file.writeAsString(macosAutostartPlist(executable: _executable));
      // Перезагружаем агент, чтобы автозапуск заработал сразу.
      final uid = await _uid();
      await _launchctl(['bootout', 'gui/$uid/$macosAutostartLabel']);
      final result = await _launchctl(['bootstrap', 'gui/$uid', plistPath]);
      return result;
    } catch (_) {
      // Каталог недоступен на запись и т. п. — автозапуск не включится.
      return false;
    }
  }

  /// UID текущего пользователя (для домена `gui/<uid>` в launchctl).
  ///
  /// Сначала — переменная окружения `UID` (если задана); иначе `id -u`.
  Future<String> _uid() async {
    final fromEnv = (_environment['UID'] ?? '').trim();
    if (fromEnv.isNotEmpty) return fromEnv;
    try {
      final result = await _run('id', ['-u']);
      if (result.exitCode == 0) {
        final uid = (result.stdout as String).trim();
        if (uid.isNotEmpty) return uid;
      }
    } catch (_) {
      // Ниже — запасное значение.
    }
    return '0';
  }

  /// Запускает `launchctl`. Ошибку не бросает — возвращает `false`.
  Future<bool> _launchctl(List<String> args) async {
    try {
      final result = await _run('/bin/launchctl', args);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}

/// Содержимое LaunchAgent-plist для автозапуска. Чистая функция (тесты).
String macosAutostartPlist({
  required String executable,
  String label = macosAutostartLabel,
  String name = autostartDisplayName,
}) {
  return '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
      '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
      '<plist version="1.0">\n'
      '<dict>\n'
      '    <key>Label</key>\n'
      '    <string>$label</string>\n'
      '    <key>ProgramArguments</key>\n'
      '    <array>\n'
      '        <string>$executable</string>\n'
      '        <string>$autostartArgument</string>\n'
      '    </array>\n'
      '    <key>RunAtLoad</key>\n'
      '    <true/>\n'
      '    <key>ProcessType</key>\n'
      '    <string>Interactive</string>\n'
      '</dict>\n'
      '</plist>\n';
}
