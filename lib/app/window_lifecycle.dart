/// Жизненный цикл окна на десктопе (Linux): сворачивание в трей вместо выхода.
///
/// По умолчанию закрытие окна (X) завершало бы приложение и роняло туннель.
/// Здесь мы перехватываем запрос на закрытие, скрываем окно, а приложение
/// продолжает жить в трее — туннель держит демон и остаётся поднятым.
///
/// Обёртка тонкая и изолирует конкретный пакет (`window_manager`): если его
/// нет или трей недоступен, всё работает как раньше (обычный выход).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

/// Управление окном приложения: скрытие в трей, показ, «настоящее» закрытие.
class WindowLifecycle {
  WindowLifecycle._(this._window);

  final Window? _window;

  bool _hidden = false;
  VoidCallback? _onHideRequested;
  ListenerId? _listenerId;

  /// Скрыто ли окно сейчас (свёрнуто в трей).
  bool get isHidden => _hidden;

  /// Инициализирует управление окном. Возвращает `null`, если платформа не
  /// поддержана (не Linux/десктоп) или нативная сторона недоступна.
  ///
  /// [onHideRequested] вызывается, когда пользователь закрыл окно (X), но
  /// приложение должно остаться в трее. Если обработчик не задан, закрытие
  /// не перехватывается — приложение завершится как обычно.
  static Future<WindowLifecycle?> initialize({
    VoidCallback? onHideRequested,
  }) async {
    if (kIsWeb) return null;
    if (!(Platform.isLinux || Platform.isMacOS || Platform.isWindows)) {
      return null;
    }

    Window? window;
    try {
      window = WindowManager.instance.getCurrent();
    } catch (_) {
      // Нативная библиотека недоступна — работаем без управления окном.
      return null;
    }
    if (window == null) return null;

    final lifecycle = WindowLifecycle._(window)
      .._onHideRequested = onHideRequested;

    if (onHideRequested != null) {
      try {
        lifecycle._listenerId = window.addListener(lifecycle._onWindowEvent);
      } catch (_) {
        // События окна недоступны — не перехватываем закрытие.
      }
    }
    return lifecycle;
  }

  /// Обрабатывает события окна: перехватывает запрос на закрытие.
  void _onWindowEvent(WindowEvent event) {
    if (event is! WindowCloseRequestedEvent) return;
    final handler = _onHideRequested;
    if (handler == null) return;
    // Отменяем реальное закрытие и вместо этого скрываем окно в трей.
    if (event.request.isCancelable) {
      event.request.cancel();
    }
    handler();
  }

  /// Скрывает окно (сворачивание в трей).
  void hide() {
    final window = _window;
    if (window == null) return;
    try {
      window.hide();
      _hidden = true;
    } catch (_) {
      // Игнорируем сбой: окно могло уже исчезнуть.
    }
  }

  /// Показывает и фокусирует окно (из меню трея).
  void show() {
    final window = _window;
    if (window == null) return;
    try {
      if (window.isMinimized) window.restore();
      window.show();
      window.focus();
      _hidden = false;
    } catch (_) {
      // Игнорируем сбой.
    }
  }

  /// Освобождает ресурсы (снимает слушателя окна).
  void dispose() {
    final id = _listenerId;
    if (id != null) {
      try {
        _window?.removeListener(id);
      } catch (_) {
        // Уже отписан.
      }
      _listenerId = null;
    }
  }
}
