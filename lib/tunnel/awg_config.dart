/// Сборка UAPI-строки для ядра `amneziawg-go` из разобранного конфига API.
///
/// Формат — тот же, что понимает `device.IpcSet` (см. `device/uapi.go`):
/// строки `ключ=значение`, `public_key=` открывает новый пир. Имена параметров
/// обфускации AmneziaWG 3.1 отличаются от человеческих из `.conf`:
///
/// | в конфиге               | в UAPI                     |
/// |-------------------------|----------------------------|
/// | Jc/Jmin/Jmax            | jc/jmin/jmax               |
/// | S1..S4                  | s1..s4                     |
/// | H1..H4                  | h1..h4                     |
/// | I1..I5                  | i1..i5                     |
/// | HeaderProtectionKey     | header_protection_key      |
/// | ContentPaddingAddition  | content_padding_addition   |
/// | RekeyAfterTime          | rekey_after_time           |
/// | RekeyTimeout            | rekey_timeout              |
/// | RejectAfterTime         | reject_after_time          |
/// | KeepaliveTimeout        | keepalive_timeout          |
/// | MaxHandshakeAttempts    | max_handshake_attempts     |
/// | RandomTrailers          | random_trailers            |
/// | DisableCookies          | disable_cookies            |
///
/// Булевы `on`/`off` ядро не понимает (`strconv.ParseBool`): переводим в 1/0.
library;

import 'dart:convert';

import '../api/models.dart';

/// Соответствие ключей AWG из конфига API и UAPI ядра.
const Map<String, String> _awgKeyMap = {
  'Jc': 'jc',
  'Jmin': 'jmin',
  'Jmax': 'jmax',
  'S1': 's1',
  'S2': 's2',
  'S3': 's3',
  'S4': 's4',
  'H1': 'h1',
  'H2': 'h2',
  'H3': 'h3',
  'H4': 'h4',
  'I1': 'i1',
  'I2': 'i2',
  'I3': 'i3',
  'I4': 'i4',
  'I5': 'i5',
  'HeaderProtectionKey': 'header_protection_key',
  'ContentPaddingAddition': 'content_padding_addition',
  'RekeyAfterTime': 'rekey_after_time',
  'RekeyTimeout': 'rekey_timeout',
  'RejectAfterTime': 'reject_after_time',
  'KeepaliveTimeout': 'keepalive_timeout',
  'MaxHandshakeAttempts': 'max_handshake_attempts',
  'RandomTrailers': 'random_trailers',
  'DisableCookies': 'disable_cookies',
};

/// Переводит `on`/`off`/`true`/`false` в UAPI-значение `1`/`0`.
String uapiBool(String value) {
  switch (value.trim().toLowerCase()) {
    case 'on':
    case '1':
    case 'true':
    case 't':
    case 'yes':
      return '1';
    default:
      return '0';
  }
}

/// Переводит ключ из base64 (как в `.conf` и в ответе API) в hex.
///
/// Ядро `amneziawg-go` через UAPI принимает ключи в hex: `device/uapi.go`
/// разбирает `private_key`, `public_key`, `preshared_key` и
/// `header_protection_key` как hex-строку. Если передать base64 как есть,
/// ядро отвергнет конфиг.
String? base64KeyToHex(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  try {
    final bytes = base64.decode(trimmed);
    final hex = StringBuffer();
    for (final b in bytes) {
      hex.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return hex.toString();
  } catch (_) {
    // Уже hex или неизвестный формат — отдаём как есть.
    return trimmed;
  }
}

/// Собирает UAPI-строку для `amneziawg-go` из разобранного конфига.
///
/// Пустые значения AWG пропускаются: ядро подставит свои значения по умолчанию.
/// [endpointOverride] — уже разрешённый адрес узла: ядро принимает в `endpoint`
/// только IP, а в конфиге лежит имя хоста (см. `resolveEndpoint`).
String buildAwgUserspaceConfig(
  VpnConfig config, {
  String? endpointOverride,
}) {
  final sb = StringBuffer();

  // Ключи конфига — base64, ядро ждёт hex.
  final privateKey = base64KeyToHex(config.privateKey);
  if (privateKey != null) {
    sb.writeln('private_key=$privateKey');
  }

  for (final entry in _awgKeyMap.entries) {
    final value = config.awg[entry.key];
    if (value == null || value.trim().isEmpty) continue;
    final isBool =
        entry.key == 'RandomTrailers' || entry.key == 'DisableCookies';
    if (entry.key == 'HeaderProtectionKey') {
      final hex = base64KeyToHex(value);
      if (hex != null) sb.writeln('${entry.value}=$hex');
      continue;
    }
    sb.writeln('${entry.value}=${isBool ? uapiBool(value) : value.trim()}');
  }

  sb.writeln('replace_peers=true');

  final publicKey = base64KeyToHex(config.peerPublicKey);
  if (publicKey != null) {
    sb.writeln('public_key=$publicKey');
  }

  for (final ip in config.allowedIps) {
    if (ip.trim().isEmpty) continue;
    sb.writeln('allowed_ip=${ip.trim()}');
  }

  if (config.endpoint.trim().isNotEmpty) {
    sb.writeln('endpoint=${endpointOverride ?? config.endpoint.trim()}');
  }

  final keepalive = config.persistentKeepalive.trim();
  if (keepalive.isNotEmpty && keepalive != '0') {
    sb.writeln('persistent_keepalive_interval=$keepalive');
  }

  final psk = base64KeyToHex(config.presharedKey ?? '');
  if (psk != null) {
    sb.writeln('preshared_key=$psk');
  }

  return sb.toString();
}
