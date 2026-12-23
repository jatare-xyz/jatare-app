import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/analytics/crash.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  group('scrubEvent', () {
    test('выбрасывает событие с ключом в сообщении', () {
      final event = SentryEvent(
        message: SentryMessage('connect failed: PrivateKey=SECRET'),
      );
      expect(scrubEvent(event, Hint()), isNull);
    });

    test('выбрасывает событие с vpn:// в сообщении', () {
      final event = SentryEvent(
        message: SentryMessage('bad config vpn://AAAABBBB'),
      );
      expect(scrubEvent(event, Hint()), isNull);
    });

    test('удаляет личность и запрос', () {
      final event = SentryEvent(message: SentryMessage('boom'))
        ..user = SentryUser(id: '1', email: 'a@b.c')
        ..request = SentryRequest(url: 'https://x')
        ..serverName = 'srv';

      final clean = scrubEvent(event, Hint())!;
      expect(clean.user, isNull);
      expect(clean.request, isNull);
      expect(clean.serverName, isNull);
    });

    test('вычищает чувствительные теги и extra, оставляя остальное', () {
      final event = SentryEvent(message: SentryMessage('boom'))
        ..tags = {'os': 'android', 'private_key': 'SECRET'}
        // ignore: deprecated_member_use
        ..extra = {'server_id': 3, 'endpoint': 'ru2.srv:47300'};

      final clean = scrubEvent(event, Hint())!;
      expect(clean.tags, {'os': 'android'});
      // ignore: deprecated_member_use
      expect(clean.extra, {'server_id': 3});
    });

    test('выбрасывает событие с ключом в исключении', () {
      final event = SentryEvent(
        exceptions: [
          SentryException(type: 'Error', value: 'PresharedKey=SECRET'),
        ],
      );
      expect(scrubEvent(event, Hint()), isNull);
    });

    test('фильтрует бредкрамбы с чувствительным текстом', () {
      final event = SentryEvent(message: SentryMessage('boom'))
        ..breadcrumbs = [
          Breadcrumb(message: 'нажали кнопку'),
          Breadcrumb(message: 'ключ: HeaderProtectionKey=SECRET'),
        ];

      final clean = scrubEvent(event, Hint())!;
      expect(clean.breadcrumbs, hasLength(1));
      expect(clean.breadcrumbs!.first.message, 'нажали кнопку');
    });
  });
}
