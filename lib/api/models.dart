/// Модели данных API `/api/v1/`.
///
/// Поля и имена совпадают с ответами Django (см. `api/views.py` в репозитории
/// `jatare`). Разбор — терпимый: неизвестные поля игнорируются, отсутствующие
/// получают безопасные значения по умолчанию.
library;

/// Профиль клиента (`GET /me`).
class Customer {
  const Customer({
    required this.id,
    this.firstName = '',
    this.lastName = '',
    this.fullName = '',
    this.telegramId,
    this.telegramUsername,
    this.vkId,
    this.vkUrl,
    this.botLink,
    this.referralLink,
    this.device,
    this.devices = const [],
    this.registeredAt,
    this.usedTrial = false,
    this.trialAvailable = false,
    this.hasActiveSubscription = false,
    this.activeUntil,
  });

  final int id;
  final String firstName;
  final String lastName;
  final String fullName;
  final int? telegramId;
  final String? telegramUsername;
  final int? vkId;
  final String? vkUrl;

  /// Ссылка на бота (Telegram или ВК), где оформляется подписка. Приходит с
  /// бэкенда в зависимости от платформы аккаунта. `null` — неизвестна.
  final String? botLink;

  /// Персональная реферальная ссылка «приведи друга». `null` — платформа
  /// аккаунта неизвестна (тогда приглашать некуда).
  final String? referralLink;

  final String? device;

  /// Все ОС, с которых клиент заходил в приложение (от свежих к старым).
  final List<String> devices;

  final DateTime? registeredAt;
  final bool usedTrial;

  /// Можно ли включить бесплатный тест (не использован и нет подписки).
  final bool trialAvailable;

  final bool hasActiveSubscription;
  final DateTime? activeUntil;

  factory Customer.fromJson(Map<String, dynamic> json) => Customer(
        id: (json['id'] as num?)?.toInt() ?? 0,
        firstName: json['first_name'] as String? ?? '',
        lastName: json['last_name'] as String? ?? '',
        fullName: json['full_name'] as String? ?? '',
        telegramId: (json['telegram_id'] as num?)?.toInt(),
        telegramUsername: json['telegram_username'] as String?,
        vkId: (json['vk_id'] as num?)?.toInt(),
        vkUrl: json['vk_url'] as String?,
        botLink: json['bot_link'] as String?,
        referralLink: json['referral_link'] as String?,
        device: json['device'] as String?,
        devices: _stringList(json['devices']),
        registeredAt: _date(json['registered_at']),
        usedTrial: json['used_trial'] as bool? ?? false,
        trialAvailable: json['trial_available'] as bool? ?? false,
        hasActiveSubscription:
            json['has_active_subscription'] as bool? ?? false,
        activeUntil: _date(json['active_until']),
      );

  /// Отображаемое имя: полное, иначе имя, иначе имя пользователя в Telegram,
  /// иначе ссылка на профиль ВК.
  String get displayName {
    if (fullName.trim().isNotEmpty) return fullName.trim();
    final joined = '$firstName $lastName'.trim();
    if (joined.isNotEmpty) return joined;
    if ((telegramUsername ?? '').isNotEmpty) return '@$telegramUsername';
    if (vkId != null) return 'ВК id$vkId';
    return 'Пользователь';
  }

  /// Сериализация для локального кэша (обратна [fromJson]).
  Map<String, dynamic> toJson() => {
        'id': id,
        'first_name': firstName,
        'last_name': lastName,
        'full_name': fullName,
        'telegram_id': telegramId,
        'telegram_username': telegramUsername,
        'vk_id': vkId,
        'vk_url': vkUrl,
        'bot_link': botLink,
        'referral_link': referralLink,
        'device': device,
        'devices': devices,
        'registered_at': registeredAt?.toIso8601String(),
        'used_trial': usedTrial,
        'trial_available': trialAvailable,
        'has_active_subscription': hasActiveSubscription,
        'active_until': activeUntil?.toIso8601String(),
      };

  /// Подпись аккаунта под именем: `@username` в Telegram или ссылка на ВК.
  /// Пусто, если показывать нечего.
  String get accountHandle {
    if ((telegramUsername ?? '').isNotEmpty) return '@$telegramUsername';
    if (vkId != null) return 'ВК id$vkId';
    return '';
  }
}

/// Подписка (`GET /subscription`).
class Subscription {
  const Subscription({
    required this.isActive,
    this.activeUntil,
    this.isTrial = false,
    this.usedTrial = false,
    this.trialAvailable = false,
  });

