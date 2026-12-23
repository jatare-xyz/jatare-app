import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../api/jatare_api.dart';
import '../app/app_version.dart';
import '../app/client_os.dart';
import 'analytics.dart';

/// Разрешённые свойства события. Дублирует белый список бэкенда
/// (`jatare/api/telemetry.py`, `ALLOWED_PROPS`): клиент чистит данные перед
/// отправкой, сервер — перед сохранением. Два независимых слоя.
const Set<String> kAllowedProps = {
  'server_id',
  'server_name',
  'is_cascade',
  'method',
  'platform',
  'reason',
  'duration_ms',
  'count',
};

/// Строка из разрешённых символов: буквы, цифры, пробел и немного пунктуации.
/// Отсекает произвольный текст, в котором могут оказаться секреты.
final RegExp _safeValue = RegExp(r'^[\w \-.:/]{1,120}$');

/// Очищает свойства события: оставляет только разрешённые ключи с простыми
/// «безопасными» значениями. Всё остальное (ключи, endpoint, IP, токены)
/// отбрасывается ещё до отправки.
Map<String, Object?> sanitizeProps(Map<String, Object?> props) {
  final clean = <String, Object?>{};
  for (final entry in props.entries) {
    if (clean.length >= 12) break;
    if (!kAllowedProps.contains(entry.key)) continue;
    final value = _sanitizeValue(entry.value);
    if (value != null) clean[entry.key] = value;
  }
  return clean;
}

Object? _sanitizeValue(Object? value) {
  if (value is bool) return value;
  if (value is num) {
    if (value.isNaN || value.isInfinite) return null;
    return value.abs() < 1e12 ? value : null;
  }
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    if (!_safeValue.hasMatch(trimmed)) return null;
    return trimmed;
  }
  return null;
}

/// Клиент продуктовой телеметрии.
///
/// Копит события в памяти и отправляет их батчами на
/// `POST /api/v1/telemetry/events`. Отправка — best-effort: сбой сети не
/// пробрасывается наружу, очередь ограничена по размеру (не растёт бесконечно).
/// Флаш — по таймеру и вручную (на смену жизненного цикла приложения, при
/// выходе).
class TelemetryClient {
  TelemetryClient({
    http.Client? httpClient,
    this.baseUrl = kApiBaseUrl,
    String? Function()? tokenProvider,
    String Function()? osProvider,
    String Function()? versionProvider,
    this.flushInterval = const Duration(seconds: 30),
    this.maxBatch = 50,
    this.maxQueue = 200,
  })  : _http = httpClient ?? http.Client(),
        _tokenProvider = tokenProvider ?? (() => null),
        _osProvider = osProvider ?? clientOs,
        _versionProvider = versionProvider ?? (() => AppVersion.version) {
    _timer = Timer.periodic(flushInterval, (_) => unawaited(flush()));
  }

  final http.Client _http;
  final String baseUrl;
  final String? Function() _tokenProvider;
  final String Function() _osProvider;
  final String Function() _versionProvider;
  final Duration flushInterval;
  final int maxBatch;
  final int maxQueue;

  final List<AnalyticsEvent> _queue = [];
  Timer? _timer;
  bool _sending = false;
  bool _disposed = false;

  /// Сколько событий ждёт отправки (для тестов).
  int get pending => _queue.length;

  /// Добавляет событие в очередь. Если накопился полный батч — отправляет.
  void add(AnalyticsEvent event) {
    if (_disposed) return;
    _queue.add(event);
    // Не растим очередь бесконечно: старые события отбрасываем.
    while (_queue.length > maxQueue) {
      _queue.removeAt(0);
    }
    if (_queue.length >= maxBatch) {
      unawaited(flush());
    }
  }

  /// Отправляет накопленные события. Ошибки глотаются: телеметрия не должна
  /// влиять на работу приложения. При сбое события остаются в очереди.
  Future<void> flush() async {
    if (_disposed || _sending || _queue.isEmpty) return;
    _sending = true;
    final batch = _queue.take(maxBatch).toList();
    final token = _tokenProvider();
    try {
      final response = await _http.post(
        Uri.parse('$baseUrl/telemetry/events'),
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
          if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'events': [for (final e in batch) _wire(e)],
        }),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        _queue.removeRange(0, batch.length);
      }
    } catch (_) {
      // Нет сети или сервер недоступен — попробуем в следующий флаш.
    } finally {
      _sending = false;
    }
  }

  /// Событие в формате протокола: общие поля + очищенные свойства.
  Map<String, Object?> _wire(AnalyticsEvent event) => {
        'name': event.name.wire,
        'platform': _osProvider(),
        'app_version': _versionProvider(),
        'props': sanitizeProps(event.props),
      };

  /// Останавливает таймер и освобождает HTTP-клиент.
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _http.close();
  }
}
