import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/app/tray.dart';
import 'package:jatare_app/state/tunnel.dart';

void main() {
  group('TrayPresentation', () {
    test('отключено: серая иконка и «Подключить»', () {
      const p = TrayPresentation(TrayTunnelState.off);
      expect(p.iconAsset, 'assets/tray/tray_off.png');
      expect(p.tooltip, contains('не подключено'));
      expect(p.toggleLabel, 'Подключить');
      expect(p.toggleEnabled, isTrue);
    });

    test('подключено: коралловая иконка и «Отключить»', () {
      const p = TrayPresentation(TrayTunnelState.on);
      expect(p.iconAsset, 'assets/tray/tray_on.png');
      expect(p.tooltip, contains('подключено'));
      expect(p.toggleLabel, 'Отключить');
      expect(p.toggleEnabled, isTrue);
    });

    test('подключение: пункт управления недоступен', () {
      const p = TrayPresentation(TrayTunnelState.busy);
      expect(p.iconAsset, 'assets/tray/tray_busy.png');
      expect(p.toggleEnabled, isFalse);
    });

    test('маппинг состояний туннеля', () {
      expect(
        TrayPresentation.fromTunnel(TunnelState.down),
        TrayTunnelState.off,
      );
      expect(
        TrayPresentation.fromTunnel(TunnelState.connecting),
        TrayTunnelState.busy,
      );
      expect(
        TrayPresentation.fromTunnel(TunnelState.disconnecting),
        TrayTunnelState.busy,
      );
      expect(TrayPresentation.fromTunnel(TunnelState.up), TrayTunnelState.on);
    });
  });
}
