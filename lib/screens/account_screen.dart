import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/models.dart';
import '../app/app_version.dart';
import '../app/autostart.dart';
import '../bot_links.dart';
import '../state/analytics.dart';
import '../state/analytics_storage.dart';
import '../state/autostart.dart';
import '../state/servers.dart';
import '../state/session.dart';
import '../state/split_tunnel.dart';
import '../theme/jatare_theme.dart';
import '../tunnel/jatare_tunnel.dart';
import '../widgets/jatare_widgets.dart';
import '../widgets/referral_card.dart';
import '../widgets/trial_offer.dart';
import '../widgets/update_banner.dart';

/// Экран аккаунта: профиль, подписка, тарифы, выход.
class AccountScreen extends ConsumerWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = JatarePalette.of(context);
    final session = ref.watch(sessionProvider).value;
    final customer = session is SessionSignedIn ? session.customer : null;
    final subscription = ref.watch(subscriptionProvider);
    final plans = ref.watch(plansProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Аккаунт')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          const UpdateBanner(),
          JatareCard(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: p.tint,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.person_rounded,
                    color: p.onTint,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        customer?.displayName ?? '—',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 17,
                        ),
                      ),
                      if ((customer?.accountHandle ?? '').isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          customer!.accountHandle,
                          style: TextStyle(color: p.muted, fontSize: 13.5),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text('Подписка', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          subscription.when(
            loading: () => const JatareCard(
              child: SizedBox(height: 56, child: JatareLoader()),
            ),
            error: (e, _) => JatareCard(
              child: Text(
                'Не удалось загрузить подписку',
                style: TextStyle(color: p.muted),
              ),
            ),
            data: (sub) => JatareCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      StatusDot(
                        color: sub.isActive
                            ? JatareColors.online
                            : JatareColors.offline,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        sub.isActive ? 'Активна' : 'Не активна',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15.5,
                        ),
                      ),
                      if (sub.isTrial) ...[
                        const SizedBox(width: 8),
                        const JatareTag(label: 'Пробный период'),
                      ],
                    ],
                  ),
                  if (sub.activeUntil != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Действует до ${_formatDate(sub.activeUntil!)}',
                      style: TextStyle(color: p.muted, fontSize: 13.5),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const TrialOfferCard(),
          const ReferralCard(),
          const SizedBox(height: 20),
          if (launchSettingsSupported) ...[
            Text('Запуск', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 10),
            const _LaunchSettingsSection(),
            const SizedBox(height: 20),
          ],
          if (JatareTunnel.isSplitTunnelSupported) ...[
            Text('Подключение', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 10),
            const _SplitTunnelRow(),
            const SizedBox(height: 20),
          ],
          Text('Приватность', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          const _AnalyticsConsentRow(),
          const SizedBox(height: 20),
          Text('Тарифы', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          plans.when(
            loading: () => const JatareCard(
              child: SizedBox(height: 56, child: JatareLoader()),
            ),
            error: (e, _) => const SizedBox.shrink(),
            data: (list) => Column(
              children: [
                for (final plan in list) ...[
                  JatareCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                plan.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15.5,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${plan.months} мес.',
                                style: TextStyle(
                                  color: p.muted,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '${plan.price} ₽',
                              style: const TextStyle(
                                fontFamily: 'InterDisplay',
                                fontWeight: FontWeight.w700,
                                fontSize: 18,
                              ),
                            ),
                            Text(
                              '${plan.perMonth} ₽/мес',
                              style: TextStyle(
                                color: p.muted,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          JatareButton(
            label: _renewLabel(customer),
            icon: Icons.open_in_new_rounded,
            variant: JatareButtonVariant.secondary,
            onPressed: () => _openRenew(context, customer),
          ),
          const SizedBox(height: 28),
          JatareButton(
            label: 'Выйти',
            variant: JatareButtonVariant.secondary,
            onPressed: () => _confirmSignOut(context, ref),
          ),
          const SizedBox(height: 24),
          Center(
            child: Text(
              AppVersion.label,
              style: TextStyle(color: p.muted, fontSize: 12.5),
            ),
          ),
        ],
      ),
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

  /// Подпись кнопки покупки: ведём в бот той платформы, где клиент завёл аккаунт.
  String _renewLabel(Customer? customer) {
    if (customer?.telegramId != null) return 'Продлить в Telegram';
    if (customer?.vkId != null) return 'Продлить во ВКонтакте';
    return 'Продлить в боте';
  }

  /// Открывает бота, где оформляется подписка (ссылка приходит с бэкенда).
  Future<void> _openRenew(BuildContext context, Customer? customer) async {
    final link = customer?.botLink;
    if (link == null || link.isEmpty) return;
    final p = JatarePalette.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final opened = await openBotLink(link);
    if (!opened) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Не удалось открыть бота. Установлен ли мессенджер?',
            style: TextStyle(color: p.text),
          ),
          backgroundColor: p.card,
        ),
      );
    }
  }

  Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Выйти из аккаунта?'),
        content: const Text(
          'Ключ на этом устройстве перестанет работать. '
          'Войти можно снова через Telegram или ВКонтакте.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Выйти',
              style: TextStyle(color: JatareColors.coral),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(sessionProvider.notifier).signOut();
    }
  }
}

/// Раздел «Запуск»: автозапуск при входе в систему и автоподключение.
///
/// Обе настройки по умолчанию выключены — включаются только здесь, в профиле.
class _LaunchSettingsSection extends ConsumerWidget {
  const _LaunchSettingsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final launch = ref.watch(launchSettingsProvider);
    final controller = ref.read(launchSettingsProvider.notifier);

    return Column(
      children: [
        _ToggleRow(
          icon: Icons.power_settings_new_rounded,
          title: 'Запускать при входе в систему',
          subtitle: 'Приложение открывается свёрнутым в трей, VPN продолжает '
              'работать.',
          value: launch.autostart,
          enabled: !launch.loading,
          onChanged: (value) => unawaited(controller.setAutostart(value)),
        ),
        const SizedBox(height: 10),
        _ToggleRow(
          icon: Icons.bolt_rounded,
          title: 'Подключаться автоматически',
          subtitle: 'Поднимать VPN сразу при запуске приложения.',
          value: launch.autoconnect,
          enabled: !launch.loading,
          onChanged: (value) => unawaited(controller.setAutoconnect(value)),
        ),
        if (launch.error != null) ...[
          const SizedBox(height: 10),
          Text(
            launch.error!,
            style: const TextStyle(color: JatareColors.coral, fontSize: 13),
          ),
        ],
      ],
    );
  }
}

