/// Автозапуск приложения при входе в систему (Linux и Windows).
///
/// Включение и выключение автозапуска — операция уровня ОС:
///
///  * **Linux** — файл XDG-автозапуска `~/.config/autostart/jatare.desktop`;
///    его читают рабочие окружения (GNOME, KDE, XFCE и т. д.).
///  * **Windows** — значение в ключе реестра
///    `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` (то же, что пишет
///    «Параметры → Приложения → Автозагрузка»).
///
/// В обоих случаях приложение запускается с аргументом [autostartArgument]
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
bool get launchSettingsSupported => Platform.isLinux || Platform.isWindows;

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
/// На неподдерживаемых платформах (Android, iOS, macOS, web) возвращает
/// заглушку: в профиле блок «Запуск» просто не показывается.
AutostartManager createAutostartManager() {
  if (Platform.isLinux) return LinuxAutostart();
  if (Platform.isWindows) return WindowsAutostart();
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
