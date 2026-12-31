import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/autoconnect.dart';
import 'app/autostart.dart';
import 'app/router.dart';
import 'app/tray.dart';
import 'app/window_lifecycle.dart';
import 'state/analytics.dart';
import 'state/tunnel.dart';

/// Десктопная интеграция (трей + сворачивание окна). Держим ссылку, чтобы
/// native-хэндлы трея и слушатели окна не собрал GC.
DesktopIntegration? desktopIntegration;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final container = ProviderContainer();

  // Система запускает приложение при входе с аргументом `--autostart` — тогда
  // окно не показываем, приложение живёт в трее, а туннель поднимается
  // автоподключением.
  final startedAutomatically = launchedAutomatically(args);
  desktopIntegration = await _initDesktop(container);

  // Автоподключение: если пользователь включил его в профиле, поднимаем туннель
  // на старте (в т.ч. при автозапуске). Best-effort — не мешает работе.
  if (launchSettingsSupported) {
    unawaited(AutoConnect(container).run());
  }

  // Сбрасываем накопленные события аналитики при уходе приложения в фон/выходе,
  // чтобы они не потерялись.
  AppLifecycleListener(
    onExitRequested: () async {
      await container.read(telemetryClientProvider).flush();
      return AppExitResponse.exit;
    },
    onStateChange: (state) {
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.detached) {
        unawaited(container.read(telemetryClientProvider).flush());
      }
    },
  );

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const JatareApp(),
    ),
  );

  if (startedAutomatically) {
    _startHiddenInTray(desktopIntegration);
  }
}

/// Прячет окно в трей при автозапуске.
///
/// Окно создаётся до первого кадра, а нативная обвязка показывает его на первом
/// кадре (Linux — `first-frame`, Windows — `SetNextFrameCallback`). Поэтому
/// прячем дважды: сразу и ещё раз после первого кадра, — иначе окно осталось бы
/// видимым. Если трея нет, окно не трогаем: иначе пользователю нечем было бы
/// его вернуть.
void _startHiddenInTray(DesktopIntegration? integration) {
  final window = integration?.window;
  if (window == null) return;
  window.hide();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    window.hide();
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        // Не прячем, если пользователь успел открыть окно из трея.
        if (window.isHidden) window.hide();
      }),
    );
  });
}

/// Десктопная интеграция: трей + сворачивание окна вместо выхода.
///
/// Возвращает `null` на платформах без трея/управления окном или если трей
/// недоступен (нет хоста StatusNotifier). В этом случае приложение работает
/// как раньше: закрытие окна завершает процесс.
Future<DesktopIntegration?> _initDesktop(ProviderContainer container) async {
  if (kIsWeb) return null;
  if (!(Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
    return null;
  }

  // Трей поднимаем только если в системе есть куда его показать.
  final trayAvailable = await statusNotifierHostAvailable();
  if (!trayAvailable) return null;

  // Сначала окно: при закрытии — скрываем в трей (не выходим).
  WindowLifecycle? window;
  window = await WindowLifecycle.initialize(
    onHideRequested: () => window?.hide(),
  );
  if (window == null) return null;

  DesktopTray? tray;
  tray = DesktopTray(
    container: container,
    onShowWindow: window.show,
    onExit: () async {
      // «Выход» из трея: опускаем туннель и завершаем приложение.
      try {
        await container.read(tunnelControllerProvider.notifier).disconnect();
      } catch (_) {
        // Демон недоступен — всё равно выходим.
      }
      await tray?.dispose();
      window?.dispose();
      exit(0);
    },
  );

  final ready = await tray.init();
  if (!ready) {
    // Трей не поднялся — возвращаем окну обычное поведение закрытия.
    window.dispose();
    return null;
  }

  return DesktopIntegration(window: window, tray: tray);
}

/// Десктопная интеграция, доступная приложению (для пояснений в UI).
class DesktopIntegration {
  const DesktopIntegration({required this.window, required this.tray});

  final WindowLifecycle window;
  final DesktopTray tray;
}
