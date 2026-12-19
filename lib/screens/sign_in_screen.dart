import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/jatare_api.dart';
import '../api/models.dart';
import '../state/session.dart';
import '../theme/jatare_logo.dart';
import '../theme/jatare_theme.dart';
import '../widgets/jatare_widgets.dart';

/// Экран входа через Telegram.
///
/// Поток: запрашиваем у API `auth/telegram/start`, открываем deep-link в
/// Telegram, затем опрашиваем `auth/telegram/status`, пока пользователь не
/// нажмёт «Start» в боте. Как только приходит токен — сохраняем сессию.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

enum _Phase { idle, waiting, error }

class _SignInScreenState extends ConsumerState<SignInScreen>
    with WidgetsBindingObserver {
  final _api = JatareApi();
  _Phase _phase = _Phase.idle;
  String? _error;
  Timer? _poll;
  int _secondsLeft = 0;
  String? _nonce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _api.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Вернулись из Telegram — сразу проверяем статус, не ждём таймера.
    if (state == AppLifecycleState.resumed && _phase == _Phase.waiting) {
      _checkOnce();
    }
  }

  Future<void> _start() async {
    setState(() {
      _phase = _Phase.waiting;
      _error = null;
    });

    try {
      final start = await _api.startTelegramAuth();
      _nonce = start.nonce;

      final opened = await _openTelegram(start.deepLink);
      if (!opened && mounted) {
        setState(() {
          _phase = _Phase.error;
          _error = 'Не удалось открыть Telegram. Установлен ли он?';
        });
        return;
      }

      // Опрашиваем статус: раз в 2 секунды, максимум 15 минут (TTL на сервере).
      _secondsLeft = 15 * 60;
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 2), (timer) {
        if (_secondsLeft > 0) {
          if (mounted) setState(() => _secondsLeft -= 2);
        } else {
          _fail('Время ожидания истекло. Попробуйте снова.');
          return;
        }
        _checkOnce();
      });
    } on ApiException catch (e) {
      setState(() {
        _phase = _Phase.error;
        _error = e.message;
      });
    } catch (_) {
      setState(() {
        _phase = _Phase.error;
        _error = 'Нет связи с сервером. Проверьте интернет.';
      });
    }
  }

  Future<void> _checkOnce() async {
    final nonce = _nonce;
    if (nonce == null) return;
    try {
      final result = await _api.telegramAuthStatus(nonce);
      switch (result.status) {
        case AuthStatus.confirmed:
          final token = result.token;
          if (token == null || token.isEmpty) return;
          _poll?.cancel();
          await ref.read(sessionProvider.notifier).signIn(token);
        case AuthStatus.expired:
        case AuthStatus.unknown:
          _fail('Время ожидания истекло. Попробуйте снова.');
        case AuthStatus.pending:
          break;
      }
    } catch (_) {
      // Разовый сетевой сбой при опросе — не сдаёмся, пробуем снова.
    }
  }

  /// Открывает Telegram на диалог с ботом.
  ///
  /// Ссылку вида `https://t.me/<бот>?start=<параметр>` конвертируем в схему
  /// `tg://resolve?domain=<бот>&start=<параметр>`: на части устройств (например,
  /// MIUI) http-ссылки `t.me` открываются браузером, а не приложением
  /// Telegram. Если Telegram не установлен — пробуем исходную ссылку.
  Future<bool> _openTelegram(String deepLink) async {
    final https = Uri.parse(deepLink);
    final botName = https.pathSegments.isNotEmpty
        ? https.pathSegments.first
        : 'jatare_bot';
    final start = https.queryParameters['start'];

    final tgUri = Uri(
      scheme: 'tg',
      host: 'resolve',
      queryParameters: {
        'domain': botName,
        if (start != null) 'start': start,
      },
    );

    try {
      if (await launchUrl(tgUri, mode: LaunchMode.externalApplication)) {
        return true;
      }
    } catch (_) {
      // Telegram по схеме tg:// не открылся — пробуем https ниже.
    }
    return launchUrl(https, mode: LaunchMode.externalApplication);
  }

  void _fail(String message) {
    _poll?.cancel();
    if (!mounted) return;
    setState(() {
      _phase = _Phase.error;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              const Spacer(flex: 3),
              const JatareLogo(markSize: 44),
              const SizedBox(height: 28),
              Text(
                'VPN без лишнего шума',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.displayMedium,
              ),
              const SizedBox(height: 14),
              Text(
                'Быстрый доступ к открытому интернету на протоколе '
                'AmneziaWG. Войдите через Telegram — тот же аккаунт, '
                'что и в боте.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: p.muted,
                  fontSize: 15,
                  height: 1.5,
                ),
              ),
              const Spacer(flex: 4),
              if (_phase == _Phase.waiting) _WaitingCard(secondsLeft: _secondsLeft),
              if (_phase == _Phase.error && _error != null)
                _ErrorCard(message: _error!),
              const SizedBox(height: 16),
              JatareButton(
                label: _phase == _Phase.waiting
                    ? 'Ожидаем подтверждение…'
                    : 'Войти через Telegram',
                icon: Icons.send_rounded,
                loading: _phase == _Phase.waiting,
                onPressed: _phase == _Phase.waiting ? null : _start,
              ),
              const SizedBox(height: 12),
              Text(
                'Нажимая «Войти», вы соглашаетесь с условиями сервиса '
                'jatare.xyz',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.muted, fontSize: 12, height: 1.4),
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}

class _WaitingCard extends StatelessWidget {
  const _WaitingCard({required this.secondsLeft});

  final int secondsLeft;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    final minutes = secondsLeft ~/ 60;
    return JatareCard(
      child: Row(
        children: [
          Icon(Icons.telegram, color: JatareColors.coral, size: 26),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Подтвердите вход в Telegram',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                ),
                const SizedBox(height: 3),
                Text(
                  'Нажмите «Start» в боте. Ссылка действует ещё $minutes мин.',
                  style: TextStyle(color: p.muted, fontSize: 13, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    return JatareCard(
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: p.onTint, size: 24),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: p.text, fontSize: 14, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
