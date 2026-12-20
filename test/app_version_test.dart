import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/app/app_version.dart';

void main() {
  group('AppVersion', () {
    test('без подстановки при сборке — версия разработки', () {
      // В тестах --dart-define не задаётся, поэтому поля пустые.
      expect(AppVersion.version, isEmpty);
      expect(AppVersion.label, 'Версия разработки');
    });
  });
}
