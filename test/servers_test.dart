import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jatare_app/api/jatare_api.dart';
import 'package:jatare_app/api/models.dart';
import 'package:jatare_app/state/cache_storage.dart';
import 'package:jatare_app/state/server_storage.dart';
import 'package:jatare_app/state/servers.dart';
import 'package:jatare_app/state/session.dart';

VpnServer _server(int id, {String name = ''}) => VpnServer(id: id, name: name);

/// Хранилище в памяти: настоящий `flutter_secure_storage` требует платформы.
class _FakeStorage extends ServerSelectionStorage {
  _FakeStorage() : super(storage: const FlutterSecureStorage());

  int? stored;

  @override
  Future<int?> read() async => stored;

  @override
  Future<void> write(int serverId) async => stored = serverId;

  @override
  Future<void> clear() async => stored = null;
}

/// Кэш в памяти для проверки фолбэка списка серверов.
class _FakeCache extends AppCacheStorage {
  _FakeCache({this.servers = const []});

  List<VpnServer> servers;

  @override
  Future<CachedData> read() async => CachedData(servers: servers);

  @override
  Future<void> writeServers(List<VpnServer> value) async => servers = value;
}

void main() {
  group('resolveSelectedServer', () {
    test('пустой список — null', () {
      expect(resolveSelectedServer(const [], 5), isNull);
    });

    test('без сохранённого выбора — рекомендуемый (первый)', () {
      final servers = [_server(1, name: 'DE1'), _server(2, name: 'RU1')];
      expect(resolveSelectedServer(servers, null)?.id, 1);
    });

    test('сохранённый сервер находится по id', () {
      final servers = [_server(1, name: 'DE1'), _server(2, name: 'RU1')];
      expect(resolveSelectedServer(servers, 2)?.id, 2);
    });

    test('недоступный сохранённый сервер — падаем на рекомендуемый', () {
      final servers = [_server(1, name: 'DE1'), _server(3, name: 'NL1')];
      expect(resolveSelectedServer(servers, 2)?.id, 1);
    });

    test('сохранённый занятый сервер пропускаем — берём первый выбираемый', () {
      final servers = [
        _server(1, name: 'DE1'),
        const VpnServer(id: 2, name: 'FULL', isFull: true),
      ];
      expect(resolveSelectedServer(servers, 2)?.id, 1);
    });

    test('без сохранённого выбора занятый первым пропускаем', () {
      final servers = [
        const VpnServer(id: 1, name: 'FULL', isFull: true),
        _server(2, name: 'DE1'),
      ];
      expect(resolveSelectedServer(servers, null)?.id, 2);
    });
  });

  group('SelectedServerIdController', () {
    test('сохраняет выбор в хранилище', () async {
      final storage = _FakeStorage();
      final container = ProviderContainer.test(
        overrides: [
          serverSelectionStorageProvider.overrideWithValue(storage),
        ],
      );

      await container.read(selectedServerIdProvider.notifier).select(7);

      expect(container.read(selectedServerIdProvider), 7);
      expect(storage.stored, 7);
    });

    test('восстанавливает выбор при старте', () async {
      final storage = _FakeStorage()..stored = 42;
      final container = ProviderContainer.test(
        overrides: [
          serverSelectionStorageProvider.overrideWithValue(storage),
        ],
      );

      container.read(selectedServerIdProvider);
      await container.pump();
      await Future<void>.delayed(Duration.zero);

      expect(container.read(selectedServerIdProvider), 42);
    });

    test('без сохранённого выбора остаётся null', () async {
      final storage = _FakeStorage();
      final container = ProviderContainer.test(
        overrides: [
          serverSelectionStorageProvider.overrideWithValue(storage),
        ],
      );

      container.read(selectedServerIdProvider);
      await container.pump();
      await Future<void>.delayed(Duration.zero);

      expect(container.read(selectedServerIdProvider), isNull);
    });

    test('restored завершается после чтения сохранённого выбора', () async {
      final storage = _FakeStorage()..stored = 42;
      final container = ProviderContainer.test(
        overrides: [
          serverSelectionStorageProvider.overrideWithValue(storage),
        ],
      );

      await container.read(selectedServerIdProvider.notifier).restored;

      expect(container.read(selectedServerIdProvider), 42);
    });

    test('restored завершается и без сохранённого выбора', () async {
      final storage = _FakeStorage();
      final container = ProviderContainer.test(
        overrides: [
          serverSelectionStorageProvider.overrideWithValue(storage),
        ],
      );

      await container.read(selectedServerIdProvider.notifier).restored;

      expect(container.read(selectedServerIdProvider), isNull);
    });
  });

  group('автоподключение — выбор сохранённого сервера', () {
    test('после восстановления выбора и загрузки списка берётся сохранённый',
        () async {
      // Повторяем порядок автоподключения: дождаться восстановления выбранного
      // id и загрузки списка, и только потом читать `selectedServerProvider`.
      // Иначе он вернул бы первый (рекомендуемый) сервер.
      final storage = _FakeStorage()..stored = 2;
      final cache = _FakeCache();
      final container = ProviderContainer.test(
        overrides: [
          serverSelectionStorageProvider.overrideWithValue(storage),
          appCacheStorageProvider.overrideWithValue(cache),
          apiProvider.overrideWithValue(
            JatareApi(
              httpClient: MockClient(
                (_) async => http.Response(
                  '{"servers":[{"id":1,"name":"RU1-DE1"},{"id":2,"name":"FI1"}]}',
                  200,
                ),
              ),
            ),
          ),
        ],
      );

      // Держим подписку: `serversProvider` — autoDispose.
      final sub = container.listen(serversProvider, (_, __) {});
      await container.read(selectedServerIdProvider.notifier).restored;
      await container.read(serversProvider.future);

      expect(container.read(selectedServerProvider)?.name, 'FI1');
      sub.close();
    });
  });

  group('serversProvider — фолбэк на кэш', () {
    test('сеть недоступна — отдаёт закешированный список', () async {
      final cache = _FakeCache(
        servers: [const VpnServer(id: 1, name: 'DE1')],
      );
      final container = ProviderContainer.test(
        overrides: [
          appCacheStorageProvider.overrideWithValue(cache),
          apiProvider.overrideWithValue(
            JatareApi(
              httpClient: MockClient(
                (_) => Future<http.Response>.error(
                  http.ClientException('нет сети'),
                ),
              ),
            ),
          ),
        ],
      );

      final servers = await container.read(serversProvider.future);
      expect(servers.single.name, 'DE1');
    });

    test('сеть недоступна и кэша нет — пробрасывает ошибку', () async {
      final container = ProviderContainer.test(
        overrides: [
          appCacheStorageProvider.overrideWithValue(_FakeCache()),
          apiProvider.overrideWithValue(
            JatareApi(
              httpClient: MockClient(
                (_) => Future<http.Response>.error(
                  http.ClientException('нет сети'),
                ),
              ),
            ),
          ),
        ],
      );
      // Держим подписку: без неё autoDispose-провайдер уничтожается во время
      // загрузки и бросает ProviderDisposedException вместо ошибки запроса.
      final sub = container.listen(serversProvider, (_, __) {});
      // Ждём, пока провайдер перейдёт в состояние ошибки.
      await container.pump();
      await Future<void>.delayed(Duration.zero);

      expect(container.read(serversProvider).hasError, isTrue);
      expect(container.read(serversProvider).error, isA<ApiException>());
      sub.close();
    });

    test('успешный ответ перезаписывает кэш', () async {
      final cache = _FakeCache(
        servers: [const VpnServer(id: 1, name: 'OLD')],
      );
      final container = ProviderContainer.test(
        overrides: [
          appCacheStorageProvider.overrideWithValue(cache),
          apiProvider.overrideWithValue(
            JatareApi(
              httpClient: MockClient(
                (_) async => http.Response(
                  '{"servers":[{"id":2,"name":"FI1"}]}',
                  200,
                ),
              ),
            ),
          ),
        ],
      );

      final servers = await container.read(serversProvider.future);
      expect(servers.single.name, 'FI1');
      await Future<void>.delayed(Duration.zero);
      expect(cache.servers.single.name, 'FI1');
    });
  });
}

