import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/api/models.dart';
import 'package:jatare_app/state/cache_storage.dart';

void main() {
  late Directory dir;
  late AppCacheStorage cache;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('jatare-cache-test');
    cache = AppCacheStorage(directory: () async => dir);
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('пустой кэш — пустые данные', () async {
    final data = await cache.read();
    expect(data.customer, isNull);
    expect(data.servers, isEmpty);
    expect(data.subscription, isNull);
  });

  test('сохраняет и читает профиль, серверы и подписку', () async {
    await cache.writeCustomer(
      const Customer(id: 1, fullName: 'Иван', telegramId: 42),
    );
    await cache.writeServers([
      const VpnServer(id: 1, name: 'DE1', flag: '🇩🇪', isDefault: true),
      const VpnServer(id: 2, name: 'RU2', isCascade: true, exitFlag: '🇫🇮',
          exitCountry: 'Финляндия', configName: 'RU2FI1'),
    ]);
    await cache.writeSubscription(
      Subscription(
        isActive: true,
        activeUntil: DateTime.utc(2026, 12, 31),
        trialAvailable: false,
      ),
    );

    final data = await cache.read();
    expect(data.customer?.id, 1);
    expect(data.customer?.fullName, 'Иван');
    expect(data.customer?.telegramId, 42);
    expect(data.servers.map((s) => s.name), ['DE1', 'RU2']);
    expect(data.servers[1].isCascade, isTrue);
    expect(data.servers[1].exitFlag, '🇫🇮');
    expect(data.servers[1].exitCountry, 'Финляндия');
    expect(data.servers[1].configName, 'RU2FI1');
    expect(data.subscription?.isActive, isTrue);
    expect(data.subscription?.activeUntil, DateTime.utc(2026, 12, 31));
  });

  test('запись секции не затирает остальные', () async {
    await cache.writeCustomer(const Customer(id: 1, fullName: 'Иван'));
    await cache.writeServers([const VpnServer(id: 1, name: 'DE1')]);

    // Перезаписываем только серверы — профиль должен остаться.
    await cache.writeServers([const VpnServer(id: 2, name: 'FI1')]);

    final data = await cache.read();
    expect(data.customer?.fullName, 'Иван');
    expect(data.servers.single.name, 'FI1');
  });

  test('clearPersonal чистит профиль и подписку, но оставляет серверы', () async {
    await cache.writeCustomer(const Customer(id: 1, fullName: 'Иван'));
    await cache.writeServers([const VpnServer(id: 1, name: 'DE1')]);
    await cache.writeSubscription(const Subscription(isActive: true));

    await cache.clearPersonal();

    final data = await cache.read();
    expect(data.customer, isNull);
    expect(data.subscription, isNull);
    expect(data.servers.single.name, 'DE1');
  });

  test('повреждённый файл не роняет чтение', () async {
    final file = File('${dir.path}/jatare-cache.json');
    await file.writeAsString('{ это не JSON');

    final data = await cache.read();
    expect(data.customer, isNull);
    expect(data.servers, isEmpty);
  });
}
