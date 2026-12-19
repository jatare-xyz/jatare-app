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

/// Собирает UAPI-строку для `amneziawg-go` из разобранного конфига.
///
/// Пустые значения AWG пропускаются: ядро подставит свои значения по умолчанию.
String buildAwgUserspaceConfig(VpnConfig config) {
  final sb = StringBuffer();

  sb.writeln('private_key=${config.privateKey}');

  for (final entry in _awgKeyMap.entries) {
    final value = config.awg[entry.key];
    if (value == null || value.trim().isEmpty) continue;
    final isBool = entry.key == 'RandomTrailers' || entry.key == 'DisableCookies';
    sb.writeln('${entry.value}=${isBool ? uapiBool(value) : value.trim()}');
  }

  sb.writeln('replace_peers=true');
  sb.writeln('public_key=${config.peerPublicKey}');

  for (final ip in config.allowedIps) {
    if (ip.trim().isEmpty) continue;
    sb.writeln('allowed_ip=${ip.trim()}');
  }

  if (config.endpoint.trim().isNotEmpty) {
    sb.writeln('endpoint=${config.endpoint.trim()}');
  }

  final keepalive = config.persistentKeepalive.trim();
  if (keepalive.isNotEmpty && keepalive != '0') {
    sb.writeln('persistent_keepalive_interval=$keepalive');
  }

  final psk = config.presharedKey?.trim() ?? '';
  if (psk.isNotEmpty) {
    sb.writeln('preshared_key=$psk');
  }

  return sb.toString();
}
