import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/jatare_api.dart';
import '../api/models.dart';
import 'session.dart';

/// Список доступных серверов. Рекомендуемый бэкенд отдаёт первым.
final serversProvider = FutureProvider.autoDispose<List<VpnServer>>((ref) async {
  final api = ref.watch(apiProvider);
  if (api == null) return const [];
  return api.servers();
});

/// Подписка клиента.
final subscriptionProvider =
    FutureProvider.autoDispose<Subscription>((ref) async {
  final api = ref.watch(apiProvider);
  if (api == null) return const Subscription(isActive: false);
  return api.subscription();
});

/// Тарифы. Публичный эндпоинт — доступен без входа.
final plansProvider = FutureProvider.autoDispose<List<Plan>>((ref) async {
  final api = ref.watch(apiProvider) ?? JatareApi();
  return api.plans();
});

/// Выбранный сервер (для экрана подключения и списка).
final selectedServerProvider =
    NotifierProvider<SelectedServerController, VpnServer?>(
  SelectedServerController.new,
);

/// Хранит выбранный сервер в памяти на время сессии.
class SelectedServerController extends Notifier<VpnServer?> {
  @override
  VpnServer? build() => null;

  void select(VpnServer server) => state = server;
}
