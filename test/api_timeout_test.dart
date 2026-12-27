import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jatare_app/api/jatare_api.dart';

void main() {
  group('JatareApi — таймаут и сетевые сбои', () {
    test('зависший запрос падает по таймауту, а не висит', () async {
      // Сервер «не отвечает»: обработчик никогда не завершается.
      final client = MockClient((_) => Completer<http.Response>().future);
      final api = JatareApi(
        httpClient: client,
        timeout: const Duration(milliseconds: 50),
      );

      final stopwatch = Stopwatch()..start();
      await expectLater(
        api.me(),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', isNull),
        ),
      );
      stopwatch.stop();

      // Запрос завершился по таймауту, а не провисел до конца теста.
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('обрыв соединения — понятный ApiException без статуса', () async {
      final client = MockClient(
        (_) => Future<http.Response>.error(http.ClientException('нет сети')),
      );
      final api = JatareApi(httpClient: client);

      await expectLater(
        api.servers(),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', isNull),
        ),
      );
    });

    test('ответ сервера с ошибкой — ApiException со статусом', () async {
      final client = MockClient(
        (_) async => http.Response('{"detail":"no subscription"}', 403),
      );
      final api = JatareApi(httpClient: client);

      await expectLater(
        api.servers(),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 403),
        ),
      );
    });

    test('успешный ответ разбирается', () async {
      final client = MockClient(
        (_) async => http.Response('{"servers":[]}', 200),
      );
      final api = JatareApi(httpClient: client);

      expect(await api.servers(), isEmpty);
    });
  });
}
