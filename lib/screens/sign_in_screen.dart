import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/jatare_api.dart';
import '../api/models.dart';
import '../app/client_os.dart';
import '../state/session.dart';
import '../theme/jatare_logo.dart';
import '../theme/jatare_theme.dart';
import '../widgets/jatare_widgets.dart';

/// Экран входа через Telegram или ВКонтакте.
///
/// Поток одинаков для обеих платформ: запрашиваем у API `auth/<платформа>/start`,
/// открываем ссылку на бота (Telegram — deep-link, ВК — диалог с сообществом с
/// параметром `ref`), затем опрашиваем общий `auth/status`, пока пользователь не
/// подтвердит вход в боте. Как только приходит токен — сохраняем сессию.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

/// Способ входа: определяет, какую ссылку открывать и как подписывать ожидание.
enum _Method {
  telegram,
  vk;

  String get label => switch (this) {
        _Method.telegram => 'Войти через Telegram',
        _Method.vk => 'Войти через ВКонтакте',
      };

  String get waitingTitle => switch (this) {
        _Method.telegram => 'Подтвердите вход в Telegram',
        _Method.vk => 'Подтвердите вход во ВКонтакте',
      };

  /// Что сделать пользователю в мессенджере. Telegram даёт кнопку «Start»,
  /// поэтому достаточно одного действия; в ВК бот не может написать первым —
  /// нужно, чтобы пользователь отправил сообщение сам.
  List<String> get waitingSteps => switch (this) {
        _Method.telegram => const ['Нажмите «Start» в боте.'],
        _Method.vk => const [
            'В диалоге с ботом отправьте любое сообщение — например, «Привет».',
            'Бот подтвердит вход, и приложение войдёт само.',
          ],
      };

  /// Подпись кнопки «открыть мессенджер снова».
  String get reopenLabel => switch (this) {
        _Method.telegram => 'Открыть Telegram снова',
        _Method.vk => 'Открыть ВКонтакте снова',
      };

  String get openFailed => switch (this) {
        _Method.telegram => 'Не удалось открыть Telegram. Установлен ли он?',
        _Method.vk => 'Не удалось открыть ВКонтакте. Установлен ли он?',
      };
}

enum _Phase { idle, waiting, error }

