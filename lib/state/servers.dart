import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analytics/analytics.dart';
import '../api/jatare_api.dart';
import '../api/models.dart';
import 'analytics.dart';
import 'cache_storage.dart';
import 'server_storage.dart';
import 'session.dart';

/// Список доступных серверов. Рекомендуемый бэкенд отдаёт первым.
///
/// Если API недоступен, отдаём последний закешированный список: показать
/// устаревшие серверы лучше, чем «не удалось загрузить». Свежий ответ сети
/// перезаписывает кэш.
final serversProvider = FutureProvider.autoDispose<List<VpnServer>>((ref) async {
  final api = ref.watch(apiProvider);
  final cache = ref.watch(appCacheStorageProvider);
  if (api == null) return const [];
  try {
    final servers = await api.servers();
    unawaited(cache.writeServers(servers));
    return servers;
  } on ApiException {
    final cached = await cache.read();
    if (cached.servers.isNotEmpty) return cached.servers;
    rethrow;
  }
});

/// Подписка клиента.
///
/// Как и список серверов, при недоступном API отдаём последнее закешированное
/// значение, чтобы главный экран не оставался пустым без сети.
final subscriptionProvider =
    FutureProvider.autoDispose<Subscription>((ref) async {
  final api = ref.watch(apiProvider);
  final cache = ref.watch(appCacheStorageProvider);
  if (api == null) return const Subscription(isActive: false);
  try {
    final subscription = await api.subscription();
    unawaited(cache.writeSubscription(subscription));
    return subscription;
  } on ApiException {
    final cached = await cache.read();
    if (cached.subscription != null) return cached.subscription!;
    rethrow;
  }
});

/// Реферальная программа клиента: персональная ссылка и число приведённых.
final referralProvider = FutureProvider.autoDispose<Referral>((ref) async {
  final api = ref.watch(apiProvider);
  if (api == null) return const Referral();
  return api.referral();
});

/// Тарифы. Публичный эндпоинт — доступен без входа.
final plansProvider = FutureProvider.autoDispose<List<Plan>>((ref) async {
  final api = ref.watch(apiProvider) ?? JatareApi();
  return api.plans();
});

/// Хранилище выбранного сервера (между запусками приложения).
final serverSelectionStorageProvider =
    Provider<ServerSelectionStorage>((ref) => ServerSelectionStorage());

/// Идентификатор выбранного сервера. Хранится между запусками: пользователь
/// выбирает сервер один раз, и он не сбрасывается на рекомендуемый после
/// перезапуска приложения.
final selectedServerIdProvider =
    NotifierProvider<SelectedServerIdController, int?>(
  SelectedServerIdController.new,
);

/// Хранит выбранный сервер между запусками.
///
/// `null` — пользователь ещё не выбирал сервер (или выбор недоступен): тогда
/// показываем рекомендуемый (первый в списке). Явный выбор сохраняется в
/// защищённом хранилище и восстанавливается при следующем старте.
class SelectedServerIdController extends Notifier<int?> {
  Completer<void>? _restored;

  /// Завершается, когда сохранённый выбор прочитан из хранилища.
  ///
  /// Нужно автоподключению: до окончания восстановления [state] ещё `null`, и
  /// подключение ушло бы к рекомендуемому серверу вместо выбранного.
  Future<void> get restored => _restored?.future ?? Future<void>.value();

  @override
  int? build() {
    _restored = Completer<void>();
    unawaited(_restore());
    return null;
  }

  Future<void> _restore() async {
    try {
      final id = await ref.read(serverSelectionStorageProvider).read();
      if (id != null) state = id;
    } finally {
      _restored?.complete();
    }
  }

  /// Запоминает выбор пользователя и сохраняет его между запусками.
  Future<void> select(int serverId) async {
    state = serverId;
    await ref.read(serverSelectionStorageProvider).write(serverId);
    final servers = ref.read(serversProvider).value ?? const <VpnServer>[];
    final server = servers.where((s) => s.id == serverId).firstOrNull;
    ref.read(analyticsProvider).event(
          AnalyticsEventName.serverSelected,
          props: {
            'server_id': serverId,
            if (server != null) 'server_name': server.name,
            if (server != null) 'is_cascade': server.isCascade,
          },
        );
  }
}

/// Выбранный сервер для экрана подключения и списка.
///
/// Если пользователь ничего не выбирал (или сохранённый сервер больше
/// недоступен) — рекомендуемый, то есть первый в списке.
final selectedServerProvider = Provider<VpnServer?>((ref) {
  final servers = ref.watch(serversProvider).value ?? const <VpnServer>[];
  final savedId = ref.watch(selectedServerIdProvider);
  return resolveSelectedServer(servers, savedId);
});

/// Выбирает сервер из списка: сохранённый по идентификатору, иначе рекомендуемый
/// (первый). Чистая функция — чтобы покрыть выбор тестами.
///
/// Занятые серверы выбрать нельзя, поэтому сохранённый, но ставший занятым
/// сервер пропускаем и падаем на первый доступный для выбора.
VpnServer? resolveSelectedServer(List<VpnServer> servers, int? savedId) {
  if (servers.isEmpty) return null;
  if (savedId != null) {
    for (final server in servers) {
      if (server.id == savedId && server.canSelect) return server;
    }
  }
  for (final server in servers) {
    if (server.canSelect) return server;
  }
  return servers.first;
}
