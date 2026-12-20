import 'package:url_launcher/url_launcher.dart';

/// Открывает ссылку на бота из профиля (кнопка «Продлить»).
///
/// Покупки идут только в ботах, поэтому ведём клиента в его мессенджер: в
/// Telegram — сразу на экран тарифов, в ВК — в диалог с сообществом. Логика
/// открытия та же, что при входе (см. `sign_in_screen.dart`): http-ссылки
/// `t.me`/`vk.ru` на части устройств (например, MIUI) перехватывает браузер,
/// поэтому сначала пробуем схему приложения.
Future<bool> openBotLink(String link) async {
  final uri = Uri.tryParse(link);
  if (uri == null) return false;

  if (uri.host == 't.me' || uri.host == 'telegram.me') {
    return _openTelegram(uri);
  }
  if (uri.host == 'vk.ru' || uri.host == 'vk.com' || uri.host == 'vk.me') {
    return _openVk(uri);
  }
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Ссылку `https://t.me/<бот>?start=<параметр>` конвертируем в схему
/// `tg://resolve?domain=<бот>&start=<параметр>`, чтобы открылся Telegram, а не
/// браузер. Если Telegram не установлен — пробуем исходную ссылку.
Future<bool> _openTelegram(Uri https) async {
  final botName =
      https.pathSegments.isNotEmpty ? https.pathSegments.first : 'jatare_bot';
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

/// Ссылку ВК стараемся отдать именно приложению ВК, а не браузеру: сначала
/// просим не-браузерный обработчик, затем — обычное открытие.
Future<bool> _openVk(Uri uri) async {
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalNonBrowserApplication)) {
      return true;
    }
  } catch (_) {
    // Приложение ВК не перехватило ссылку — открываем в браузере ниже.
  }
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}