/// Карточка-переключатель с иконкой, заголовком и пояснением.
class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return JatareCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: p.text, size: 22),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(color: p.muted, fontSize: 13, height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: value,
            onChanged: enabled ? onChanged : null,
          ),
        ],
      ),
    );
  }
}

/// Переключатель «Помогать улучшать приложение» — согласие на аналитику.
///
/// Показывает текущее состояние и позволяет включить/выключить отправку.
/// Выключение останавливает Sentry и очищает очередь событий.
class _AnalyticsConsentRow extends ConsumerWidget {
  const _AnalyticsConsentRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = JatarePalette.of(context);
    final consent = ref.watch(consentProvider);
    final enabled = consent == ConsentStatus.granted;

    return JatareCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.insights_rounded, color: p.text, size: 22),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Помогать улучшать приложение',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5),
                ),
                const SizedBox(height: 4),
                Text(
                  enabled
                      ? 'Отправляем обезличенную статистику и отчёты о сбоях. '
                          'Без ключей, адресов и трафика.'
                      : 'Статистика и отчёты о сбоях не отправляются.',
                  style: TextStyle(color: p.muted, fontSize: 13, height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: enabled,
            onChanged: (value) {
              final notifier = ref.read(consentProvider.notifier);
              if (value) {
                notifier.grant();
              } else {
                notifier.deny();
              }
            },
          ),
        ],
      ),
    );
  }
}

/// Строка-переход на экран раздельного туннелирования.
class _SplitTunnelRow extends ConsumerWidget {
  const _SplitTunnelRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = JatarePalette.of(context);
    final split = ref.watch(splitTunnelProvider);
    final selected = split.selected.length;

    final subtitle = switch (split.mode) {
      SplitTunnelMode.off => 'Весь трафик через VPN',
      SplitTunnelMode.include => 'Через VPN: $selected',
      SplitTunnelMode.exclude => 'Мимо VPN: $selected',
    };

    return JatareCard(
      onTap: () => context.push('/split-tunnel'),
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
            child: Icon(Icons.call_split_rounded, color: p.text, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Раздельное туннелирование',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5),
                ),
                const SizedBox(height: 3),
                Text(subtitle, style: TextStyle(color: p.muted, fontSize: 13)),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: p.muted, size: 22),
        ],
      ),
    );
  }
}
