import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../state/analytics.dart';
import '../theme/jatare_logo.dart';
import '../theme/jatare_theme.dart';
import '../widgets/jatare_widgets.dart';

/// Ссылка на политику конфиденциальности (раздел про аналитику приложения).
const String kPrivacyUrl = 'https://jatare.xyz/privacy/';

/// Экран согласия на аналитику — показывается при первом запуске, **до входа**,
/// чтобы под согласие попала и аналитика экрана входа.
///
/// Честный opt-in: до ответа ничего не отправляется, отказ тоже запоминается
/// (экран не показывается снова), отозвать согласие можно в аккаунте.
class ConsentScreen extends ConsumerStatefulWidget {
  const ConsentScreen({super.key});

  @override
  ConsumerState<ConsentScreen> createState() => _ConsentScreenState();
}

class _ConsentScreenState extends ConsumerState<ConsentScreen> {
  bool _busy = false;

  Future<void> _answer({required bool granted}) async {
    setState(() => _busy = true);
    final controller = ref.read(consentProvider.notifier);
    if (granted) {
      await controller.grant();
    } else {
      await controller.deny();
    }
    // Роутер сам уведёт дальше: экран согласия больше не нужен.
  }

  Future<void> _openPrivacy() async {
    final uri = Uri.parse(kPrivacyUrl);
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Не удалось открыть браузер — не критично.
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 16),
              const Center(child: JatareLogo(markSize: 40)),
              const SizedBox(height: 24),
              Text(
                'Помогите улучшать приложение',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.displayMedium,
              ),
              const SizedBox(height: 14),
              Text(
                'Мы хотим понимать, как работает приложение, и быстро чинить '
                'сбои. Данные отправляются только с вашего согласия — на наши '
                'собственные серверы, не третьим лицам.',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 14.5, height: 1.5),
              ),
              const SizedBox(height: 24),
              JatareCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _Line(
                      icon: Icons.check_circle_outline_rounded,
                      color: JatareColors.online,
                      text: 'Версия приложения и операционная система',
                    ),
                    const SizedBox(height: 12),
                    const _Line(
                      icon: Icons.check_circle_outline_rounded,
                      color: JatareColors.online,
                      text: 'Успешные и неуспешные подключения, выбранный '
                          'сервер, технические коды ошибок',
                    ),
                    const SizedBox(height: 12),
                    const _Line(
                      icon: Icons.check_circle_outline_rounded,
                      color: JatareColors.online,
                      text: 'Отчёты о сбоях, чтобы их исправлять',
                    ),
                    const SizedBox(height: 16),
                    Divider(color: p.line, height: 1),
                    const SizedBox(height: 16),
                    const _Line(
                      icon: Icons.cancel_outlined,
                      color: JatareColors.offline,
                      text: 'Никогда: VPN-ключи, адреса серверов, IP-адреса, '
                          'токены и содержимое трафика',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              JatareButton(
                label: 'Разрешить',
                loading: _busy,
                onPressed: _busy ? null : () => _answer(granted: true),
              ),
              const SizedBox(height: 12),
              JatareButton(
                label: 'Не сейчас',
                variant: JatareButtonVariant.secondary,
                onPressed: _busy ? null : () => _answer(granted: false),
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: _openPrivacy,
                child: Text(
                  'Политика конфиденциальности',
                  style: TextStyle(color: p.muted, fontSize: 13),
                ),
              ),
              Text(
                'Согласие можно изменить в любой момент в разделе «Аккаунт». '
                'Отказ не влияет на работу приложения.',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 12, height: 1.4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Строка «что собираем / чего не собираем» с иконкой.
class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: p.text, fontSize: 13.5, height: 1.45),
          ),
        ),
      ],
    );
  }
}
