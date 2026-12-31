/// Значок и меню приложения в системном трее (Linux/десктоп).
///
/// Трей — часть GUI: он отражает состояние туннеля и позволяет управлять им без
/// открытого окна. На Linux иконка — StatusNotifierItem по D-Bus (новый
/// `tray_manager` 0.9.x не требует libayatana-appindicator).
///
/// Если хоста StatusNotifier в системе нет (например, GNOME без расширения
/// AppIndicator), трей не активируем — приложение работает как раньше.
library;

import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tray_manager/tray_manager.dart';

import '../state/tunnel.dart';

/// Состояние туннеля, как его показывает трей.
enum TrayTunnelState { off, busy, on }

/// Отображает состояние туннеля в трее: иконка, подпись и пункты меню.
///
/// Чистая логика без нативных вызовов — чтобы её можно было покрыть тестами.
class TrayPresentation {
  const TrayPresentation(this.state);

  final TrayTunnelState state;

  /// Путь к значку (объявлен в pubspec, каталог `assets/tray/`).
  String get iconAsset => switch (state) {
        TrayTunnelState.off => 'assets/tray/tray_off.png',
        TrayTunnelState.busy => 'assets/tray/tray_busy.png',
        TrayTunnelState.on => 'assets/tray/tray_on.png',
      };

  /// Подсказка при наведении.
  String get tooltip => switch (state) {
        TrayTunnelState.off => 'Jatare — не подключено',
        TrayTunnelState.busy => 'Jatare — подключение…',
        TrayTunnelState.on => 'Jatare — подключено',
      };

  /// Подпись пункта управления: подключить или отключить.
  String get toggleLabel => switch (state) {
        TrayTunnelState.off => 'Подключить',
        TrayTunnelState.busy => 'Подключение…',
        TrayTunnelState.on => 'Отключить',
      };

  /// Доступен ли пункт управления (во время подключения/отключения — нет).
  bool get toggleEnabled => state != TrayTunnelState.busy;

  /// Отображает [TunnelState] в состояние трея.
  static TrayTunnelState fromTunnel(TunnelState state) => switch (state) {
        TunnelState.down => TrayTunnelState.off,
        TunnelState.connecting => TrayTunnelState.busy,
        TunnelState.disconnecting => TrayTunnelState.busy,
        TunnelState.up => TrayTunnelState.on,
      };
}

/// Проверяет, есть ли в сессии D-Bus хост StatusNotifier
/// (`org.kde.StatusNotifierWatcher`). Без него трей показывать негде.
///
/// Только Linux: на Windows трей — системный (Shell_NotifyIcon), на macOS —
/// строка меню (`NSStatusItem`), D-Bus не используется, и проверять нечего —
/// считаем, что трей доступен.
///
/// Best-effort: при любой ошибке считаем, что хоста нет (трей не нужен).
Future<bool> statusNotifierHostAvailable() async {
  if (kIsWeb) return false;
  if (Platform.isWindows) return true;
  if (Platform.isMacOS) return true;
  if (!Platform.isLinux) return false;
  DBusClient? client;
  try {
    client = DBusClient.session();
    if (await client.nameHasOwner('org.kde.StatusNotifierWatcher')) {
      return true;
    }
    // Некоторые панели регистрируют хосты под суффиксными именами.
    final names = await client.listNames();
    for (final name in names) {
      if (name.startsWith('org.kde.StatusNotifierWatcher.')) return true;
    }
    return false;
  } catch (_) {
    return false;
  } finally {
    try {
      await client?.close();
    } catch (_) {
      // Уже закрыт.
    }
  }
}

/// Трей приложения: иконка, меню, реакция на состояние туннеля.
class DesktopTray {
  DesktopTray({
    required this.container,
    required this.onExit,
    required this.onShowWindow,
  });

  final ProviderContainer container;

  /// Вызывается при выборе «Выход»: опустить туннель и завершить приложение.
  final Future<void> Function() onExit;

  /// Вызывается при выборе «Показать окно».
  final void Function() onShowWindow;

  bool _ready = false;
  bool _busy = false;
  TrayTunnelState _state = TrayTunnelState.off;

  /// Ссылки на иконку, меню и пункты держим явно: у них финализаторы
  /// (native-хэндлы), и если их соберёт GC, значок и меню исчезнут.
  TrayIcon? _trayIcon;
  Menu? _menu;
  MenuItem? _showItem;
  MenuItem? _toggleItem;
  MenuItem? _exitItem;
  final List<ListenerId> _listenerIds = [];
  ProviderSubscription<TunnelStatus>? _stateSub;

  /// Установлен ли трей.
  bool get isReady => _ready;

  /// Текущее отображаемое состояние.
  TrayTunnelState get state => _state;