  final bool isActive;
  final DateTime? activeUntil;
  final bool isTrial;
  final bool usedTrial;

  /// Можно ли включить бесплатный тест (не использован и нет подписки).
  final bool trialAvailable;

  factory Subscription.fromJson(Map<String, dynamic> json) => Subscription(
        isActive: json['is_active'] as bool? ?? false,
        activeUntil: _date(json['active_until']),
        isTrial: json['is_trial'] as bool? ?? false,
        usedTrial: json['used_trial'] as bool? ?? false,
        trialAvailable: json['trial_available'] as bool? ?? false,
      );

  /// Сериализация для локального кэша (обратна [fromJson]).
  Map<String, dynamic> toJson() => {
        'is_active': isActive,
        'active_until': activeUntil?.toIso8601String(),
        'is_trial': isTrial,
        'used_trial': usedTrial,
        'trial_available': trialAvailable,
      };
}

/// Результат включения бесплатного теста (`POST /trial`).
class TrialResult {
  const TrialResult({
    required this.isActive,
    this.activeUntil,
    this.isTrial = false,
    this.usedTrial = false,
    this.days = 0,
    this.trialAvailable = false,
  });

  final bool isActive;
  final DateTime? activeUntil;
  final bool isTrial;
  final bool usedTrial;

  /// Длительность теста в днях.
  final int days;

  /// Можно ли ещё включить тест (после включения — false).
  final bool trialAvailable;

  factory TrialResult.fromJson(Map<String, dynamic> json) => TrialResult(
        isActive: json['is_active'] as bool? ?? false,
        activeUntil: _date(json['active_until']),
        isTrial: json['is_trial'] as bool? ?? false,
        usedTrial: json['used_trial'] as bool? ?? false,
        days: (json['days'] as num?)?.toInt() ?? 0,
        trialAvailable: json['trial_available'] as bool? ?? false,
      );
}

/// Реферальная программа (`GET /referral`).
///
/// Персональная ссылка «приведи друга» и результат: сколько человек уже
/// оплатили подписку по ней. Награда — месяц доступа за каждого оплатившего,
/// и пригласившему, и приглашённому (см. `billing/referral.py`).
class Referral {
  const Referral({
    this.link,
    this.invited = 0,
    this.monthsPerFriend = 1,
  });

  /// Персональная ссылка (Telegram или ВК). `null` — платформа аккаунта
  /// неизвестна, приглашать некуда.
  final String? link;

  /// Сколько приведённых клиентов оплатили подписку (начислено наград).
  final int invited;

  /// Сколько месяцев доступа начисляется за каждого оплатившего друга.
  final int monthsPerFriend;

  factory Referral.fromJson(Map<String, dynamic> json) => Referral(
        link: json['link'] as String?,
        invited: (json['invited'] as num?)?.toInt() ?? 0,
        monthsPerFriend: (json['months_per_friend'] as num?)?.toInt() ?? 1,
      );

  /// Есть ли ссылка, которой можно поделиться.
  bool get hasLink => (link ?? '').isNotEmpty;
}

/// Последний релиз приложения (`GET /app/release`) — проверка обновлений.
class AppRelease {
  const AppRelease({
    this.version = '',
    this.releaseUrl = '',
    this.downloadUrl = '',
    this.pageUrl = '',
  });

  /// Версия последнего релиза (`0.5.2`). Пусто — релиза нет или GitHub недоступен.
  final String version;

  /// Страница релиза на GitHub.
  final String releaseUrl;

  /// Прямая ссылка на файл для платформы (APK/MSI) или страница скачивания.
  final String downloadUrl;

  /// Страница скачивания на сайте (`/download/`).
  final String pageUrl;

  factory AppRelease.fromJson(Map<String, dynamic> json) => AppRelease(
        version: json['version'] as String? ?? '',
        releaseUrl: json['release_url'] as String? ?? '',
        downloadUrl: json['download_url'] as String? ?? '',
        pageUrl: json['page_url'] as String? ?? '',
      );

  /// Есть ли данные о релизе (можно сравнивать версии).
  bool get hasRelease => version.isNotEmpty;
}

/// Тариф (`GET /plans`).
class Plan {
  const Plan({
    required this.code,
    required this.title,
    required this.months,
    required this.price,
    required this.perMonth,
  });

  final String code;
  final String title;
  final int months;
  final num price;
  final num perMonth;

