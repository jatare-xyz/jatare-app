import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/app/app_version.dart';

void main() {
  group('AppVersion', () {
    test('без подстановки при сборке — версия разработки', () {
      // В тестах --dart-define не задаётся, поэтому поля пустые.
      expect(AppVersion.version, isEmpty);
      expect(AppVersion.label, 'Версия разработки');
      expect(AppVersion.isKnown, isFalse);
    });
  });

  group('compareVersions', () {
    test('равные версии', () {
      expect(compareVersions('0.5.2', '0.5.2'), 0);
      expect(compareVersions('1.0.0', '1.0.0'), 0);
    });

    test('сравнивает по сегментам', () {
      expect(compareVersions('0.5.3', '0.5.2'), 1);
      expect(compareVersions('0.5.2', '0.5.3'), -1);
      expect(compareVersions('0.6.0', '0.5.9'), 1);
      expect(compareVersions('1.0.0', '0.9.9'), 1);
    });

    test('разная длина — недостающие сегменты нули', () {
      expect(compareVersions('1.0', '1.0.0'), 0);
      expect(compareVersions('1.0.1', '1.0'), 1);
      expect(compareVersions('1', '1.0.0'), 0);
    });

    test('многозначные сегменты (не строково)', () {
      expect(compareVersions('0.10.0', '0.9.0'), 1);
      expect(compareVersions('0.5.10', '0.5.9'), 1);
    });

    test('терпимость к хвостам и пробелам', () {
      expect(compareVersions(' 0.5.2 ', '0.5.2'), 0);
      expect(compareVersions('0.5.2-beta', '0.5.2'), 0);
      expect(compareVersions('0.5.3-rc1', '0.5.2'), 1);
    });

    test('пустая версия — 0.0.0', () {
      expect(compareVersions('', '0.0.0'), 0);
      expect(compareVersions('0.0.1', ''), 1);
    });
  });

  group('isNewerVersion', () {
    test('новая версия новее установленной', () {
      expect(isNewerVersion('0.5.2', '0.5.3'), isTrue);
      expect(isNewerVersion('0.5.2', '0.6.0'), isTrue);
    });

    test('та же или старее — не новее', () {
      expect(isNewerVersion('0.5.2', '0.5.2'), isFalse);
      expect(isNewerVersion('0.5.3', '0.5.2'), isFalse);
    });

    test('пустая версия приложения не считается старее', () {
      // У dev-сборки версии нет — сравнивать нечего, обновление не предлагаем.
      expect(isNewerVersion('', '0.5.3'), isFalse);
    });
  });
}
