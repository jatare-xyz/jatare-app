import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Базовый адрес API. Продакшн-бэкенд Jatare.
const String kApiBaseUrl = 'https://jatare.xyz/api/v1';

/// Таймаут HTTP-запросов к API.
///
/// Без него запрос к недоступному серверу висел до таймаута ОС (минуты и
/// дольше): приложение не могло дойти до экрана и «застревало» на сплэше.
/// 15 секунд — компромисс: медленная мобильная сеть успевает ответить, а при
/// полном отсутствии связи пользователь ждёт недолго.
const Duration kApiTimeout = Duration(seconds: 15);

/// Ошибка API с понятным для пользователя сообщением.
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode, this.code});

  final String message;
  final int? statusCode;

  /// Машиночитаемый код ошибки от бэкенда (`no_subscription`, `server_full`…).
  final String? code;

  @override
  String toString() => 'ApiException($statusCode, $code): $message';
}

/// Тонкий клиент над REST API v1.
///
/// Токен устройства передаётся в `Authorization: Bearer`. Токен хранит и
/// подставляет вызывающая сторона — клиент не знает, где он лежит.
class JatareApi {
  JatareApi({
    http.Client? httpClient,
    String baseUrl = kApiBaseUrl,
    Duration timeout = kApiTimeout,
  })  : _http = httpClient ?? http.Client(),
        _baseUrl = baseUrl,
        _timeout = timeout;

  final http.Client _http;
  final String _baseUrl;

  /// Сколько ждём ответа сервера. Без этого запрос к недоступному API мог
  /// висеть до таймаута ОС (минуты), и приложение «застревало» на сплэше.
  final Duration _timeout;

  /// Текущий токен устройства. `null` — не авторизован.
  String? token;

