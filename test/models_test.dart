import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/api/models.dart';

void main() {
  group('VpnConfig.fromJson', () {
    test('разбирает ответ бэкенда', () {
      final config = VpnConfig.fromJson({
        'id': 7,
        'server': {
          'id': 3,
          'name': 'DE1',
          'label': 'Германия',
          'config_name': 'Jatare DE1',
          'country': 'Германия',
          'country_code': 'DE',
          'city': 'Франкфурт',
          'flag': '🇩🇪',
          'is_cascade': false,
          'route_label': 'Напрямую',
        },
        'has_conf': true,
        'address': '10.8.3.3/32',
        'dns': ['1.1.1.1', '1.0.0.1'],
        'private_key': 'priv',
        'peer_public_key': 'pub',
        'preshared_key': 'psk',
        'allowed_ips': ['0.0.0.0/0', '::/0'],
        'endpoint': 'de1.srv.jatare.xyz:47300',
        'persistent_keepalive': '25',
        'awg': {'Jc': '4', 'H1': '100-200'},
        'key': 'vpn://...',
      });

      expect(config.id, 7);
      expect(config.server.displayName, 'Jatare DE1');
      expect(config.server.displayFullTitle, '🇩🇪 Германия');
      expect(config.dns, ['1.1.1.1', '1.0.0.1']);
      expect(config.allowedIps.length, 2);
      expect(config.awg['Jc'], '4');
      expect(config.isComplete, isTrue);
    });

    test('терпим к отсутствующим полям', () {
      final config = VpnConfig.fromJson({'id': 1});
      expect(config.id, 1);
      expect(config.dns, isEmpty);
      expect(config.awg, isEmpty);
      expect(config.isComplete, isFalse);
    });
  });

  group('Customer', () {
    test('displayName предпочитает полное имя', () {
      const customer = Customer(
        id: 1,
        firstName: 'Иван',
        lastName: 'Петров',
        fullName: 'Иван Петров',
        telegramUsername: 'ivan',
      );
      expect(customer.displayName, 'Иван Петров');
    });

    test('displayName падает на имя пользователя Telegram', () {
      const customer = Customer(id: 1, telegramUsername: 'ivan');
      expect(customer.displayName, '@ivan');
    });

    test('displayName падает на идентификатор ВК', () {
      const customer = Customer(id: 1, vkId: 42);
      expect(customer.displayName, 'ВК id42');
      expect(customer.accountHandle, 'ВК id42');
    });

    test('accountHandle предпочитает Telegram', () {
      const customer =
          Customer(id: 1, telegramUsername: 'ivan', vkId: 42);
      expect(customer.accountHandle, '@ivan');
    });

    test('accountHandle пуст, если аккаунты не привязаны', () {
      const customer = Customer(id: 1, fullName: 'Тест');
      expect(customer.accountHandle, isEmpty);
    });

    test('разбирает поля ВК', () {
      final customer = Customer.fromJson({
        'id': 9,
        'full_name': 'Тест',
        'vk_id': 12345,
        'vk_url': 'https://vk.ru/id12345',
      });
      expect(customer.vkId, 12345);
      expect(customer.vkUrl, 'https://vk.ru/id12345');
    });

    test('разбирает ссылку на бота для покупки', () {
      final customer = Customer.fromJson({
        'id': 9,
        'telegram_id': 123,
        'bot_link': 'https://t.me/jatare_bot?start=tariffs',
      });
      expect(customer.botLink, 'https://t.me/jatare_bot?start=tariffs');
    });

    test('botLink пуст, если бэкенд не прислал', () {
      final customer = Customer.fromJson({'id': 9});
      expect(customer.botLink, isNull);
    });

    test('разбирает реферальную ссылку', () {
      final customer = Customer.fromJson({
        'id': 9,
        'telegram_id': 123,
        'referral_link': 'https://t.me/jatare_bot?start=ref_9',
      });
      expect(customer.referralLink, 'https://t.me/jatare_bot?start=ref_9');
    });

    test('referralLink пуст, если бэкенд не прислал', () {
      final customer = Customer.fromJson({'id': 9});
      expect(customer.referralLink, isNull);
    });

    test('разбирает даты и флаги', () {
      final customer = Customer.fromJson({
        'id': 5,
        'full_name': 'Тест',
        'telegram_id': 123,
        'used_trial': true,
        'trial_available': false,
        'has_active_subscription': true,
        'active_until': '2026-12-31T23:59:59+00:00',
      });
      expect(customer.telegramId, 123);
      expect(customer.usedTrial, isTrue);
      expect(customer.trialAvailable, isFalse);
      expect(customer.hasActiveSubscription, isTrue);
      expect(customer.activeUntil, isNotNull);
    });

    test('разбирает доступность бесплатного теста', () {
      final customer = Customer.fromJson({
        'id': 5,
        'used_trial': false,
        'trial_available': true,
      });
      expect(customer.trialAvailable, isTrue);
    });

    test('разбирает список ОС клиента', () {
      final customer = Customer.fromJson({
        'id': 5,
        'devices': ['android', 'linux'],
      });
      expect(customer.devices, ['android', 'linux']);
    });

    test('devices пуст, если бэкенд не прислал', () {
      final customer = Customer.fromJson({'id': 5});
      expect(customer.devices, isEmpty);
    });
  });

  group('Subscription', () {
    test('разбирает поля', () {
      final sub = Subscription.fromJson({
        'is_active': true,
        'active_until': '2026-01-01T00:00:00Z',
        'is_trial': true,
        'used_trial': true,
        'trial_available': false,
      });
      expect(sub.isActive, isTrue);
      expect(sub.isTrial, isTrue);
      expect(sub.usedTrial, isTrue);
      expect(sub.trialAvailable, isFalse);
    });

    test('trialAvailable по умолчанию false', () {
      final sub = Subscription.fromJson({'is_active': false});
      expect(sub.trialAvailable, isFalse);
    });

    test('разбирает доступность теста', () {
      final sub = Subscription.fromJson({
        'is_active': false,
        'used_trial': false,
        'trial_available': true,
      });
      expect(sub.trialAvailable, isTrue);
    });
  });

  group('TrialResult', () {
    test('разбирает ответ включения теста', () {
      final result = TrialResult.fromJson({
        'is_active': true,
        'active_until': '2026-12-27T12:00:00+00:00',
        'is_trial': true,
        'used_trial': true,
        'days': 7,
        'trial_available': false,
      });
      expect(result.isActive, isTrue);
      expect(result.activeUntil, isNotNull);
      expect(result.isTrial, isTrue);
      expect(result.usedTrial, isTrue);
      expect(result.days, 7);
      expect(result.trialAvailable, isFalse);
    });

    test('терпим к отсутствующим полям', () {
      final result = TrialResult.fromJson(const {});
      expect(result.isActive, isFalse);
      expect(result.days, 0);
      expect(result.activeUntil, isNull);
    });
  });

  group('VpnServer', () {
    test('разбирает флаг и каскад', () {
      final server = VpnServer.fromJson({
        'id': 2,
        'name': 'RU2',
        'label': 'Россия',
        'title': 'Россия (RU2)',
        'full_title': '🇷🇺 Россия (RU2)',
        'flag': '🇷🇺',
        'exit_flag': '🇫🇮',
        'exit_country': 'Финляндия',
        'config_name': 'RU2FI1',
        'is_cascade': true,
        'is_online': true,
        'is_full': false,
      });
      expect(server.flag, '🇷🇺');
      expect(server.exitFlag, '🇫🇮');
      expect(server.isCascade, isTrue);
      expect(server.isAvailable, isTrue);
      expect(server.displayTitle, 'Россия (RU2)');
      expect(server.displayFullTitle, '🇷🇺 Россия (RU2)');
      // В списке у каскада показываем флаг страны выхода.
      expect(server.displayFlag, '🇫🇮');
      // Строка списка: страна выхода и код подключения.
      expect(server.listTitle, 'Финляндия (RU2FI1)');
    });

    test('у прямого сервера флаг в списке — свой', () {
      final server = VpnServer.fromJson({
        'id': 1,
        'name': 'FI1',
        'flag': '🇫🇮',
        'exit_flag': '🇫🇮',
        'is_cascade': false,
      });
      expect(server.displayFlag, '🇫🇮');
    });

    test('каскад без exit_flag (старый бэкенд) — флаг входа', () {
      final server = VpnServer.fromJson({
        'id': 2,
        'name': 'RU2',
        'flag': '🇷🇺',
        'is_cascade': true,
      });
      expect(server.exitFlag, isEmpty);
      expect(server.displayFlag, '🇷🇺');
    });
  });

  group('Referral', () {
    test('разбирает ответ рефералки', () {
      final referral = Referral.fromJson({
        'link': 'https://t.me/jatare_bot?start=ref_9',
        'invited': 3,
        'months_per_friend': 1,
      });
      expect(referral.link, 'https://t.me/jatare_bot?start=ref_9');
      expect(referral.invited, 3);
      expect(referral.monthsPerFriend, 1);
      expect(referral.hasLink, isTrue);
    });

    test('терпим к отсутствующим полям', () {
      final referral = Referral.fromJson(const {});
      expect(referral.link, isNull);
      expect(referral.invited, 0);
      expect(referral.monthsPerFriend, 1);
      expect(referral.hasLink, isFalse);
    });

    test('hasLink ложь при пустой ссылке', () {
      final referral = Referral.fromJson({'link': ''});
      expect(referral.hasLink, isFalse);
    });
  });

  group('AppRelease', () {
    test('разбирает ответ о релизе', () {
      final release = AppRelease.fromJson({
        'version': '0.5.2',
        'release_url': 'https://github.com/jatare-xyz/jatare-app/releases/tag/v0.5.2',
        'download_url': 'https://github.com/jatare-xyz/jatare-app/releases/'
            'download/v0.5.2/jatare-0.5.2-1-android.apk',
        'page_url': 'https://jatare.xyz/download/',
      });
      expect(release.version, '0.5.2');
      expect(release.hasRelease, isTrue);
      expect(release.downloadUrl, contains('.apk'));
      expect(release.pageUrl, 'https://jatare.xyz/download/');
    });

    test('терпим к пустому ответу (нет релиза)', () {
      final release = AppRelease.fromJson(const {});
      expect(release.version, isEmpty);
      expect(release.hasRelease, isFalse);
      expect(release.downloadUrl, isEmpty);
    });
  });

  group('сериализация в кэш (toJson/fromJson)', () {
    test('Customer переживает круг', () {
      final customer = Customer(
        id: 7,
        firstName: 'Иван',
        lastName: 'Петров',
        fullName: 'Иван Петров',
        telegramId: 42,
        telegramUsername: 'ivan',
        vkId: 99,
        botLink: 'https://t.me/bot',
        referralLink: 'https://t.me/bot?start=ref_7',
        device: 'android',
        devices: const ['android', 'linux'],
        registeredAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
        usedTrial: true,
        trialAvailable: false,
        hasActiveSubscription: true,
        activeUntil: DateTime.utc(2026, 12, 31),
      );

      final restored = Customer.fromJson(customer.toJson());
      expect(restored.id, customer.id);
      expect(restored.fullName, customer.fullName);
      expect(restored.telegramId, customer.telegramId);
      expect(restored.telegramUsername, customer.telegramUsername);
      expect(restored.vkId, customer.vkId);
      expect(restored.botLink, customer.botLink);
      expect(restored.referralLink, customer.referralLink);
      expect(restored.devices, customer.devices);
      expect(restored.registeredAt, customer.registeredAt);
      expect(restored.usedTrial, customer.usedTrial);
      expect(restored.hasActiveSubscription, customer.hasActiveSubscription);
      expect(restored.activeUntil, customer.activeUntil);
    });

    test('Subscription переживает круг', () {
      final subscription = Subscription(
        isActive: true,
        activeUntil: DateTime.utc(2026, 12, 31),
        isTrial: true,
        usedTrial: true,
        trialAvailable: false,
      );

      final restored = Subscription.fromJson(subscription.toJson());
      expect(restored.isActive, subscription.isActive);
      expect(restored.activeUntil, subscription.activeUntil);
      expect(restored.isTrial, subscription.isTrial);
      expect(restored.usedTrial, subscription.usedTrial);
      expect(restored.trialAvailable, subscription.trialAvailable);
    });

    test('VpnServer переживает круг', () {
      const server = VpnServer(
        id: 2,
        acontrolId: '12',
        name: 'RU2',
        label: 'Россия',
        title: 'Россия (RU2)',
        fullTitle: '🇷🇺 Россия (RU2)',
        flag: '🇷🇺',
        exitFlag: '🇫🇮',
        country: 'Россия',
        countryCode: 'RU',
        city: 'Москва',
        location: '🇷🇺 Россия, Москва',
        routeLabel: '🇷🇺 RU2 → 🇫🇮 FI1',
        isCascade: true,
        isDefault: false,
        isFull: false,
        isOnline: true,
        statusLabel: 'Онлайн',
        statusNote: '',
        isForRussia: true,
      );

      final restored = VpnServer.fromJson(server.toJson());
      expect(restored.id, server.id);
      expect(restored.acontrolId, server.acontrolId);
      expect(restored.name, server.name);
      expect(restored.title, server.title);
      expect(restored.fullTitle, server.fullTitle);
      expect(restored.flag, server.flag);
      expect(restored.exitFlag, server.exitFlag);
      expect(restored.isCascade, server.isCascade);
      expect(restored.isDefault, server.isDefault);
      expect(restored.isOnline, server.isOnline);
      expect(restored.statusLabel, server.statusLabel);
      expect(restored.isForRussia, server.isForRussia);
      expect(restored.displayFlag, server.displayFlag);
    });
  });
}
