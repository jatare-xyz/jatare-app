import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/api/jatare_api.dart';
import 'package:jatare_app/api/models.dart';
import 'package:jatare_app/app/autoconnect.dart';
import 'package:jatare_app/state/session.dart';
import 'package:jatare_app/state/tunnel.dart';

Session _signedIn() =>
    SessionSignedIn(api: JatareApi(), customer: const Customer(id: 1));

void main() {
  group('shouldAutoConnect', () {
    test('настройка выключена — не подключаемся', () {
      expect(
        shouldAutoConnect(
          autoconnect: false,
          session: _signedIn(),
          tunnelState: TunnelState.down,
        ),
        isFalse,
      );
    });

    test('сессия ещё грузится — ждём', () {
      expect(
        shouldAutoConnect(
          autoconnect: true,
          session: const SessionLoading(),
          tunnelState: TunnelState.down,
        ),
        isFalse,
      );
    });

    test('пользователь не вошёл — некому подключаться', () {
      expect(
        shouldAutoConnect(
          autoconnect: true,
          session: const SessionSignedOut(),
          tunnelState: TunnelState.down,
        ),
        isFalse,
      );
    });

    test('вошёл, туннель опущен — подключаемся', () {
      expect(
        shouldAutoConnect(
          autoconnect: true,
          session: _signedIn(),
          tunnelState: TunnelState.down,
        ),
        isTrue,
      );
    });

    test('туннель уже поднят — не вмешиваемся', () {
      expect(
        shouldAutoConnect(
          autoconnect: true,
          session: _signedIn(),
          tunnelState: TunnelState.up,
        ),
        isFalse,
      );
    });

    test('туннель в процессе подключения — не вмешиваемся', () {
      expect(
        shouldAutoConnect(
          autoconnect: true,
          session: _signedIn(),
          tunnelState: TunnelState.connecting,
        ),
        isFalse,
      );
    });
  });
}
