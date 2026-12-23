import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jatare_app/analytics/analytics.dart';
import 'package:jatare_app/analytics/telemetry_client.dart';

void main() {
  group('sanitizeProps', () {
    test('оставляет разрешённые свойства', () {
      final clean = sanitizeProps({
        'server_id': 3,
        'server_name': 'DE1',
        'is_cascade': true,
        'reason': 'server_error',
      });
      expect(clean, {
        'server_id': 3,
        'server_name': 'DE1',
        'is_cascade': true,
        'reason': 'server_error',
      });
    });

    test('выбрасывает запрещённые ключи (ключи, endpoint, IP, токены)', () {
      final clean = sanitizeProps({
        'server_id': 1,
        'private_key': 'SECRET',
        'endpoint': 'ru2.srv.jatare.xyz:47300',
        'ip': '10.8.3.3',
        'token': 'abc',
        'config': '[Interface]...',
      });
      expect(clean, {'server_id': 1});
    });

    test('выбрасывает значение с подозрительным текстом', () {
      final clean = sanitizeProps({
        'server_name': 'DE1',
        'reason': 'произвольный текст!',
      });
      expect(clean, {'server_name': 'DE1'});
    });

    test('ограничивает число свойств', () {
      final clean = sanitizeProps({
        for (var i = 0; i < 30; i++) 'server_id': i,
      });
      // Один ключ — одно значение, повтор не размножается.
      expect(clean.length, 1);
    });
  });

  group('TelemetryClient', () {
    test('отправляет батч на свой эндпоинт с токеном', () async {
      http.Request? captured;
      final client = TelemetryClient(
        httpClient: MockClient((request) async {
          captured = request;
          return http.Response('', 202);
        }),
        baseUrl: 'https://example.test/api/v1',
        tokenProvider: () => 'tok',
        osProvider: () => 'android',
        versionProvider: () => '0.6.3',
        flushInterval: const Duration(hours: 1),
      );
      addTearDown(client.dispose);

      client.add(const AnalyticsEvent(AnalyticsEventName.connectSuccess));
      await client.flush();

      expect(captured, isNotNull);
      expect(captured!.url.path, '/api/v1/telemetry/events');
      expect(captured!.headers['Authorization'], 'Bearer tok');
      final body = jsonDecode(captured!.body) as Map<String, dynamic>;
      final events = body['events'] as List<dynamic>;
      expect(events, hasLength(1));
      expect((events.first as Map)['name'], 'connect_success');
      expect((events.first as Map)['platform'], 'android');
      expect((events.first as Map)['app_version'], '0.6.3');
      // Очередь очищена после успеха.
      expect(client.pending, 0);
    });

    test('чистит свойства перед отправкой', () async {
      String? body;
      final client = TelemetryClient(
        httpClient: MockClient((request) async {
          body = request.body;
          return http.Response('', 202);
        }),
        baseUrl: 'https://example.test/api/v1',
        flushInterval: const Duration(hours: 1),
      );
      addTearDown(client.dispose);

      client.add(const AnalyticsEvent(
        AnalyticsEventName.connectSuccess,
        props: {'server_id': 5, 'private_key': 'LEAK'},
      ));
      await client.flush();

      final sent = (jsonDecode(body!)['events'] as List).first as Map;
      expect(sent['props'], {'server_id': 5});
      expect(body, isNot(contains('LEAK')));
    });

    test('при ошибке сети события остаются в очереди', () async {
      final client = TelemetryClient(
        httpClient: MockClient((request) async => http.Response('err', 500)),
        baseUrl: 'https://example.test/api/v1',
        flushInterval: const Duration(hours: 1),
      );
      addTearDown(client.dispose);

      client.add(const AnalyticsEvent(AnalyticsEventName.signIn));
      await client.flush();

      expect(client.pending, 1);
    });

    test('очередь не растёт бесконечно', () async {
      final client = TelemetryClient(
        httpClient: MockClient((request) async => http.Response('', 202)),
        baseUrl: 'https://example.test/api/v1',
        flushInterval: const Duration(hours: 1),
        maxBatch: 1000,
        maxQueue: 5,
      );
      addTearDown(client.dispose);

      for (var i = 0; i < 20; i++) {
        client.add(const AnalyticsEvent(AnalyticsEventName.disconnect));
      }
      expect(client.pending, 5);
    });
  });

  group('NoopAnalytics', () {
    test('ничего не делает и не падает', () async {
      const analytics = NoopAnalytics();
      analytics.event(AnalyticsEventName.signIn);
      await analytics.error(Exception('x'), StackTrace.empty);
    });
  });
}
