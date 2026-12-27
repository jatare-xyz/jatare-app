import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../api/models.dart';

/// Локальный кэш данных API (профиль, серверы, подписка).
final appCacheStorageProvider =
    Provider<AppCacheStorage>((ref) => AppCacheStorage());

/// Локальный кэш данных API — чтобы приложение запускалось без сети.
///
/// Если API недоступен, экран запуска всё равно должен открыться: показываем
/// последний успешно загруженный профиль, список серверов и подписку. Данные
/// лежат в JSON-файле в каталоге поддержки приложения (не во временном —
/// система его не чистит, кэш живёт между запусками).
///
/// Ошибки хранилища не критичны: их молча игнорируем, как и в остальных
/// хранилищах проекта (токен, выбранный сервер). Кэш — подсказка, а не истина.
class AppCacheStorage {
  AppCacheStorage({Future<Directory> Function()? directory})
      : _directory = directory ?? getApplicationSupportDirectory;

  static const _fileName = 'jatare-cache.json';

  final Future<Directory> Function() _directory;

  /// Читает весь кэш одним объектом. `null` — кэша нет или он повреждён.
  Future<CachedData> read() async {
    try {
      final file = await _file();
      if (!await file.exists()) return const CachedData();
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const CachedData();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return CachedData.fromJson(json);
    } catch (_) {
      return const CachedData();
    }
  }

  /// Сохраняет профиль клиента, не трогая остальные секции.
  Future<void> writeCustomer(Customer? customer) async {
    await _update((data) => data.copyWith(customer: customer));
  }

  /// Сохраняет список серверов, не трогая остальные секции.
  Future<void> writeServers(List<VpnServer> servers) async {
    await _update((data) => data.copyWith(servers: servers));
  }

  /// Сохраняет подписку, не трогая остальные секции.
  Future<void> writeSubscription(Subscription? subscription) async {
    await _update((data) => data.copyWith(subscription: subscription));
  }

  /// Удаляет кэш профиля и подписки, оставляя список серверов.
  ///
  /// Список серверов не персональный и пригодится после повторного входа, а
  /// профиль и подписка после выхода неактуальны.
  Future<void> clearPersonal() async {
    await _update(
      (data) => CachedData(servers: data.servers),
    );
  }

  Future<void> _update(CachedData Function(CachedData) change) async {
    try {
      final data = change(await read());
      final file = await _file();
      await file.writeAsString(jsonEncode(data.toJson()));
    } catch (_) {
      // Не сохранилось — при следующем запуске покажем то, что было.
    }
  }

  Future<File> _file() async {
    final dir = await _directory();
    return File('${dir.path}/$_fileName');
  }
}

/// Данные, которые приложение помнит между запусками.
class CachedData {
  const CachedData({
    this.customer,
    this.servers = const [],
    this.subscription,
  });

  final Customer? customer;
  final List<VpnServer> servers;
  final Subscription? subscription;

  factory CachedData.fromJson(Map<String, dynamic> json) {
    final customer = json['customer'];
    final subscription = json['subscription'];
    final servers = json['servers'];
    return CachedData(
      customer: customer is Map<String, dynamic>
          ? Customer.fromJson(customer)
          : null,
      servers: servers is List
          ? servers
              .whereType<Map<String, dynamic>>()
              .map(VpnServer.fromJson)
              .toList(growable: false)
          : const [],
      subscription: subscription is Map<String, dynamic>
          ? Subscription.fromJson(subscription)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'customer': customer?.toJson(),
        'servers': servers.map((s) => s.toJson()).toList(growable: false),
        'subscription': subscription?.toJson(),
      };

  CachedData copyWith({
    Customer? customer,
    List<VpnServer>? servers,
    Subscription? subscription,
  }) =>
      CachedData(
        customer: customer ?? this.customer,
        servers: servers ?? this.servers,
        subscription: subscription ?? this.subscription,
      );
}
