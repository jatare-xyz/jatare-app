import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/tunnel/split_tunnel.dart';

void main() {
  group('SplitTunnelMode', () {
    test('wire-строки совпадают с нативной стороной', () {
      expect(SplitTunnelMode.off.wire, 'off');
      expect(SplitTunnelMode.include.wire, 'include');
      expect(SplitTunnelMode.exclude.wire, 'exclude');
    });

    test('разбирает строки и неизвестное сводит к off', () {
      expect(SplitTunnelModeWire.fromWire('include'), SplitTunnelMode.include);
      expect(SplitTunnelModeWire.fromWire('exclude'), SplitTunnelMode.exclude);
      expect(SplitTunnelModeWire.fromWire('off'), SplitTunnelMode.off);
      expect(SplitTunnelModeWire.fromWire(null), SplitTunnelMode.off);
      expect(SplitTunnelModeWire.fromWire('что-то'), SplitTunnelMode.off);
    });
  });

  group('effectivePackages', () {
    test('выключенный режим — пусто', () {
      expect(
        effectivePackages(
          mode: SplitTunnelMode.off,
          packages: {'com.example.app'},
        ),
        isEmpty,
      );
    });

    test('включающий режим исключает собственный пакет', () {
      final result = effectivePackages(
        mode: SplitTunnelMode.include,
        packages: {'com.example.app', 'xyz.jatare.app'},
      );
      expect(result, {'com.example.app'});
    });

    test('исключающий режим оставляет пакеты как есть', () {
      final result = effectivePackages(
        mode: SplitTunnelMode.exclude,
        packages: {'com.example.app'},
      );
      expect(result, {'com.example.app'});
    });
  });

  group('SplitTunnelConfig', () {
    test('сериализуется и разбирается обратно', () {
      const config = SplitTunnelConfig(
        mode: SplitTunnelMode.exclude,
        packages: {'com.example.app', 'org.telegram.messenger'},
      );
      final restored = SplitTunnelConfig.fromMap(config.toMap());
      expect(restored.mode, SplitTunnelMode.exclude);
      expect(restored.packages, config.packages);
    });

    test('терпим к пустому словарю', () {
      final config = SplitTunnelConfig.fromMap(const {});
      expect(config.mode, SplitTunnelMode.off);
      expect(config.packages, isEmpty);
    });

    test('пустой включающий список распознаётся', () {
      const config = SplitTunnelConfig(mode: SplitTunnelMode.include);
      expect(config.isEmptyInclude, isTrue);

      const withApps = SplitTunnelConfig(
        mode: SplitTunnelMode.include,
        packages: {'com.example.app'},
      );
      expect(withApps.isEmptyInclude, isFalse);

      const off = SplitTunnelConfig();
      expect(off.isEmptyInclude, isFalse);
    });
  });

  group('AppInfo', () {
    test('разбирает словарь с нативной стороны', () {
      final app = AppInfo.fromMap(const {
        'package': 'com.example.app',
        'label': 'Пример',
        'isSystem': true,
      });
      expect(app.packageName, 'com.example.app');
      expect(app.label, 'Пример');
      expect(app.isSystem, isTrue);
      expect(app.initial, 'П');
    });

    test('пустая метка даёт «?»', () {
      expect(const AppInfo(packageName: 'a', label: '  ').initial, '?');
    });
  });
}
