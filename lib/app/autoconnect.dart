/// Автоподключение при запуске приложения.
///
/// Если пользователь включил автоподключение в профиле, туннель поднимается
/// сам при старте приложения (в том числе при автозапуске при входе в систему).
///
/// Логика разнесена на две части:
///  * [shouldAutoConnect] — чистое решение «подключаться ли сейчас», покрыто
///    тестами (ждём сессию и подписку, не мешаем уже поднятому туннелю);
///  * [AutoConnect] — обвязка, которая ждёт, пока приложение догрузит сессию и
///    настройки, и вызывает контроллер туннеля.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/autostart.dart';
import '../state/servers.dart';
import '../state/session.dart';
import '../state/tunnel.dart';

/// Нужно ли автоматически подключаться при текущем состоянии приложения.
///
/// Чистая функция: покрыта тестами.
///
///  * настройка автоподключения выключена — нет;
///  * идёт чтение сессии (`SessionLoading`) — ждём, рано решать;
///  * пользователь не вошёл — подключаться некому;
///  * туннель уже поднят или поднимается — не вмешиваемся.
bool shouldAutoConnect({
  required bool autoconnect,
  required Session session,
  required TunnelState tunnelState,
}) {
  if (!autoconnect) return false;
  if (session is SessionLoading) return false;
  if (session is! SessionSignedIn) return false;
  return tunnelState == TunnelState.down;
}

/// Поднимает туннель при старте, если включено автоподключение.
class AutoConnect {
  AutoConnect(this._container);

  final ProviderContainer _container;

  /// Ждёт готовности настроек и сессии и подключается, если это разрешено.
  ///
  /// Best-effort: сбой автоподключения не должен мешать работе приложения.
  Future<void> run() async {
    try {
      final autoconnect = await _waitAutoconnectSetting();
      if (!autoconnect) return;
      final session = await _waitSession();
      if (!shouldAutoConnect(
        autoconnect: true,
        session: session,
        tunnelState: _container.read(tunnelControllerProvider).state,
      )) {
        return;
      }
      // Дожидаемся восстановления выбранного сервера и загрузки списка: иначе
      // `selectedServerProvider` вернёт `null` (пока выбор не прочитан и список
      // пуст), и подключение уйдёт к рекомендуемому серверу вместо выбранного.
      await _waitSelectedServer();
      await _container.read(tunnelControllerProvider.notifier).connect();
    } catch (_) {
      // Туннель недоступен или нет подписки — пользователь подключится вручную.
    }
  }

  /// Ждёт, пока настройка автоподключения загрузится из хранилища.
  Future<bool> _waitAutoconnectSetting() async {
    final completer = Completer<bool>();
    late final ProviderSubscription<LaunchSettings> sub;
    sub = _container.listen<LaunchSettings>(
      launchSettingsProvider,
      (previous, next) {
        if (completer.isCompleted || next.loading) return;
        completer.complete(next.autoconnect);
      },
      fireImmediately: true,
    );
    final result = await completer.future;
    sub.close();
    return result;
  }

  /// Ждёт, пока восстановится сохранённый выбор сервера и загрузится список.
  ///
  /// Best-effort: если список не удалось загрузить (нет сети и кэша), не
  /// зависаем — подключаемся с тем, что есть (рекомендуемый сервер).
  Future<void> _waitSelectedServer() async {
    // Сохранённый id читается из хранилища асинхронно и при старте ещё `null`.
    try {
      await _container.read(selectedServerIdProvider.notifier).restored;
    } catch (_) {
      // Хранилище недоступно — выбор не восстановится, подключаемся к
      // рекомендуемому.
    }
    // Список нужен, чтобы сохранённый id разрешился в объект сервера. Держим
    // подписку: `serversProvider` — autoDispose, без слушателя он уничтожился
    // бы во время загрузки.
    final sub = _container.listen(serversProvider, (_, __) {});
    try {
      await _container.read(serversProvider.future);
    } catch (_) {
      // Список недоступен — `connect()` сам подберёт рекомендуемый.
    } finally {
      sub.close();
    }
  }

  /// Ждёт, пока сессия определится (вошёл / не вошёл).
  Future<Session> _waitSession() async {
    final completer = Completer<Session>();
    late final ProviderSubscription<AsyncValue<Session>> sub;
    sub = _container.listen<AsyncValue<Session>>(
      sessionProvider,
      (previous, next) {
        if (completer.isCompleted) return;
        // Ошибка загрузки профиля (сеть и т. п.) — не подключаемся сами.
        if (next.hasError) {
          completer.complete(const SessionSignedOut());
          return;
        }
        final session = next.value;
        if (session == null || session is SessionLoading) return;
        completer.complete(session);
      },
      fireImmediately: true,
    );
    final result = await completer.future;
    sub.close();
    return result;
  }
}
