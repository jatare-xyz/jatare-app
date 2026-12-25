import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../state/servers.dart';
import '../state/session.dart';
import '../theme/jatare_theme.dart';
import 'jatare_widgets.dart';

/// Карточка «Пригласите друга — месяц в подарок».
///
/// Показывает персональную реферальную ссылку и число приведённых: за каждого
/// друга, который оплатит подписку, и пригласившему, и приглашённому добавляется
/// месяц доступа. Рефералка — мягкий канал, не гейт: карточку видно всегда, но
/// ничего не блокирует.
class ReferralCard extends ConsumerWidget {
  const ReferralCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = JatarePalette.of(context);
    final session = ref.watch(sessionProvider).value;
    final customer = session is SessionSignedIn ? session.customer : null;
    final referral = ref.watch(referralProvider);

    // Ссылку берём из свежего ответа `/referral`, иначе — из профиля (`/me`).
    final link = referral.value?.link ?? customer?.referralLink;
    final invited = referral.value?.invited ?? 0;
    final months = referral.value?.monthsPerFriend ?? 1;

    if ((link ?? '').isEmpty) {
      // Платформа аккаунта неизвестна — приглашать некуда, карточку не показываем.
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Пригласить друга',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          JatareCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.card_giftcard_rounded,
                        color: JatareColors.coral, size: 26),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Пригласите друга — месяц в подарок',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'За каждого друга, который оформит подписку, вы оба '
                            'получите $months мес. доступа бесплатно.',
                            style: TextStyle(
                                color: p.muted, fontSize: 13.5, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: p.soft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.line),
                  ),
                  child: Text(
                    link!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.text, fontSize: 13.5),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  invited > 0
                      ? 'Приглашено друзей: $invited'
                      : 'Пока никто не воспользовался ссылкой',
                  style: TextStyle(color: p.muted, fontSize: 12.5),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: JatareButton(
                        label: 'Скопировать',
                        icon: Icons.copy_rounded,
                        variant: JatareButtonVariant.secondary,
                        onPressed: () => _copy(context, link),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: JatareButton(
                        label: 'Поделиться',
                        icon: Icons.ios_share_rounded,
                        onPressed: () => _share(context, link, months),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Копирует ссылку в буфер обмена и подтверждает это всплывающей подсказкой.
  Future<void> _copy(BuildContext context, String link) async {
    final p = JatarePalette.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: link));
    messenger.showSnackBar(
      SnackBar(
        content: Text('Ссылка скопирована', style: TextStyle(color: p.text)),
        backgroundColor: p.card,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Открывает системное окно «Поделиться», чтобы отправить ссылку другу в
  /// любом мессенджере (Telegram, ВК, WhatsApp…). Ссылку кладём в текст
  /// сообщения; `sharePositionOrigin` нужен для корректного поповера на iPad.
  Future<void> _share(BuildContext context, String link, int months) async {
    final text = 'Попробуйте Jatare — VPN, который работает. '
        'По моей ссылке нам обоим добавится $months мес. доступа:\n$link';

    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        subject: 'Jatare — VPN',
        sharePositionOrigin:
            box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }
}
