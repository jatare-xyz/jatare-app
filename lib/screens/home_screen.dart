import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/models.dart';
import '../state/servers.dart';
import '../state/session.dart';
import '../state/tunnel.dart';
import '../theme/jatare_logo.dart';
import '../theme/jatare_theme.dart';
import '../widgets/jatare_widgets.dart';
import '../widgets/trial_offer.dart';
import '../widgets/update_banner.dart';

/// Главный экран: состояние подключения, выбранный сервер, статистика.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider).value;
    final customer = session is SessionSignedIn ? session.customer : null;
    final tunnel = ref.watch(tunnelControllerProvider);
    final selected = ref.watch(selectedServerProvider);
    final servers = ref.watch(serversProvider);

    return Scaffold(
      appBar: AppBar(
        title: const JatareLogo(markSize: 24),
        actions: [
          IconButton(
            tooltip: 'Аккаунт',
            icon: const Icon(Icons.person_outline_rounded),
            onPressed: () => context.push('/account'),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: JatareColors.coral,
        onRefresh: () async {
          ref.invalidate(serversProvider);
          ref.invalidate(subscriptionProvider);
          await ref.read(sessionProvider.notifier).refreshProfile();
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            const UpdateBanner(),
            if (customer != null)
              Text(
                'Здравствуйте, ${customer.displayName}',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            const SizedBox(height: 6),
            _SubscriptionLine(
              isActive: customer?.hasActiveSubscription ?? false,
            ),
            const TrialOfferCard(),
            const SizedBox(height: 24),
            _ConnectPanel(tunnel: tunnel),
            const SizedBox(height: 24),
            _ServerSelector(
              servers: servers,
              selected: selected,
            ),
          ],
        ),
      ),
    );
  }
}

class _SubscriptionLine extends ConsumerWidget {
  const _SubscriptionLine({required this.isActive});

  final bool isActive;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = JatarePalette.of(context);
    final sub = ref.watch(subscriptionProvider).value;
    final until = sub?.activeUntil;
    final text = isActive && until != null
        ? 'Подписка активна до ${_formatDate(until)}'
        : 'Подписка не активна';
    return Row(
      children: [
        StatusDot(
          color: isActive ? JatareColors.online : JatareColors.offline,
        ),
        const SizedBox(width: 8),
        Text(text, style: TextStyle(color: p.muted, fontSize: 14)),
      ],
    );
  }

  String _formatDate(DateTime date) {
    const months = [
      'января', 'февраля', 'марта', 'апреля', 'мая', 'июня',
      'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря',
    ];
    final local = date.toLocal();
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }
}

/// Большая кнопка подключения с индикацией состояния.
class _ConnectPanel extends ConsumerWidget {
  const _ConnectPanel({required this.tunnel});

  final TunnelStatus tunnel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = JatarePalette.of(context);
    final controller = ref.read(tunnelControllerProvider.notifier);
    final isUp = tunnel.isUp;
    final busy = tunnel.isBusy;
    final address = tunnel.address;

    return JatareCard(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
      child: Column(
        children: [
          _StatusRing(state: tunnel.state),
          const SizedBox(height: 20),
          Text(
            _statusTitle(tunnel.state),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 6),
          Text(
            tunnel.serverLabel ?? 'Выберите сервер и подключитесь',
            style: TextStyle(color: p.muted, fontSize: 14),
            textAlign: TextAlign.center,
          ),
          if (isUp && address != null && address.isNotEmpty) ...[
            const SizedBox(height: 10),
            _TunnelAddressRow(address: address),
          ],
          if (tunnel.error != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: p.tint,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                tunnel.error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: p.onTint, fontSize: 13.5, height: 1.4),
              ),
            ),
          ],
          const SizedBox(height: 24),
          JatareButton(
            label: isUp ? 'Отключить' : 'Подключить',
            icon: isUp ? Icons.power_settings_new_rounded : Icons.bolt_rounded,
            loading: busy,
            onPressed: busy
                ? null
                : () => isUp
                    ? controller.disconnect()
                    : _connect(context, ref),
          ),
          if (isUp) ...[
            const SizedBox(height: 18),
            _StatsRow(stats: tunnel.stats),
          ],
        ],
      ),
    );
  }

  String _statusTitle(TunnelState state) => switch (state) {
        TunnelState.up => 'Подключено',
        TunnelState.connecting => 'Подключаемся…',
        TunnelState.disconnecting => 'Отключаемся…',
        TunnelState.down => 'Не подключено',
      };

  /// Подключает, предварительно предупредив о чужом VPN.
  ///
  /// Если в системе уже поднят другой VPN (в том числе в режиме «Always-on»),
  /// наш туннель может не подняться или остаться без трафика. Показываем
  /// понятное предупреждение; пользователь решает, продолжать ли.
  Future<void> _connect(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(tunnelControllerProvider.notifier);
    final conflict = await ref.read(tunnelProvider).vpnConflict();
    if (!conflict.hasConflict) {
      await controller.connect();
      return;
    }
    if (!context.mounted) return;

    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Обнаружен другой VPN'),
        content: Text(_conflictMessage(conflict)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Всё равно подключить',
              style: TextStyle(color: JatareColors.coral),
            ),
          ),
        ],
      ),
    );
    if (proceed == true) {
      await controller.connect();
    }
  }

  String _conflictMessage(VpnConflict conflict) {
    if (conflict.alwaysOnOtherApp) {
      return 'В настройках системы выбран постоянный VPN (Always-on) для другого '
          'приложения. Пока он включён, подключение может не работать. '
          'Отключите его в настройках Android («Настройки» → «Сеть и интернет» → '
          '«VPN»), затем попробуйте снова.';
    }
    return 'Сейчас включён VPN другого приложения. Android разрешает только один '
        'активный VPN: при подключении наш заменит его. Продолжить?';
  }
}

