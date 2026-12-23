import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jatare_app/app/autostart.dart';
import 'package:jatare_app/state/autostart.dart';
import 'package:jatare_app/state/autostart_storage.dart';

/// Хранилище настроек в памяти (настоящее требует платформы).
class _FakeStorage extends LaunchSettingsStorage {
  _FakeStorage({this.autoconnect = false})
      : super(storage: const FlutterSecureStorage());

  bool autoconnect;

  @override
  Future<bool> readAutoconnect() async => autoconnect;

  @override
  Future<void> writeAutoconnect(bool enabled) async => autoconnect = enabled;
}

/// Менеджер автозапуска в памяти.
class _FakeAutostart implements AutostartManager {
  _FakeAutostart({this.enabled = false, this.apply = true});

  bool enabled;
  bool apply;

  @override
  bool get supported => true;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<bool> setEnabled(bool value) async {
    if (!apply) return false;
    enabled = value;
    return true;
  }
}

void main() {
  group('LaunchSettingsController', () {
    test('по умолчанию автозапуск и автоподключение выключены', () async {
      final container = ProviderContainer.test(
        overrides: [
          launchStorageProvider.overrideWithValue(_FakeStorage()),
          autostartManagerProvider.overrideWithValue(_FakeAutostart()),
        ],
      );

      final state = container.read(launchSettingsProvider);
      expect(state.autostart, isFalse);
      expect(state.autoconnect, isFalse);
    });

    test('восстанавливает состояние автозапуска и автоподключения', () async {
      final container = ProviderContainer.test(
        overrides: [
          launchStorageProvider
              .overrideWithValue(_FakeStorage(autoconnect: true)),
          autostartManagerProvider
              .overrideWithValue(_FakeAutostart(enabled: true)),
        ],
      );

      container.read(launchSettingsProvider);
      await container.pump();
      await Future<void>.delayed(Duration.zero);

      final state = container.read(launchSettingsProvider);
      expect(state.loading, isFalse);
      expect(state.autostart, isTrue);
      expect(state.autoconnect, isTrue);
    });

    test('setAutostart включает запись в системе', () async {
      final autostart = _FakeAutostart();
      final container = ProviderContainer.test(
        overrides: [
          launchStorageProvider.overrideWithValue(_FakeStorage()),
          autostartManagerProvider.overrideWithValue(autostart),
        ],
      );
      container.read(launchSettingsProvider);
      await container.pump();

      await container.read(launchSettingsProvider.notifier).setAutostart(true);

      expect(autostart.enabled, isTrue);
      expect(container.read(launchSettingsProvider).autostart, isTrue);
      expect(container.read(launchSettingsProvider).error, isNull);
    });

    test('setAutostart при сбое не меняет состояние и даёт ошибку', () async {
      final autostart = _FakeAutostart(apply: false);
      final container = ProviderContainer.test(
        overrides: [
          launchStorageProvider.overrideWithValue(_FakeStorage()),
          autostartManagerProvider.overrideWithValue(autostart),
        ],
      );
      container.read(launchSettingsProvider);
      await container.pump();

      await container.read(launchSettingsProvider.notifier).setAutostart(true);

      final state = container.read(launchSettingsProvider);
      expect(state.autostart, isFalse);
      expect(state.error, isNotNull);
    });

    test('setAutoconnect сохраняет настройку', () async {
      final storage = _FakeStorage();
      final container = ProviderContainer.test(
        overrides: [
          launchStorageProvider.overrideWithValue(storage),
          autostartManagerProvider.overrideWithValue(_FakeAutostart()),
        ],
      );
      container.read(launchSettingsProvider);
      await container.pump();

      await container
          .read(launchSettingsProvider.notifier)
          .setAutoconnect(true);

      expect(storage.autoconnect, isTrue);
      expect(container.read(launchSettingsProvider).autoconnect, isTrue);
    });
  });
}
