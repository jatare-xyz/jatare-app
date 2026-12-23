import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analytics/analytics.dart';
import '../api/jatare_api.dart';
import '../api/models.dart';
import '../state/analytics.dart';
import '../state/servers.dart';
import '../state/session.dart';
import '../theme/jatare_theme.dart';
import 'jatare_widgets.dart';

/// Карточка «Попробовать бесплатно» — включает бесплатный тест на 7 дней.
///
/// Показывается только если тест ещё доступен (`trial_available`): клиент его
/// не использовал и у него нет активной подписки. Логика та же, что у кнопки
/// «🎁 Попробовать бесплатно» в ботах.
class TrialOfferCard extends ConsumerStatefulWidget {
  const TrialOfferCard({super.key});

  @override
  ConsumerState<TrialOfferCard> createState() => _TrialOfferCardState();
}

class _TrialOfferCardState extends ConsumerState<TrialOfferCard> {
  bool _busy = false;
  String? _error;

  Future<void> _start() async {
    final api = ref.read(apiProvider);
    if (api == null) return;

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final result = await api.startTrial();
      ref.read(analyticsProvider).event(AnalyticsEventName.trialStarted);
      // Тест даёт активную подписку — обновляем профиль и подписку, чтобы
      // экраны сразу показали новое состояние.
      await ref.read(sessionProvider.notifier).refreshProfile();
      ref.invalidate(subscriptionProvider);
      if (!mounted) return;
      await _showSuccess(result);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = _messageFor(e));
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Нет связи с сервером. Проверьте интернет.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Понятный текст ошибки по коду бэкенда.
  String _messageFor(ApiException e) => switch (e.code) {
        'trial_used' => 'Бесплатный тест можно использовать один раз.',
        'trial_active' => 'У вас уже есть активная подписка.',
        _ => e.message,
      };

  Future<void> _showSuccess(TrialResult result) async {
    final until = result.activeUntil;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Бесплатный тест включён'),
        content: Text(
          until != null
              ? 'Доступ к серверам открыт до ${_formatDate(until)}.'
              : 'Доступ к серверам открыт.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'Отлично',
              style: TextStyle(color: JatareColors.coral),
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

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    final session = ref.watch(sessionProvider).value;
    final customer = session is SessionSignedIn ? session.customer : null;
    final sub = ref.watch(subscriptionProvider).value;

    final available = sub?.trialAvailable ?? customer?.trialAvailable ?? false;
    final active = sub?.isActive ?? customer?.hasActiveSubscription ?? false;

    if (!available || active) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: JatareCard(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.card_giftcard_rounded,
                    color: JatareColors.coral, size: 26),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Попробуйте бесплатно 7 дней',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Полный доступ ко всем серверам без оплаты. Тест можно '
                        'включить один раз.',
                        style: TextStyle(
                            color: p.muted, fontSize: 13.5, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: p.tint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _error!,
                  style:
                      TextStyle(color: p.onTint, fontSize: 13.5, height: 1.4),
                ),
              ),
            ],
            const SizedBox(height: 16),
            JatareButton(
              label: '🎁 Попробовать бесплатно',
              loading: _busy,
              onPressed: _busy ? null : _start,
            ),
          ],
        ),
      ),
    );
  }
}
