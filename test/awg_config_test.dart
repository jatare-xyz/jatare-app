import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/api/models.dart';
import 'package:jatare_app/tunnel/awg_config.dart';

void main() {
  group('buildAwgUserspaceConfig', () {
    test('переводит параметры AWG в UAPI и on/off в 1/0', () {
      const config = VpnConfig(
        id: 1,
        server: ConfigServer(id: 1, configName: 'DE1'),
        hasConf: true,
        address: '10.8.3.3/32',
        dns: ['1.1.1.1'],
        privateKey: 'PRIV',
        peerPublicKey: 'PUB',
        presharedKey: 'PSK',
        allowedIps: ['0.0.0.0/0', '::/0'],
        endpoint: 'ru2.srv.jatare.xyz:47300',
        persistentKeepalive: '25',
        awg: {
          'Jc': '4',
          'Jmin': '10',
          'Jmax': '50',
          'S1': '12',
          'H1': '349391703-982235062',
          'I1': '<r 2><b 0x...>',
          'HeaderProtectionKey': 'abcd',
          'ContentPaddingAddition': '8-24',
          'RandomTrailers': 'on',
          'DisableCookies': 'on',
        },
      );

      final uapi = buildAwgUserspaceConfig(config);

      expect(uapi, contains('private_key=PRIV'));
      expect(uapi, contains('jc=4'));
      expect(uapi, contains('jmin=10'));
      expect(uapi, contains('h1=349391703-982235062'));
      expect(uapi, contains('i1=<r 2><b 0x...>'));
      expect(uapi, contains('header_protection_key=abcd'));
      expect(uapi, contains('content_padding_addition=8-24'));
      // on/off ядро не понимает — должно стать 1/0.
      expect(uapi, contains('random_trailers=1'));
      expect(uapi, contains('disable_cookies=1'));
      expect(uapi, contains('replace_peers=true'));
      expect(uapi, contains('public_key=PUB'));
      expect(uapi, contains('allowed_ip=0.0.0.0/0'));
      expect(uapi, contains('endpoint=ru2.srv.jatare.xyz:47300'));
      expect(uapi, contains('persistent_keepalive_interval=25'));
      expect(uapi, contains('preshared_key=PSK'));
    });

    test('пропускает пустые параметры обфускации', () {
      const config = VpnConfig(
        id: 1,
        server: ConfigServer(id: 1),
        privateKey: 'PRIV',
        peerPublicKey: 'PUB',
        endpoint: 'host:1',
        awg: {'Jc': '', 'Jmin': '10'},
      );

      final uapi = buildAwgUserspaceConfig(config);
      expect(uapi, isNot(contains('jc=')));
      expect(uapi, contains('jmin=10'));
    });
  });

  group('uapiBool', () {
    test('распознаёт on/true/1 как 1, остальное — 0', () {
      expect(uapiBool('on'), '1');
      expect(uapiBool('true'), '1');
      expect(uapiBool('1'), '1');
      expect(uapiBool('off'), '0');
      expect(uapiBool(''), '0');
    });
  });

  group('VpnServer', () {
    test('собирает заголовок из страны и города, если нет метки', () {
      const server = VpnServer(id: 1, country: 'Германия', city: 'Франкфурт');
      expect(server.title, 'Германия, Франкфурт');
    });

    test('доступен, только если онлайн и не заполнен', () {
      expect(const VpnServer(id: 1).isAvailable, isTrue);
      expect(const VpnServer(id: 1, isFull: true).isAvailable, isFalse);
      expect(const VpnServer(id: 1, isOnline: false).isAvailable, isFalse);
    });
  });

  group('VpnConfig', () {
    test('неполный конфиг не готов к поднятию туннеля', () {
      const config = VpnConfig(id: 1, server: ConfigServer(id: 1));
      expect(config.isComplete, isFalse);
    });

    test('полный конфиг готов', () {
      const config = VpnConfig(
        id: 1,
        server: ConfigServer(id: 1),
        hasConf: true,
        address: '10.0.0.1/32',
        privateKey: 'a',
        peerPublicKey: 'b',
        endpoint: 'h:1',
      );
      expect(config.isComplete, isTrue);
    });
  });
}