/// Кольцо-индикатор вокруг знака бренда.
class _StatusRing extends StatelessWidget {
  const _StatusRing({required this.state});

  final TunnelState state;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    final active = state == TunnelState.up;
    final busy = state == TunnelState.connecting ||
        state == TunnelState.disconnecting;

    return SizedBox(
      width: 132,
      height: 132,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (busy)
            const SizedBox(
              width: 132,
              height: 132,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: JatareColors.coral,
              ),
            )
          else
            Container(
              width: 132,
              height: 132,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: active ? JatareColors.coral : p.line,
                  width: active ? 3 : 1.5,
                ),
                color: active ? p.tint : Colors.transparent,
              ),
            ),
          JatareMark(size: 62, color: active ? JatareColors.ink : p.text),
        ],
      ),
    );
  }
}

/// Строка с IP-адресом подключённого интерфейса туннеля.
class _TunnelAddressRow extends StatelessWidget {
  const _TunnelAddressRow({required this.address});

  final String address;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    // Адрес приходит в CIDR (`10.8.3.3/32`) — для показа оставляем только IP.
    final ip = address.contains('/') ? address.split('/').first : address;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: p.soft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.language_rounded, size: 14, color: p.muted),
          const SizedBox(width: 6),
          Text(
            'Ваш IP: $ip',
            style: TextStyle(color: p.muted, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.stats});

  final TunnelStats stats;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _Stat(label: 'Получено', value: _bytes(stats.rxBytes), muted: p.muted),
        Container(width: 1, height: 34, color: p.line),
        _Stat(label: 'Отправлено', value: _bytes(stats.txBytes), muted: p.muted),
      ],
    );
  }

  static String _bytes(int value) {
    if (value < 1024) return '$value Б';
    if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} КБ';
    if (value < 1024 * 1024 * 1024) {
      return '${(value / 1024 / 1024).toStringAsFixed(1)} МБ';
    }
    return '${(value / 1024 / 1024 / 1024).toStringAsFixed(2)} ГБ';
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, required this.muted});

  final String label;
  final String value;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            fontFamily: 'InterDisplay',
            fontWeight: FontWeight.w700,
            fontSize: 17,
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(color: muted, fontSize: 12.5)),
      ],
    );
  }
}

/// Карточка выбора сервера.
class _ServerSelector extends StatelessWidget {
  const _ServerSelector({
    required this.servers,
    required this.selected,
  });

  final AsyncValue<List<VpnServer>> servers;
  final VpnServer? selected;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Сервер', style: Theme.of(context).textTheme.titleLarge),
            const Spacer(),
            TextButton(
              onPressed: () => context.push('/servers'),
              child: const Text('Все серверы'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        servers.when(
          loading: () => const JatareCard(
            child: SizedBox(height: 64, child: JatareLoader()),
          ),
          error: (e, _) => JatareCard(
            child: Text(
              'Не удалось загрузить серверы',
              style: TextStyle(color: p.muted),
            ),
          ),
          data: (list) {
            if (list.isEmpty) {
              return JatareCard(
                child: Text(
                  'Нет доступных серверов',
                  style: TextStyle(color: p.muted),
                ),
              );
            }
            // `selected` уже разрешён в рекомендуемый (первый), если выбор
            // не сделан, — здесь только показываем его.
            final current = selected ?? list.first;
            return ServerTile(server: current, onTap: () => context.push('/servers'));
          },
        ),
      ],
    );
  }
}

/// Строка сервера — используется на главном и на экране списка.
class ServerTile extends StatelessWidget {
  const ServerTile({
    super.key,
    required this.server,
    this.onTap,
    this.trailing,
    this.selected = false,
  });

  final VpnServer server;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    // Занятые серверы выбрать нельзя: гасим карточку и не даём нажать.
    final enabled = server.canSelect;
    final dotColor = server.isFull
        ? JatareColors.busy
        : (server.isOnline ? JatareColors.online : JatareColors.offline);
    final dim = enabled ? 1.0 : 0.45;

    return Opacity(
      opacity: dim,
      child: JatareCard(
        onTap: enabled ? onTap : null,
        highlighted: selected,
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: p.soft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                server.displayFlag.isNotEmpty ? server.displayFlag : '🌐',
                style: const TextStyle(fontSize: 22),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    server.displayTitle,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 15.5,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      StatusDot(color: dotColor),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          server.statusText,
                          style: TextStyle(color: p.muted, fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (server.isCascade || server.isDefault) ...[
              const SizedBox(width: 10),
              // Бейджи столбиком по правому краю, чтобы не занимать всю строку.
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (server.isDefault)
                    const JatareTag(label: 'Рекомендуем'),
                  if (server.isDefault && server.isCascade)
                    const SizedBox(height: 6),
                  if (server.isCascade)
                    const JatareTag(label: 'Каскад', accent: true),
                ],
              ),
            ],
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ],
        ),
      ),
    );
  }
}