  factory Plan.fromJson(Map<String, dynamic> json) => Plan(
        code: json['code'] as String? ?? '',
        title: json['title'] as String? ?? '',
        months: (json['months'] as num?)?.toInt() ?? 0,
        price: json['price'] as num? ?? 0,
        perMonth: json['per_month'] as num? ?? 0,
      );
}

/// Сервер (`GET /servers`).
class VpnServer {
  const VpnServer({
    required this.id,
    this.acontrolId,
    this.name = '',
    this.label = '',
    this.title = '',
    this.fullTitle = '',
    this.flag = '',
    this.exitFlag = '',
    this.country = '',
    this.countryCode = '',
    this.exitCountry = '',
    this.configName = '',
    this.city = '',
    this.location = '',
    this.routeLabel = '',
    this.isCascade = false,
    this.isDefault = false,
    this.isFull = false,
    this.isOnline = true,
    this.statusLabel = '',
    this.statusNote = '',
    this.isForRussia = false,
  });

  final int id;
  final String? acontrolId;
  final String name;
  final String label;

  /// Читаемое название для списка: «Финляндия (FI1)». Флаг в списке показываем
  /// отдельной иконкой, поэтому здесь его нет.
  final String title;

  /// Название с флагом: «🇫🇮 Финляндия (FI1)». Для подписи активного
  /// подключения, где отдельной иконки нет.
  final String fullTitle;

  final String flag;

  /// Флаг страны выхода: у каскада — куда реально уходит трафик. В списке
  /// показываем именно его (пользователю важнее страна выхода). Для прямого
  /// сервера совпадает с [flag]. Может быть пустым у старого бэкенда.
  final String exitFlag;

  final String country;
  final String countryCode;

  /// Название страны выхода по-русски («Нидерланды»). Для прямого сервера
  /// совпадает со страной самого сервера. Пусто у старого бэкенда.
  final String exitCountry;

  /// Код подключения: имя сервера («DE1») или каскад «RU4NL1» (вход + выход).
  /// Используется в названии строки списка.
  final String configName;

  final String city;
  final String location;
  final String routeLabel;
  final bool isCascade;
  final bool isDefault;
  final bool isFull;
  final bool isOnline;
  final String statusLabel;
  final String statusNote;
  final bool isForRussia;

  factory VpnServer.fromJson(Map<String, dynamic> json) => VpnServer(
        id: (json['id'] as num?)?.toInt() ?? 0,
        acontrolId: json['acontrol_id']?.toString(),
        name: json['name'] as String? ?? '',
        label: json['label'] as String? ?? '',
        title: json['title'] as String? ?? '',
        fullTitle: json['full_title'] as String? ?? '',
        flag: json['flag'] as String? ?? '',
        exitFlag: json['exit_flag'] as String? ?? '',
        country: json['country'] as String? ?? '',
        countryCode: json['country_code'] as String? ?? '',
        exitCountry: json['exit_country'] as String? ?? '',
        configName: json['config_name'] as String? ?? '',
        city: json['city'] as String? ?? '',
        location: json['location'] as String? ?? '',
        routeLabel: json['route_label'] as String? ?? '',
        isCascade: json['is_cascade'] as bool? ?? false,
        isDefault: json['is_default'] as bool? ?? false,
        isFull: json['is_full'] as bool? ?? false,
        isOnline: json['is_online'] as bool? ?? true,
        statusLabel: json['status_label'] as String? ?? '',
        statusNote: json['status_note'] as String? ?? '',
        isForRussia: json['is_for_russia'] as bool? ?? false,
      );

  /// Сериализация для локального кэша (обратна [fromJson]).
  Map<String, dynamic> toJson() => {
        'id': id,
        'acontrol_id': acontrolId,
        'name': name,
        'label': label,
        'title': title,
        'full_title': fullTitle,
        'flag': flag,
        'exit_flag': exitFlag,
        'country': country,
        'country_code': countryCode,
        'exit_country': exitCountry,
        'config_name': configName,
        'city': city,
        'location': location,
        'route_label': routeLabel,
        'is_cascade': isCascade,
        'is_default': isDefault,
        'is_full': isFull,
        'is_online': isOnline,
        'status_label': statusLabel,
        'status_note': statusNote,
        'is_for_russia': isForRussia,
      };