  Map<String, String> get _headers => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (token != null && token!.isNotEmpty)
          'Authorization': 'Bearer $token',
      };

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$_baseUrl$path').replace(queryParameters: query);

  /// Разбирает тело ответа и бросает `ApiException` при ошибке.
  Map<String, dynamic> _decode(http.Response response) {
    final body = response.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return body;
    }
    throw ApiException(
      body['detail'] as String? ?? 'Ошибка сервера (${response.statusCode})',
      statusCode: response.statusCode,
      code: body['code'] as String?,
    );
  }

  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, String>? query,
    bool authorized = true,
  }) async {
    final response = await _send(
      () => _http.get(
        _uri(path, query),
        headers: authorized ? _headers : _publicHeaders,
      ),
    );
    return _decode(response);
  }

  Future<Map<String, dynamic>> _post(
    String path, {
    Object? body,
    bool authorized = true,
  }) async {
    final response = await _send(
      () => _http.post(
        _uri(path),
        headers: authorized ? _headers : _publicHeaders,
        body: body == null ? null : jsonEncode(body),
      ),
    );
    return _decode(response);
  }

  /// Выполняет запрос с таймаутом, превращая сетевые сбои в [ApiException].
  ///
  /// Сетевые ошибки (нет связи, таймаут, обрыв) отдаём без [ApiException.statusCode]:
  /// вызывающие по нему отличают «сервер ответил отказом» от «сервер недоступен».
  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      return await request().timeout(_timeout);
    } on TimeoutException {
      throw ApiException(
        'Сервер не отвечает. Проверьте подключение к интернету.',
      );
    } on http.ClientException {
      throw ApiException(
        'Не удалось подключиться к серверу. Проверьте интернет.',
      );
    } on SocketException {
      throw ApiException(
        'Не удалось подключиться к серверу. Проверьте интернет.',
      );
    }
  }

  Map<String, String> get _publicHeaders => const {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      };

  // --- Вход через Telegram и ВКонтакте ---

  /// Начинает вход через Telegram: возвращает nonce и deep-link на бота.
  ///
  /// `os` — операционная система приложения: сервер сохраняет её за клиентом.
  Future<AuthStart> startTelegramAuth({String? os}) async {
    final json = await _post(
      '/auth/telegram/start',
      body: {if (os != null && os.isNotEmpty) 'os': os},
      authorized: false,
    );
    return AuthStart.fromJson(json);
  }

  /// Начинает вход через ВКонтакте: возвращает nonce и ссылку на сообщество
  /// с параметром `ref=auth_<nonce>`.
  Future<AuthStart> startVkAuth({String? os}) async {
    final json = await _post(
      '/auth/vk/start',
      body: {if (os != null && os.isNotEmpty) 'os': os},
      authorized: false,
    );
    return AuthStart.fromJson(json);
  }

  /// Опрашивает общий статус входа по nonce (Telegram и ВК).
  Future<AuthStatusResult> authStatus(String nonce) async {
    try {
      final json = await _get(
        '/auth/status',
        query: {'nonce': nonce},
        authorized: false,
      );
      final status = json['status'] as String? ?? 'pending';
      return AuthStatusResult(
        status: switch (status) {
          'confirmed' => AuthStatus.confirmed,
          'expired' => AuthStatus.expired,
          'unknown' => AuthStatus.unknown,
          _ => AuthStatus.pending,
        },
        token: json['token'] as String?,
      );
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        return const AuthStatusResult(status: AuthStatus.unknown);
      }
      rethrow;
    }
  }

  /// Опрашивает статус входа по nonce (устаревший адрес, алиас [authStatus]).
  @Deprecated('Используйте authStatus — адрес общий для Telegram и ВК')
  Future<AuthStatusResult> telegramAuthStatus(String nonce) => authStatus(nonce);

  /// Отзывает текущий токен устройства.
  Future<void> logout() async {
    await _post('/auth/logout');
  }

  // --- Профиль ---

  Future<Customer> me() async {
    return Customer.fromJson(await _get('/me'));
  }

  /// Сообщает серверу ОС этого устройства. За клиентом сохраняется список всех
  /// ОС, с которых он заходил. Ошибку не считаем критичной: вход не должен
  /// ломаться, если сервер не принял сообщение.
  Future<List<String>> reportDevice(String os) async {
    final json = await _post('/me/device', body: {'os': os});
    final list = json['devices'] as List<dynamic>? ?? const [];
    return list.map((e) => e.toString()).toList(growable: false);
  }

  Future<Subscription> subscription() async {
    return Subscription.fromJson(await _get('/subscription'));
  }

  /// Включает бесплатный тест (7 дней). Доступен один раз на клиента.
  ///
  /// При `403` бросает [ApiException] с `code` = `trial_used` (тест уже
  /// использован) или `trial_active` (уже есть активная подписка).
  Future<TrialResult> startTrial() async {
    final json = await _post('/trial');
    return TrialResult.fromJson(json);
  }

  /// Персональная реферальная ссылка «приведи друга» и число приведённых,
  /// оплативших подписку клиентов.
  Future<Referral> referral() async {
    return Referral.fromJson(await _get('/referral'));
  }

  Future<List<Plan>> plans() async {
    final json = await _get('/plans', authorized: false);
    final list = json['plans'] as List<dynamic>? ?? const [];
    return list
        .map((e) => Plan.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  /// Последний релиз приложения для проверки обновления. Публичный эндпоинт:
  /// доступен до входа. `os` — операционная система приложения.
  Future<AppRelease> appRelease({String? os}) async {
    final json = await _get(
      '/app/release',
      query: {if (os != null && os.isNotEmpty) 'os': os},
      authorized: false,
    );
    return AppRelease.fromJson(json);
  }

  // --- Серверы ---

  Future<List<VpnServer>> servers() async {
    final json = await _get('/servers');
    final list = json['servers'] as List<dynamic>? ?? const [];
    return list
        .map((e) => VpnServer.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  // --- Ключи ---

  Future<List<VpnConfigSummary>> configs() async {
    final json = await _get('/configs');
    final list = json['configs'] as List<dynamic>? ?? const [];
    return list
        .map((e) => VpnConfigSummary.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  /// Выдаёт или перевыпускает ключ на сервере.
  Future<VpnConfig> issueConfig({int? serverId}) async {
    final json = await _post(
      '/configs',
      body: {if (serverId != null) 'server_id': serverId},
    );
    return VpnConfig.fromJson(json);
  }

  /// Возвращает разобранный конфиг по идентификатору ключа.
  Future<VpnConfig> config(int id) async {
    return VpnConfig.fromJson(await _get('/configs/$id'));
  }

  void close() => _http.close();
}
