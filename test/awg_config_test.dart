import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/api/models.dart';
import 'package:jatare_app/state/tunnel.dart';
import 'package:jatare_app/tunnel/awg_config.dart';

void main() {
  group('base64KeyToHex', () {
    test('переводит base64-ключ в hex', () {
      // 32 нулевых байта: base64 → 64 нуля в hex.
      const b64 = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=';
      expect(base64KeyToHex(b64), '0' * 64);
    });

    test('переводит реальный ключ в hex длиной 64', () {
      const b64 = 'CBQX2PhyfVPr/ZnKubOdP0C/Pu8BuW6pc3ZMQjYkCWY=';
      final hex = base64KeyToHex(b64)!;
      expect(hex.length, 64);
      expect(RegExp(r'^[0-9a-f]+$').hasMatch(hex), isTrue);
    });

    test('пустое значение даёт null', () {
      expect(base64KeyToHex(''), isNull);
      expect(base64KeyToHex('   '), isNull);
    });
  });

  group('buildAwgUserspaceConfig', () {
    test('переводит параметры AWG в UAPI и on/off в 1/0', () {
      const config = VpnConfig(
        id: 1,
        server: ConfigServer(id: 1, configName: 'DE1'),
        hasConf: true,
        address: '10.8.3.3/32',
        dns: ['1.1.1.1'],
        // Ключи в конфиге — base64, ядро ждёт hex.
        privateKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
        peerPublicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
        presharedKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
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
          'HeaderProtectionKey': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
          'ContentPaddingAddition': '8-24',
          'RandomTrailers': 'on',
          'DisableCookies': 'on',
        },
      );

      final uapi = buildAwgUserspaceConfig(config);

      // Ключи должны быть в hex (64 нуля), а не в base64.
      expect(uapi, contains('private_key=${'0' * 64}'));
      expect(uapi, contains('public_key=${'0' * 64}'));
      expect(uapi, contains('preshared_key=${'0' * 64}'));
      expect(uapi, contains('header_protection_key=${'0' * 64}'));
      expect(uapi, isNot(contains('AAAA')));
      expect(uapi, contains('jc=4'));
      expect(uapi, contains('jmin=10'));
      expect(uapi, contains('h1=349391703-982235062'));
      expect(uapi, contains('i1=<r 2><b 0x...>'));
      expect(uapi, contains('content_padding_addition=8-24'));
      // on/off ядро не понимает — должно стать 1/0.
      expect(uapi, contains('random_trailers=1'));
      expect(uapi, contains('disable_cookies=1'));
      expect(uapi, contains('replace_peers=true'));
      expect(uapi, contains('allowed_ip=0.0.0.0/0'));
      expect(uapi, contains('endpoint=ru2.srv.jatare.xyz:47300'));
      expect(uapi, contains('persistent_keepalive_interval=25'));
    });

    test('пропускает пустые параметры обфускации', () {
      const config = VpnConfig(
        id: 1,
        server: ConfigServer(id: 1),
        privateKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
        peerPublicKey: 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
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
    test('displayTitle берёт читаемое название с бэкенда', () {
      const server = VpnServer(id: 1, title: 'Финляндия (FI1)');
      expect(server.displayTitle, 'Финляндия (FI1)');
    });

    test('displayTitle падает на метку, если названия нет', () {
      const server = VpnServer(id: 1, label: 'DE1 🇩🇪');
      expect(server.displayTitle, 'DE1 🇩🇪');
    });

    test('displayTitle собирает заголовок из страны и города в крайнем случае', () {
      const server = VpnServer(id: 1, country: 'Германия', city: 'Франкфурт');
      expect(server.displayTitle, 'Германия, Франкфурт');
    });

    test('listTitle: страна выхода и код подключения в скобках', () {
      const server = VpnServer(
        id: 1,
        exitCountry: 'Нидерланды',
        configName: 'RU4NL1',
        isCascade: true,
      );
      expect(server.listTitle, 'Нидерланды (RU4NL1)');
    });

    test('listTitle прямого сервера: страна и имя сервера', () {
      const server = VpnServer(
        id: 1,
        exitCountry: 'Финляндия',
        configName: 'FI1',
      );
      expect(server.listTitle, 'Финляндия (FI1)');
    });

    test('listTitle падает на displayTitle, если новых полей нет', () {
      const server = VpnServer(id: 1, title: 'Россия (RU2) → Германия (DE1)');
      expect(server.listTitle, 'Россия (RU2) → Германия (DE1)');
    });

    test('displayFullTitle добавляет флаг к названию', () {
      const server = VpnServer(
        id: 1,
        title: 'Финляндия (FI1)',
        fullTitle: '🇫🇮 Финляндия (FI1)',
      );
      expect(server.displayFullTitle, '🇫🇮 Финляндия (FI1)');
    });

    test('displayFullTitle собирает из флага и названия, если нет готового', () {
      const server = VpnServer(id: 1, title: 'Финляндия (FI1)', flag: '🇫🇮');
      expect(server.displayFullTitle, '🇫🇮 Финляндия (FI1)');
    });

    test('доступен, только если онлайн и не заполнен', () {
      expect(const VpnServer(id: 1).isAvailable, isTrue);
      expect(const VpnServer(id: 1, isFull: true).isAvailable, isFalse);
      expect(const VpnServer(id: 1, isOnline: false).isAvailable, isFalse);
    });

    test('занятый выбрать нельзя, оффлайн — можно', () {
      expect(const VpnServer(id: 1, isFull: true).canSelect, isFalse);
      expect(const VpnServer(id: 1, isOnline: false).canSelect, isTrue);
      expect(const VpnServer(id: 1).canSelect, isTrue);
    });

    test('подпись состояния: занят / оффлайн / онлайн', () {
      expect(const VpnServer(id: 1, isFull: true).statusText, 'Занят');
      expect(const VpnServer(id: 1, isOnline: false).statusText, 'Оффлайн');
      expect(const VpnServer(id: 1).statusText, 'Онлайн');
      expect(
        const VpnServer(id: 1, isOnline: false, statusLabel: 'Нет связи')
            .statusText,
        'Нет связи',
      );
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

  group('VpnConflict', () {
    test('по умолчанию конфликтов нет', () {
      const conflict = VpnConflict();
      expect(conflict.otherVpnActive, isFalse);
      expect(conflict.alwaysOnOtherApp, isFalse);
      expect(conflict.hasConflict, isFalse);
    });

    test('активный чужой VPN — конфликт', () {
      const conflict = VpnConflict(otherVpnActive: true);
      expect(conflict.hasConflict, isTrue);
    });

    test('Always-on у другого приложения — конфликт', () {
      const conflict = VpnConflict(alwaysOnOtherApp: true);
      expect(conflict.hasConflict, isTrue);
    });
  });

  group('TunnelStatus.address', () {
    test('берёт адрес из активного конфига', () {
      const status = TunnelStatus(
        state: TunnelState.up,
        activeConfig: VpnConfig(
          id: 1,
          server: ConfigServer(id: 1),
          address: '10.8.3.3/32',
        ),
      );
      expect(status.address, '10.8.3.3/32');
    });

    test('без конфига использует адрес нативного слоя', () {
      const status = TunnelStatus(
        state: TunnelState.up,
        tunnelAddress: '10.9.9.2/32',
      );
      expect(status.address, '10.9.9.2/32');
    });

    test('в отключённом состоянии адреса нет', () {
      const status = TunnelStatus();
      expect(status.address, isNull);
    });

    test('copyWith очищает адрес', () {
      const status = TunnelStatus(tunnelAddress: '10.9.9.2/32');
      expect(status.copyWith(clearTunnelAddress: true).tunnelAddress, isNull);
    });
  });
}
