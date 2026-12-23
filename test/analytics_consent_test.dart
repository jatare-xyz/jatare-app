import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:jatare_app/analytics/analytics.dart';
import 'package:jatare_app/state/analytics.dart';
import 'package:jatare_app/state/analytics_storage.dart';

/// Хранилище согласия в памяти: настоящее `flutter_secure_storage` требует
/// платформы.
class _FakeConsentStorage extends AnalyticsConsentStorage {
  _FakeConsentStorage([this.stored = ConsentStatus.unknown])
      : super(storage: const FlutterSecureStorage());

  ConsentStatus stored;

  @override
  Future<ConsentStatus> read() async => stored;

  @override
  Future<void> write(ConsentStatus status) async => stored = status;
}

void main() {
  group('ConsentController', () {
    test('по умолчанию — unknown', () async {
      final storage = _FakeConsentStorage();
      final container = ProviderContainer.test(
        overrides: [
          analyticsConsentStorageProvider.overrideWithValue(storage),
        ],
      );

      expect(container.read(consentProvider), ConsentStatus.unknown);
    });

    test('grant сохраняет согласие', () async {
      final storage = _FakeConsentStorage();
      final container = ProviderContainer.test(
        overrides: [
          analyticsConsentStorageProvider.overrideWithValue(storage),
        ],
      );

      await container.read(consentProvider.notifier).grant();

      expect(container.read(consentProvider), ConsentStatus.granted);
      expect(storage.stored, ConsentStatus.granted);
    });

    test('deny сохраняет отказ', () async {
      final storage = _FakeConsentStorage();
      final container = ProviderContainer.test(
        overrides: [
          analyticsConsentStorageProvider.overrideWithValue(storage),
        ],
      );

      await container.read(consentProvider.notifier).deny();

      expect(container.read(consentProvider), ConsentStatus.denied);
      expect(storage.stored, ConsentStatus.denied);
    });

    test('восстанавливает сохранённое согласие при старте', () async {
      final storage = _FakeConsentStorage(ConsentStatus.granted);
      final container = ProviderContainer.test(
        overrides: [
          analyticsConsentStorageProvider.overrideWithValue(storage),
        ],
      );

      container.read(consentProvider);
      await container.pump();
      await Future<void>.delayed(Duration.zero);

      expect(container.read(consentProvider), ConsentStatus.granted);
    });
  });

  group('analyticsProvider', () {
    test('до согласия — no-op (ничего не уходит)', () async {
      final storage = _FakeConsentStorage(ConsentStatus.denied);
      final container = ProviderContainer.test(
        overrides: [
          analyticsConsentStorageProvider.overrideWithValue(storage),
        ],
      );

      final analytics = container.read(analyticsProvider);
      expect(analytics, isA<NoopAnalytics>());
    });

    test('после согласия — телеметрия', () async {
      final storage = _FakeConsentStorage(ConsentStatus.granted);
      final container = ProviderContainer.test(
        overrides: [
          analyticsConsentStorageProvider.overrideWithValue(storage),
        ],
      );

      container.read(consentProvider);
      await container.pump();
      await Future<void>.delayed(Duration.zero);

      expect(container.read(analyticsProvider), isA<TelemetryAnalytics>());
    });
  });
}
