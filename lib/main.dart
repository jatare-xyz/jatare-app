import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/router.dart';
import 'app/tray.dart';
import 'app/window_lifecycle.dart';
import 'state/analytics.dart';
import 'state/tunnel.dart';

/// Десктопная интеграция (трей + сворачивание окна). Держим ссылку, чтобы
/// native-хэндлы трея и слушатели окна не собрал GC.
DesktopIntegration? desktopIntegration;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final container = ProviderContainer();
  desktopIntegration = await _initDesktop(container);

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
}

/// Десктопная интеграция: трей + сворачивание окна вместо выхода.
///
/// Возвращает `null` на платформах без трея/управления окном или если трей
/// недоступен (нет хоста StatusNotifier). В этом случае приложение работает
/// как раньше: закрытие окна завершает процесс.
Future<DesktopIntegration?> _initDesktop(ProviderContainer container) async {
  if (kIsWeb) return null;
  if (!(Platform.isLinux || Platform.isWindows)) return null;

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
