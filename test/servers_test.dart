import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jatare_app/api/models.dart';
import 'package:jatare_app/state/server_storage.dart';
import 'package:jatare_app/state/servers.dart';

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
  });
}

