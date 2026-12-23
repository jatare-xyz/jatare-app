/// Интерфейс аналитики и модель события.
///
/// Единственная точка, через которую приложение сообщает о продуктовых
/// событиях. Реализация — [TelemetryAnalytics] (см. `telemetry_client.dart`);
/// пока согласия нет, используется [NoopAnalytics]: вызовы ничего не делают,
/// ничего не буферизуется и никуда не уходит.
library;

/// Допустимые имена событий.
///
/// Совпадают с белым списком на бэкенде (`jatare/api/telemetry.py`,
/// `ALLOWED_EVENTS`). Событие с именем не из этого набора не отправляется.
enum AnalyticsEventName {
  connectSuccess('connect_success'),
  connectFailed('connect_failed'),
  disconnect('disconnect'),
  serverSelected('server_selected'),
  trialStarted('trial_started'),
  signIn('sign_in'),
  signOut('sign_out'),
  updateShown('update_shown'),
  updateInstalled('update_installed');

  const AnalyticsEventName(this.wire);

  /// Имя события в протоколе.
  final String wire;
}

/// Событие для отправки: имя и обезличенные свойства.
///
/// Значения свойств — только простые типы (строка, число, bool). Ключи
/// ограничены белым списком на бэкенде; сюда **нельзя** класть VPN-ключи,
/// endpoint, IP-адреса, токены или тексты конфигов.
class AnalyticsEvent {
  const AnalyticsEvent(this.name, {this.props = const {}});

  final AnalyticsEventName name;
  final Map<String, Object?> props;

  Map<String, Object?> toJson() => {
        'name': name.wire,
        'props': props,
      };
}

/// Приёмник событий аналитики.
abstract interface class Analytics {
  /// Записывает продуктовое событие. Best-effort: ошибки не пробрасываются.
  void event(AnalyticsEventName name, {Map<String, Object?> props = const {}});

  /// Сообщает об ошибке в крэш-репортер (Sentry). No-op без согласия.
  Future<void> error(Object error, StackTrace stackTrace, {String? hint});
}

/// Заглушка: используется, пока пользователь не дал согласие.
///
/// Ничего не собирает и не хранит — чтобы «до согласия ничего не уходит» было
/// гарантировано самой конструкцией, а не проверками в каждой точке вызова.
class NoopAnalytics implements Analytics {
  const NoopAnalytics();

  @override
  void event(AnalyticsEventName name, {Map<String, Object?> props = const {}}) {}

  @override
  Future<void> error(Object error, StackTrace stackTrace, {String? hint}) async {}
}