class _SignInScreenState extends ConsumerState<SignInScreen>
    with WidgetsBindingObserver {
  final _api = JatareApi();
  _Phase _phase = _Phase.idle;
  _Method? _method;
  String? _error;
  Timer? _poll;
  int _secondsLeft = 0;
  String? _nonce;
  String? _deepLink;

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
    // Вернулись из мессенджера — сразу проверяем статус, не ждём таймера.
    if (state == AppLifecycleState.resumed && _phase == _Phase.waiting) {
      _checkOnce();
    }
  }

  Future<void> _start(_Method method) async {
    // Для ВК сначала объясняем, что нужно сделать в диалоге: бот не может
    // написать первым, поэтому вход подтверждает сообщение от пользователя.
    // Показываем до перехода в мессенджер — иначе подсказка не попадётся на
    // глаза.
    if (method == _Method.vk && !await _confirmVkInstructions()) {
      return;
    }

    setState(() {
      _phase = _Phase.waiting;
      _method = method;
      _error = null;
    });

    try {
      final os = clientOs();
      final start = switch (method) {
        _Method.telegram => await _api.startTelegramAuth(os: os),
        _Method.vk => await _api.startVkAuth(os: os),
      };
      _nonce = start.nonce;
      _deepLink = start.deepLink;

      final opened = switch (method) {
        _Method.telegram => await _openTelegram(start.deepLink),
        _Method.vk => await _openVk(start.deepLink),
      };
      if (!opened && mounted) {
        setState(() {
          _phase = _Phase.error;
          _error = method.openFailed;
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
      final result = await _api.authStatus(nonce);
      switch (result.status) {
        case AuthStatus.confirmed:
          final token = result.token;
          if (token == null || token.isEmpty) return;
          _poll?.cancel();
          await ref.read(sessionProvider.notifier).signIn(
                token,
                method: _method == _Method.vk ? 'vk' : 'telegram',
              );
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

  /// Открывает диалог с сообществом ВК.
  ///
  /// Ссылку `https://vk.ru/write-<id>?ref=auth_<nonce>` (или `vk.me/...`)
  /// стараемся отдать именно приложению ВК, а не браузеру: на части устройств
  /// (например, MIUI) http-ссылки открываются браузером. Сначала просим
  /// не-браузерный обработчик (приложение ВК перехватывает ссылки vk.ru по
  /// App Links), затем — обычное открытие. Параметр `ref` сохраняется в обоих
  /// случаях; бот подтвердит вход, когда пользователь откроет диалог по ссылке
  /// и нажмёт «Начать»/отправит сообщение.
  Future<bool> _openVk(String deepLink) async {
    final uri = Uri.parse(deepLink);
    try {
      if (await launchUrl(uri,
          mode: LaunchMode.externalNonBrowserApplication)) {
        return true;
      }
    } catch (_) {
      // Приложение ВК не перехватило ссылку — открываем в браузере ниже.
    }
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Показывает инструкцию для входа через ВК и просит подтвердить готовность.
  ///
  /// Возвращает true, если пользователь согласился перейти в ВК. Бот в ВК не
  /// может написать первым, поэтому единственный способ подтвердить вход —
  /// отправить ему сообщение; объясняем это заранее.
  Future<bool> _confirmVkInstructions() async {
    final p = JatarePalette.of(context);
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Вход через ВКонтакте'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Откроется диалог с ботом Jatare. Чтобы подтвердить вход, '
              'отправьте боту любое сообщение — например, «Привет».',
            ),
            const SizedBox(height: 12),
            Text(
              'Бот не может написать первым, поэтому ждём ваше сообщение.',
              style: TextStyle(color: p.muted, fontSize: 13, height: 1.4),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Открыть ВКонтакте',
              style: TextStyle(color: JatareColors.coral),
            ),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  /// Открывает мессенджер заново по сохранённой ссылке входа.
  ///
  /// Нужно, если пользователь случайно закрыл мессенджер, не подтвердив вход,
  /// или чтобы ещё раз показать, куда отправлять сообщение.
  Future<void> _openAgain() async {
    final link = _deepLink;
    final method = _method;
    if (link == null || method == null) return;
    switch (method) {
      case _Method.telegram:
        await _openTelegram(link);
      case _Method.vk:
        await _openVk(link);
    }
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
    final waiting = _phase == _Phase.waiting;

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 48).clamp(0, double.infinity),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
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
                    'AmneziaWG. Войдите через Telegram или ВКонтакте — тот же '
                    'аккаунт, что и в боте.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: p.muted,
                      fontSize: 15,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 32),
                  if (waiting && _method != null)
                    _WaitingCard(
                      method: _method!,
                      secondsLeft: _secondsLeft,
                      onReopen: _openAgain,
                    ),
                  if (_phase == _Phase.error && _error != null)
                    _ErrorCard(message: _error!),
                  const SizedBox(height: 16),
                  JatareButton(
                    label: waiting && _method == _Method.telegram
                        ? 'Ожидаем подтверждение…'
                        : _Method.telegram.label,
                    icon: Icons.send_rounded,
                    loading: waiting && _method == _Method.telegram,
                    onPressed:
                        waiting ? null : () => _start(_Method.telegram),
                  ),
                  const SizedBox(height: 12),
                  JatareButton(
                    label: waiting && _method == _Method.vk
                        ? 'Ожидаем подтверждение…'
                        : _Method.vk.label,
                    icon: Icons.forum_rounded,
                    variant: JatareButtonVariant.secondary,
                    loading: waiting && _method == _Method.vk,
                    onPressed: waiting ? null : () => _start(_Method.vk),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Нажимая «Войти», вы соглашаетесь с условиями сервиса '
                    'jatare.xyz',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.muted, fontSize: 12, height: 1.4),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WaitingCard extends StatelessWidget {
  const _WaitingCard({
    required this.method,
    required this.secondsLeft,
    required this.onReopen,
  });

  final _Method method;
  final int secondsLeft;
  final VoidCallback onReopen;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    final minutes = secondsLeft ~/ 60;
    return JatareCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                method == _Method.telegram
                    ? Icons.telegram
                    : Icons.forum_rounded,
                color: JatareColors.coral,
                size: 26,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  method.waitingTitle,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, fontSize: 15),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < method.waitingSteps.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _Step(
              number: i + 1,
              text: method.waitingSteps[i],
              showNumber: method.waitingSteps.length > 1,
            ),
          ],
          const SizedBox(height: 12),
          Text(
            'Ссылка действует ещё $minutes мин.',
            style: TextStyle(color: p.muted, fontSize: 12.5, height: 1.4),
          ),
          const SizedBox(height: 12),
          JatareButton(
            label: method.reopenLabel,
            icon: Icons.open_in_new_rounded,
            variant: JatareButtonVariant.secondary,
            expand: false,
            onPressed: onReopen,
          ),
        ],
      ),
    );
  }
}

/// Шаг инструкции: номер в кружке и текст.
class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.text,
    this.showNumber = true,
  });

  final int number;
  final String text;
  final bool showNumber;

  @override
  Widget build(BuildContext context) {
    final p = JatarePalette.of(context);
    final style = TextStyle(color: p.text, fontSize: 13.5, height: 1.4);
    if (!showNumber) {
      return Text(text, style: style);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: p.tint, shape: BoxShape.circle),
          child: Text(
            '$number',
            style: TextStyle(
              color: p.onTint,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: style)),
      ],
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
