import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jatare_app/api/jatare_api.dart';
import 'package:jatare_app/api/models.dart';
import 'package:jatare_app/state/cache_storage.dart';
import 'package:jatare_app/state/session.dart';
import 'package:jatare_app/state/token_storage.dart';

/// Токен в памяти.
class _FakeTokenStorage extends TokenStorage {
  _FakeTokenStorage(this.token);

  String? token;

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String value) async => token = value;

  @override
  Future<void> clear() async => token = null;
}

/// Кэш в памяти.
class _FakeCache extends AppCacheStorage {
  _FakeCache({this.customer});

  Customer? customer;
  List<VpnServer> servers = const [];
  Subscription? subscription;

  @override
  Future<CachedData> read() async => CachedData(
        customer: customer,
        servers: servers,
        subscription: subscription,
      );

  @override
  Future<void> writeCustomer(Customer? value) async => customer = value;

  @override
  Future<void> writeServers(List<VpnServer> value) async => servers = value;

  @override
  Future<void> writeSubscription(Subscription? value) async =>
      subscription = value;

  @override
  Future<void> clearPersonal() async {
    customer = null;
    subscription = null;
  }
}

ProviderContainer _container({
  required _FakeTokenStorage tokens,
  required _FakeCache cache,
  required http.Client httpClient,
}) =>
    ProviderContainer.test(
      overrides: [
        tokenStorageProvider.overrideWithValue(tokens),
        appCacheStorageProvider.overrideWithValue(cache),
        apiFactoryProvider.overrideWithValue(
          () => JatareApi(httpClient: httpClient),
        ),
      ],
    );

void main() {
  group('SessionController.build', () {
    test('без токена — не авторизован', () async {
      final container = _container(
        tokens: _FakeTokenStorage(null),
        cache: _FakeCache(),
        httpClient: MockClient((_) async => http.Response('{}', 200)),
      );

      final session = await container.read(sessionProvider.future);
      expect(session, isA<SessionSignedOut>());
    });

    test('успешный /me — вход и запись профиля в кэш', () async {
      final cache = _FakeCache();
      final container = _container(
        tokens: _FakeTokenStorage('tok'),
        cache: cache,
        httpClient: MockClient(
          (request) async => request.url.path.endsWith('/me')
              ? http.Response('{"id":7,"full_name":"Ivan"}', 200)
              : http.Response('{}', 200),
        ),
      );

      final session = await container.read(sessionProvider.future);
      expect(session, isA<SessionSignedIn>());
      expect((session as SessionSignedIn).customer.id, 7);
      // Запись в кэш — fire-and-forget; даём микрозадаче выполниться.
      await Future<void>.delayed(Duration.zero);
      expect(cache.customer?.id, 7);
    });

    test('401 — разлогин: токен и персональный кэш очищены', () async {
      final tokens = _FakeTokenStorage('tok');
      final cache = _FakeCache(customer: const Customer(id: 1));
      final container = _container(
        tokens: tokens,
        cache: cache,
        httpClient: MockClient(
          (_) async => http.Response('{"detail":"unauthorized"}', 401),
        ),
      );

      final session = await container.read(sessionProvider.future);
      expect(session, isA<SessionSignedOut>());
      expect(tokens.token, isNull);
      expect(cache.customer, isNull);
    });

    test('сеть недоступна + есть кэш — вход с кэшированным профилем', () async {
      final tokens = _FakeTokenStorage('tok');
      final cache = _FakeCache(customer: const Customer(id: 5, fullName: 'Кэш'));
      final container = _container(
        tokens: tokens,
        cache: cache,
        httpClient: MockClient(
          (_) => Future<http.Response>.error(http.ClientException('нет сети')),
        ),
      );

      final session = await container.read(sessionProvider.future);
      expect(session, isA<SessionSignedIn>());
      expect((session as SessionSignedIn).customer.id, 5);
      expect(session.customer.fullName, 'Кэш');
      // Токен сохраняем — это не разлогин, сеть вернётся.
      expect(tokens.token, 'tok');
    });

    test('сеть недоступна и кэша нет — экран входа, токен сохранён', () async {
      final tokens = _FakeTokenStorage('tok');
      final container = _container(
        tokens: tokens,
        cache: _FakeCache(),
        httpClient: MockClient(
          (_) => Future<http.Response>.error(http.ClientException('нет сети')),
        ),
      );

      final session = await container.read(sessionProvider.future);
      expect(session, isA<SessionSignedOut>());
      expect(tokens.token, 'tok');
    });
  });
}
