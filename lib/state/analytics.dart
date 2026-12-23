import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../analytics/analytics.dart';
import '../analytics/crash.dart';
import '../analytics/telemetry_client.dart';
import 'analytics_storage.dart';
import 'session.dart';

/// Хранилище согласия на аналитику.
final analyticsConsentStorageProvider =
    Provider<AnalyticsConsentStorage>((ref) => AnalyticsConsentStorage());

/// Клиент продуктовой телеметрии. Создаётся всегда, но события в него попадают
/// только когда согласие дано (см. `analyticsProvider`).
final telemetryClientProvider = Provider<TelemetryClient>((ref) {
  final client = TelemetryClient();
  ref.onDispose(client.dispose);
  return client;
});

/// Состояние согласия. `unknown` — ещё не спрашивали (показываем экран).
class ConsentController extends Notifier<ConsentStatus> {
  @override
  ConsentStatus build() {
    unawaited(_restore());
    return ConsentStatus.unknown;
  }

  Future<void> _restore() async {
    final stored = await ref.read(analyticsConsentStorageProvider).read();
    // Ответ пользователя, данный за время чтения, важнее сохранённого значения.
    if (state != ConsentStatus.unknown) return;
    state = stored;
    if (stored == ConsentStatus.granted) {
      await initCrashReporting();
    }
  }

  /// Пользователь дал согласие.
  Future<void> grant() async {
    state = ConsentStatus.granted;
    await ref.read(analyticsConsentStorageProvider).write(ConsentStatus.granted);
    await initCrashReporting();
  }

  /// Пользователь отказался или отозвал согласие: останавливаем всё.
  Future<void> deny() async {
    state = ConsentStatus.denied;
    await ref.read(analyticsConsentStorageProvider).write(ConsentStatus.denied);
    await disableCrashReporting();
  }
}

/// Провайдер согласия.
final consentProvider =
    NotifierProvider<ConsentController, ConsentStatus>(ConsentController.new);

/// Аналитика, доступная приложению.
///
/// До согласия — [NoopAnalytics]: вызовы ничего не делают. После согласия —
/// телеметрия на свой эндпоинт и ошибки в Sentry. Провайдер пересобирается при
/// смене согласия, так что точки вызова всегда читают актуальную реализацию.
final analyticsProvider = Provider<Analytics>((ref) {
  final consent = ref.watch(consentProvider);
  if (consent != ConsentStatus.granted) return const NoopAnalytics();
  return TelemetryAnalytics(
    client: ref.watch(telemetryClientProvider),
    // Токен берём из сессии: с ним событие привязывается к клиенту на сервере,
    // без него (экран входа) — остаётся анонимным.
    tokenProvider: () {
      final session = ref.read(sessionProvider).value;
      return session is SessionSignedIn ? session.api.token : null;
    },
  );
});

/// Реализация [Analytics] поверх телеметрии и Sentry.
class TelemetryAnalytics implements Analytics {
  TelemetryAnalytics({required this.client, required this.tokenProvider});

  final TelemetryClient client;
  final String? Function() tokenProvider;

  @override
  void event(AnalyticsEventName name, {Map<String, Object?> props = const {}}) {
    client.add(AnalyticsEvent(name, props: props));
  }

  @override
  Future<void> error(Object error, StackTrace stackTrace, {String? hint}) async {
    if (!Sentry.isEnabled) return;
    await Sentry.captureException(
      error,
      stackTrace: stackTrace,
      withScope: hint == null
          ? null
          : (scope) => scope.setTag('hint', hint),
    );
  }
}