  /// Название для строки списка: читаемое с бэкенда, иначе — фолбэк.
  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    if (label.trim().isNotEmpty) return label.trim();
    if (name.trim().isNotEmpty) return name.trim();
    final parts = [country, city].where((s) => s.trim().isNotEmpty).toList();
    return parts.isEmpty ? 'Сервер $id' : parts.join(', ');
  }

  /// Название для строки списка серверов: страна выхода и код подключения
  /// в скобках — «Нидерланды (RU4NL1)». Так у каскада видно и куда уходит
  /// трафик, и по какому маршруту, без громоздкой цепочки «Россия (RU4) →
  /// Нидерланды (NL1)». Для старого бэкенда без новых полей — [displayTitle].
  String get listTitle {
    final exit = exitCountry.trim();
    final code = configName.trim();
    if (exit.isNotEmpty && code.isNotEmpty) return '$exit ($code)';
    if (code.isNotEmpty) return code;
    return displayTitle;
  }

  /// Название с флагом: для подписи активного подключения.
  String get displayFullTitle {
    if (fullTitle.trim().isNotEmpty) return fullTitle.trim();
    final base = displayTitle;
    return flag.isEmpty ? base : '$flag $base';
  }

  /// Флаг для иконки в списке: у каскада — страна выхода, иначе — страна
  /// сервера. Пустая строка, если флага нет (тогда покажем «🌐»).
  String get displayFlag {
    if (isCascade && exitFlag.trim().isNotEmpty) return exitFlag.trim();
    return flag;
  }

  bool get isAvailable => isOnline && !isFull;

  /// Можно ли выбрать сервер для подключения. Занятые выбрать нельзя;
  /// оффлайн — можно (приложение попробует подключиться).
  bool get canSelect => !isFull;

  /// Подпись состояния: «Занят», иначе текст от бэкенда, иначе «Онлайн»/
  /// «Оффлайн».
  String get statusText {
    if (isFull) return 'Занят';
    if (statusLabel.trim().isNotEmpty) return statusLabel.trim();
    return isOnline ? 'Онлайн' : 'Оффлайн';
  }
}

/// Ключ клиента (`GET /configs`).
class VpnConfigSummary {
  const VpnConfigSummary({
    required this.id,
    required this.serverId,
    required this.serverName,
    required this.serverLabel,
    required this.serverFlag,
    this.serverExitFlag = '',
    this.createdAt,
    this.hasConf = false,
  });

  final int id;
  final int serverId;
  final String serverName;
  final String serverLabel;
  final String serverFlag;
  final String serverExitFlag;
  final DateTime? createdAt;
  final bool hasConf;

  factory VpnConfigSummary.fromJson(Map<String, dynamic> json) {
    final server = json['server'] as Map<String, dynamic>? ?? const {};
    return VpnConfigSummary(
      id: (json['id'] as num?)?.toInt() ?? 0,
      serverId: (json['server_id'] as num?)?.toInt() ?? 0,
      serverName: server['name'] as String? ?? '',
      serverLabel: server['label'] as String? ?? '',
      serverFlag: server['flag'] as String? ?? '',
      serverExitFlag: server['exit_flag'] as String? ?? '',
      createdAt: _date(json['created_at']),
      hasConf: json['has_conf'] as bool? ?? false,
    );
  }
}

/// Разобранный конфиг для туннеля (`POST /configs`, `GET /configs/{id}`).
class VpnConfig {
  const VpnConfig({
    required this.id,
    required this.server,
    this.hasConf = false,
    this.address = '',
    this.dns = const [],
    this.privateKey = '',
    this.peerPublicKey = '',
    this.presharedKey,
    this.allowedIps = const [],
    this.endpoint = '',
    this.persistentKeepalive = '',
    this.mtu,
    this.awg = const {},
    this.key,
  });

  final int id;
  final ConfigServer server;
  final bool hasConf;
  final String address;
  final List<String> dns;
  final String privateKey;
  final String peerPublicKey;
  final String? presharedKey;
  final List<String> allowedIps;
  final String endpoint;
  final String persistentKeepalive;
  final int? mtu;

  /// Параметры обфускации AmneziaWG 3.1 — как есть, строками.
  final Map<String, String> awg;

  /// Исходный ключ `vpn://` — для импорта в сторонние клиенты.
  final String? key;

