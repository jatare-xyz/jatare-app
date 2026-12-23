import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../app/app_version.dart';

/// DSN GlitchTip (self-hosted, Sentry-совместимый протокол).
///
/// Задаётся при сборке: `--dart-define=SENTRY_DSN=...`. Пусто — крэш-репорты
/// выключены (dev-сборки и сборки без согласия ничего не отправляют).
const String kSentryDsn = String.fromEnvironment('SENTRY_DSN');

/// Ключи, значения которых никогда не должны покидать устройство.
///
/// Совпадает с «Приватностью» плана: VPN-ключи, endpoint, адреса, токены и
/// тексты конфигов. Фильтруются и в тегах/extra, и в тексте сообщений.
const List<String> kSensitiveKeys = [
  'private_key',
  'privatekey',
  'public_key',
  'publickey',
  'preshared_key',
  'presharedkey',
  'header_protection_key',
  'headerprotectionkey',
  'endpoint',
  'allowed_ips',
  'allowedips',
  'client_ip',
  'address',
  'token',
  'authorization',
  'conf',
  'config',
  'vpn',
];

/// Слова, наличие которых в свободном тексте (сообщение/лог) считаем утечкой.
/// Если они встречаются — событие не отправляем вовсе: лучше потерять крэш,
/// чем вынести ключ.
const List<String> _sensitiveNeedles = [
  'privatekey',
  'presharedkey',
  'headerprotectionkey',
  'presha',
  'vpn://',
];

/// Имя релиза в крэш-репортах: `jatare_app@<версия>`. Совпадает с тем, под
/// которым CI загружает символы (`SENTRY_RELEASE`), чтобы GlitchTip связал
/// отчёт со сборкой.
String? crashRelease() {
  if (AppVersion.version.isEmpty) return null;
  return 'jatare_app@${AppVersion.version}';
}

/// Инициализирует крэш-репорты. Вызывать **только после согласия**.
///
/// Возвращает `true`, если Sentry запущен. Если DSN не задан — выключено.
Future<bool> initCrashReporting({String dsn = kSentryDsn}) async {
  if (dsn.isEmpty) return false;
  await SentryFlutter.init(
    (options) {
      options.dsn = dsn;
      options.release = crashRelease();
      options.dist = AppVersion.build.isEmpty ? null : AppVersion.build;
      options.environment = kReleaseMode ? 'release' : 'debug';
      // Трассировки производительности и сессии не нужны: только крэши.
      options.tracesSampleRate = 0;
      options.enableAutoSessionTracking = false;
      options.attachStacktrace = true;
      options.sendDefaultPii = false;
      // Личность пользователя не привязываем.
      options.beforeSend = scrubEvent;
    },
  );
  return true;
}

/// Выключает крэш-репорты: после отзыва согласия ничего не уходит.
Future<void> disableCrashReporting() async {
  if (Sentry.isEnabled) {
    await Sentry.close();
  }
}

/// Жёсткая очистка события перед отправкой — последний слой приватности.
///
/// Возвращает `null`, если событие нельзя обезличить безопасно. Так лучше
/// потерять один отчёт, чем отправить ключ или конфиг.
@visibleForTesting
SentryEvent? scrubEvent(SentryEvent event, Hint hint) {
  if (_hasSensitiveText(event.message?.formatted)) return null;

  event.user = null;
  event.request = null;
  event.serverName = null;

  event.tags = _scrubTags(event.tags);
  // extra помечен устаревшим в пользу contexts, но сторонние интеграции всё ещё
  // могут туда что-то положить — чистим и его, и contexts.
  // ignore: deprecated_member_use
  event.extra = _scrubMap(event.extra);
  event.contexts = Contexts.fromJson(
    _scrubMap(Map<String, dynamic>.from(event.contexts)) ?? const {},
  );
  event.breadcrumbs = _scrubBreadcrumbs(event.breadcrumbs);

  // Тексты исключений тоже могут содержать ключ — вычищаем.
  for (final exception in event.exceptions ?? const <SentryException>[]) {
    if (_hasSensitiveText(exception.value)) return null;
  }
  return event;
}

Map<String, String>? _scrubTags(Map<String, String>? source) {
  if (source == null) return null;
  final clean = <String, String>{};
  for (final entry in source.entries) {
    if (_isSensitiveKey(entry.key)) continue;
    if (_hasSensitiveText(entry.value)) continue;
    clean[entry.key] = entry.value;
  }
  return clean;
}

Map<String, dynamic>? _scrubMap(Map<String, dynamic>? source) {
  if (source == null) return null;
  final clean = <String, dynamic>{};
  for (final entry in source.entries) {
    if (_isSensitiveKey(entry.key)) continue;
    clean[entry.key] = _scrubValue(entry.value);
  }
  return clean;
}

Object? _scrubValue(Object? value) {
  if (value is Map) {
    return _scrubMap(value.cast<String, dynamic>());
  }
  if (value is List) {
    return [for (final item in value) _scrubValue(item)];
  }
  if (value is String) {
    return _hasSensitiveText(value) ? null : value;
  }
  return value;
}

List<Breadcrumb>? _scrubBreadcrumbs(List<Breadcrumb>? breadcrumbs) {
  if (breadcrumbs == null) return null;
  final clean = <Breadcrumb>[];
  for (final crumb in breadcrumbs) {
    if (_hasSensitiveText(crumb.message)) continue;
    crumb.data = _scrubMap(crumb.data);
    clean.add(crumb);
  }
  return clean;
}

bool _isSensitiveKey(String key) {
  final lower = key.toLowerCase().replaceAll('_', '');
  for (final sensitive in kSensitiveKeys) {
    final needle = sensitive.replaceAll('_', '');
    if (lower == needle || lower.contains(needle)) return true;
  }
  return false;
}

bool _hasSensitiveText(String? text) {
  if (text == null || text.isEmpty) return false;
  final lower = text.toLowerCase().replaceAll('_', '');
  for (final needle in _sensitiveNeedles) {
    if (lower.contains(needle)) return true;
  }
  return false;
}