  /// Создаёт значок трея и подписывается на состояние туннеля.
  ///
  /// Возвращает `false`, если трей недоступен (нет хоста StatusNotifier или
  /// платформа не поддержана) — тогда приложение работает без трея.
  Future<bool> init() async {
    if (kIsWeb) return false;
    if (!(Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
      return false;
    }
    if (!await statusNotifierHostAvailable()) return false;

    try {
      final trayIcon = TrayIcon.create();
      if (trayIcon == null) return false;
      _trayIcon = trayIcon;

      _state = TrayPresentation.fromTunnel(
        container.read(tunnelControllerProvider).state,
      );

      await _buildMenu();
      await _applyState(_state, force: true);

      _listenerIds.add(trayIcon.addListener(_onTrayEvent));
      _ready = true;

      // Реакция на изменения состояния туннеля.
      _stateSub = container.listen<TunnelStatus>(
        tunnelControllerProvider,
        (previous, next) {
          if (previous?.state != next.state) {
            unawaited(_applyState(TrayPresentation.fromTunnel(next.state)));
          }
        },
      );
      return true;
    } catch (_) {
      // Нативная библиотека/панель не готовы — трей не поднимаем.
      _ready = false;
      return false;
    }
  }

  /// Строит меню: показать окно, подключить/отключить, выход.
  Future<void> _buildMenu() async {
    final menu = Menu.create();
    if (menu == null) throw StateError('не удалось создать меню трея');

    final showItem = MenuItem.createWithLabelAndType(
      'Показать окно',
      MenuItemType.normal,
    );
    final toggleItem = MenuItem.createWithLabelAndType(
      'Подключить',
      MenuItemType.normal,
    );
    final exitItem = MenuItem.createWithLabelAndType('Выход', MenuItemType.normal);
    if (showItem == null || toggleItem == null || exitItem == null) {
      throw StateError('не удалось создать пункты меню трея');
    }

    _listenerIds.add(showItem.addListener(_onMenuItemEvent));
    _listenerIds.add(toggleItem.addListener(_onMenuItemEvent));
    _listenerIds.add(exitItem.addListener(_onMenuItemEvent));

    menu.addItem(showItem);
    menu.addSeparator();
    menu.addItem(toggleItem);
    menu.addSeparator();
    menu.addItem(exitItem);

    _menu = menu;
    _showItem = showItem;
    _toggleItem = toggleItem;
    _exitItem = exitItem;
  }

  /// Обновляет иконку, подсказку и подпись пункта управления по состоянию.
  Future<void> _applyState(TrayTunnelState next, {bool force = false}) async {
    final changed = _state != next;
    _state = next;
    if (!_ready && !force) return;
    if (!changed && !force) return;

    final presentation = TrayPresentation(next);
    final icon = ImageAsset.fromAsset(presentation.iconAsset);
    if (icon != null) {
      _trayIcon?.icon = icon;
    }
    _trayIcon?.setTooltip(presentation.tooltip);
    _toggleItem
      ?..label = presentation.toggleLabel
      ..isEnabled = presentation.toggleEnabled;

    final menu = _menu;
    if (menu != null) {
      _trayIcon?.setContextMenu(menu);
      // Linux-панель показывает экспортированное меню; триггер нужен, иначе
      // она его не забирает (см. README tray_manager).
      _trayIcon?.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
    }
    _trayIcon?.setVisible(true);
  }

  // --- События трея ---

  /// Клик по значку: левый — показать окно.
  void _onTrayEvent(TrayIconEvent event) {
    if (event is TrayIconClickedEvent) {
      onShowWindow();
    }
  }

  /// Клик по пункту меню.
  void _onMenuItemEvent(MenuEvent event) {
    if (event is! MenuItemClickedEvent) return;
    final itemId = event.itemId;
    if (_showItem != null && itemId == _showItem!.id) {
      onShowWindow();
    } else if (_toggleItem != null && itemId == _toggleItem!.id) {
      unawaited(_toggleTunnel());
    } else if (_exitItem != null && itemId == _exitItem!.id) {
      unawaited(_exit());
    }
  }

  /// Подключает или опускает туннель по текущему состоянию.
  Future<void> _toggleTunnel() async {
    if (_busy) return;
    _busy = true;
    try {
      final controller = container.read(tunnelControllerProvider.notifier);
      if (_state == TrayTunnelState.on) {
        await controller.disconnect();
      } else {
        await controller.connect();
      }
    } finally {
      _busy = false;
    }
  }

  /// «Выход»: опускаем туннель и завершаем приложение.
  Future<void> _exit() async {
    if (_busy) return;
    _busy = true;
    try {
      await onExit();
    } finally {
      _busy = false;
    }
  }

  /// Убирает значок трея.
  Future<void> dispose() async {
    if (!_ready) return;
    _ready = false;
    try {
      _stateSub?.close();
      _stateSub = null;
      for (final id in _listenerIds) {
        _trayIcon?.removeListener(id);
      }
      _listenerIds.clear();
      _trayIcon?.dispose();
      _trayIcon = null;
      _menu = null;
      _showItem = null;
      _toggleItem = null;
      _exitItem = null;
    } catch (_) {
      // Уже уничтожен.
    }
  }
}