  factory VpnConfig.fromJson(Map<String, dynamic> json) {
    final serverJson = json['server'] as Map<String, dynamic>? ?? const {};
    final awgRaw = json['awg'] as Map<String, dynamic>? ?? const {};
    return VpnConfig(
      id: (json['id'] as num?)?.toInt() ?? 0,
      server: ConfigServer.fromJson(serverJson),
      hasConf: json['has_conf'] as bool? ?? false,
      address: json['address'] as String? ?? '',
      dns: _stringList(json['dns']),
      privateKey: json['private_key'] as String? ?? '',
      peerPublicKey: json['peer_public_key'] as String? ?? '',
      presharedKey: json['preshared_key'] as String?,
      allowedIps: _stringList(json['allowed_ips']),
      endpoint: json['endpoint'] as String? ?? '',
      persistentKeepalive: json['persistent_keepalive']?.toString() ?? '',
      mtu: (json['mtu'] as num?)?.toInt(),
      awg: awgRaw.map((k, v) => MapEntry(k, v?.toString() ?? '')),
      key: json['key'] as String?,
    );
  }

  /// Готов ли конфиг к поднятию туннеля.
  bool get isComplete =>
      hasConf &&
      address.isNotEmpty &&
      privateKey.isNotEmpty &&
      peerPublicKey.isNotEmpty &&
      endpoint.isNotEmpty;
}

/// Сервер внутри разобранного конфига.
class ConfigServer {
  const ConfigServer({
    required this.id,
    this.name = '',
    this.label = '',
    this.title = '',
    this.fullTitle = '',
    this.configName = '',
    this.country = '',
    this.countryCode = '',
    this.city = '',
    this.flag = '',
    this.exitFlag = '',
    this.isCascade = false,
    this.routeLabel = '',
  });

  final int id;
  final String name;
  final String label;

  /// Читаемое название: «Финляндия (FI1)».
  final String title;

  /// Название с флагом: «🇫🇮 Финляндия (FI1)».
  final String fullTitle;

  final String configName;
  final String country;
  final String countryCode;
  final String city;
  final String flag;

  /// Флаг страны выхода (у каскада — куда уходит трафик).
  final String exitFlag;

  final bool isCascade;
  final String routeLabel;

  factory ConfigServer.fromJson(Map<String, dynamic> json) => ConfigServer(
        id: (json['id'] as num?)?.toInt() ?? 0,
        name: json['name'] as String? ?? '',
        label: json['label'] as String? ?? '',
        title: json['title'] as String? ?? '',
        fullTitle: json['full_title'] as String? ?? '',
        configName: json['config_name'] as String? ?? '',
        country: json['country'] as String? ?? '',
        countryCode: json['country_code'] as String? ?? '',
        city: json['city'] as String? ?? '',
        flag: json['flag'] as String? ?? '',
        exitFlag: json['exit_flag'] as String? ?? '',
        isCascade: json['is_cascade'] as bool? ?? false,
        routeLabel: json['route_label'] as String? ?? '',
      );

  /// Название с флагом для подписи активного подключения: «🇫🇮 Финляндия (FI1)».
  /// Фолбэк — имя подключения (`config_name`), затем метка и код.
  String get displayFullTitle {
    if (fullTitle.trim().isNotEmpty) return fullTitle.trim();
    final base = title.trim().isNotEmpty
        ? title.trim()
        : (label.trim().isNotEmpty ? label.trim() : name);
    return flag.isEmpty ? base : '$flag $base';
  }

  /// Флаг страны выхода: у каскада — куда уходит трафик, иначе — свой.
  String get displayFlag {
    if (isCascade && exitFlag.trim().isNotEmpty) return exitFlag.trim();
    return flag;
  }

  /// Имя подключения в системе — как `server.config_name` на сайте.
  String get displayName {
    if (configName.trim().isNotEmpty) return configName.trim();
    if (label.trim().isNotEmpty) return label.trim();
    return name;
  }
}

/// Ответ на старт входа через Telegram.
class AuthStart {
  const AuthStart({
    required this.nonce,
    required this.deepLink,
    this.expiresAt,
  });

  final String nonce;
  final String deepLink;
  final DateTime? expiresAt;

  factory AuthStart.fromJson(Map<String, dynamic> json) => AuthStart(
        nonce: json['nonce'] as String? ?? '',
        deepLink: json['deep_link'] as String? ?? '',
        expiresAt: _date(json['expires_at']),
      );
}

/// Статус входа.
enum AuthStatus { pending, confirmed, expired, unknown }

/// Результат опроса статуса входа.
class AuthStatusResult {
  const AuthStatusResult({required this.status, this.token});

  final AuthStatus status;
  final String? token;
}

DateTime? _date(Object? value) {
  if (value is String && value.isNotEmpty) return DateTime.tryParse(value);
  return null;
}

List<String> _stringList(Object? value) {
  if (value is List) {
    return value.map((e) => e.toString()).toList(growable: false);
  }
  return const [];
}
