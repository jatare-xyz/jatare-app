import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jatare_app/api/jatare_api.dart';
import 'package:jatare_app/api/models.dart';
import 'package:jatare_app/state/update.dart';
import 'package:jatare_app/state/update_storage.dart';
import 'package:jatare_app/update/update_installer.dart';

/// API-заглушка: отдаёт заранее заданный релиз без сети.
class _FakeApi extends JatareApi {
  _FakeApi(this._release);

  final AppRelease _release;
  final List<String> requestedOs = [];

  @override
  Future<AppRelease> appRelease({String? os}) async {
    if (os != null) requestedOs.add(os);
    return _release;
  }
}

/// Инсталлятор-заглушка: фиксирует вызовы, ничего не скачивает.
class _FakeInstaller implements UpdateInstaller {
  final List<String> opened = [];
  final List<String> installed = [];
  String? downloadPath = '/tmp/jatare-update.apk';

  /// Если задано — `download`/`install` бросают это исключение.
  Object? downloadError;
  Object? installError;

  @override
  Future<String?> download(String url, {void Function(double?)? onProgress}) async {
    if (downloadError != null) throw downloadError!;
    onProgress?.call(0.5);
    onProgress?.call(1.0);
    return downloadPath;
  }

  @override
  Future<void> install(String path) async {
    if (installError != null) throw installError!;
    installed.add(path);
  }

  @override
  Future<void> openUrl(String url) async => opened.add(url);
}

/// Хранилище скрытых версий в памяти.
class _FakeDismissStorage extends UpdateDismissStorage {
  _FakeDismissStorage() : super();

  String? stored;

  @override
  Future<String?> read() async => stored;

  @override
  Future<void> write(String version) async => stored = version;
}

ProviderContainer _container(
  AppRelease release,
  _FakeInstaller installer, {
  _FakeDismissStorage? dismissStorage,
}) {
  return ProviderContainer.test(
    overrides: [
      updateApiProvider.overrideWithValue(_FakeApi(release)),
      updateInstallerProvider.overrideWithValue(installer),
      updateDismissStorageProvider
          .overrideWithValue(dismissStorage ?? _FakeDismissStorage()),
      // В тестах APP_VERSION не задаётся — подставляем «установленную» версию.
      appVersionProvider.overrideWithValue('0.5.2'),
    ],
  );
}

const _newerRelease = AppRelease(
  version: '99.0.0',
  releaseUrl: 'https://github.com/jatare-xyz/jatare-app/releases/tag/v99.0.0',
  downloadUrl: 'https://example.test/jatare.apk',
  pageUrl: 'https://jatare.xyz/download/',
);

void main() {
  /// Даёт пройти асинхронной проверке релиза (несколько микротасок).
  Future<void> settle(ProviderContainer container) async {
    for (var i = 0; i < 5; i++) {
      await container.pump();
      await Future<void>.delayed(Duration.zero);
    }
  }

  group('downloadPageUrl', () {
    test('подставляет якорь раздела по платформе', () {
      expect(downloadPageUrl('https://jatare.xyz/download/',
              platform: TargetPlatform.linux),
          'https://jatare.xyz/download/#linux');
      expect(downloadPageUrl('https://jatare.xyz/download/',
              platform: TargetPlatform.windows),
          'https://jatare.xyz/download/#windows');
      expect(downloadPageUrl('https://jatare.xyz/download/',
              platform: TargetPlatform.android),
          'https://jatare.xyz/download/#android');
    });

    test('не трогает ссылку на файл', () {
      const apk = 'https://github.com/jatare-xyz/jatare-app/releases/download/'
          'v9.9.9/jatare-9.9.9-7-android.apk';
      expect(downloadPageUrl(apk, platform: TargetPlatform.android), apk);
    });

    test('не дублирует уже заданный якорь', () {
      const url = 'https://jatare.xyz/download/#linux';
      expect(downloadPageUrl(url, platform: TargetPlatform.linux), url);
    });

    test('неизвестная платформа — ссылка как есть', () {
      const url = 'https://jatare.xyz/download/';
      expect(downloadPageUrl(url, platform: TargetPlatform.iOS), url);
    });
  });

  group('UpdateState', () {
    test('нет обновления — плашка скрыта', () {
      const state = UpdateState(
        release: AppRelease(version: '0.0.1'),
        currentVersion: '0.5.2',
      );
      expect(state.hasUpdate, isFalse);
      expect(state.visible, isFalse);
    });

    test('скрытая плашка не видна', () {
      const state = UpdateState(
        release: _newerRelease,
        currentVersion: '0.5.2',
        dismissed: true,
      );
      expect(state.hasUpdate, isTrue);
      expect(state.visible, isFalse);
    });
  });

  group('UpdateController', () {
    test('загружает релиз при старте и показывает плашку', () async {
      final container = _container(_newerRelease, _FakeInstaller());
      container.read(updateProvider);
      await settle(container);

      final state = container.read(updateProvider);
      expect(state.release?.version, '99.0.0');
      expect(state.visible, isTrue);
    });

    test('dismiss скрывает плашку и запоминает версию', () async {
      final storage = _FakeDismissStorage();
      final container = _container(_newerRelease, _FakeInstaller(),
          dismissStorage: storage);
      container.read(updateProvider);
      await settle(container);

      await container.read(updateProvider.notifier).dismiss();
      expect(container.read(updateProvider).visible, isFalse);
      expect(storage.stored, '99.0.0');
    });

    test('скрытая версия не показывается при следующем запуске', () async {
      final storage = _FakeDismissStorage()..stored = '99.0.0';
      final container = _container(_newerRelease, _FakeInstaller(),
          dismissStorage: storage);
      container.read(updateProvider);
      await settle(container);

      expect(container.read(updateProvider).visible, isFalse);
    });

    test('download скачивает и запускает установку', () async {
      final installer = _FakeInstaller();
      final container = _container(_newerRelease, installer);
      container.read(updateProvider);
      await settle(container);

      await container.read(updateProvider.notifier).download();

      expect(installer.installed, ['/tmp/jatare-update.apk']);
      final state = container.read(updateProvider);
      expect(state.downloading, isFalse);
      expect(state.downloadedPath, '/tmp/jatare-update.apk');
      expect(state.error, isNull);
    });

    test('openDownloadPage открывает ссылку скачивания', () async {
      final installer = _FakeInstaller();
      final container = _container(_newerRelease, installer);
      container.read(updateProvider);
      await settle(container);

      await container.read(updateProvider.notifier).openDownloadPage();
      // Ссылка на файл (APK/MSI) открывается как есть, без якоря.
      expect(installer.opened, ['https://example.test/jatare.apk']);
    });

    test('openDownloadPage дополняет общую страницу якорем раздела', () async {
      const release = AppRelease(
        version: '99.0.0',
        downloadUrl: 'https://jatare.xyz/download/',
      );
      final installer = _FakeInstaller();
      final container = _container(release, installer);
      container.read(updateProvider);
      await settle(container);

      await container.read(updateProvider.notifier).openDownloadPage();
      // В тестах платформа — та, на которой запущен прогон, поэтому сверяем
      // только то, что якорь появился и путь — страница скачивания.
      expect(installer.opened.single, startsWith('https://jatare.xyz/download/#'));
    });

    test('пустой релиз — плашка не показывается', () async {
      final container = _container(const AppRelease(), _FakeInstaller());
      container.read(updateProvider);
      await settle(container);

      expect(container.read(updateProvider).visible, isFalse);
    });

    test('сбой скачивания — понятный текст про связь', () async {
      final installer = _FakeInstaller()
        ..downloadError = Exception('SocketException: failed host lookup');
      final container = _container(_newerRelease, installer);
      container.read(updateProvider);
      await settle(container);

      await container.read(updateProvider.notifier).download();

      expect(container.read(updateProvider).error,
          'Нет связи. Проверьте интернет и попробуйте снова.');
    });

    test('нет разрешения на установку — подсказка, а не «скачать»', () async {
      // Нативный плагин вернул PlatformException(code: 'no_permission').
      final installer = _FakeInstaller()
        ..installError = _platformException('no_permission');
      final container = _container(_newerRelease, installer);
      container.read(updateProvider);
      await settle(container);

      await container.read(updateProvider.notifier).download();

      expect(container.read(updateProvider).error,
          'Разрешите установку из этого источника и нажмите снова.');
    });

    test('файл установки пропал — просим скачать заново', () async {
      final installer = _FakeInstaller()
        ..installError = _platformException('missing_file');
      final container = _container(_newerRelease, installer);
      container.read(updateProvider);
      await settle(container);

      await container.read(updateProvider.notifier).download();

      expect(container.read(updateProvider).error,
          'Файл обновления не найден. Скачайте заново.');
    });
  });
}

/// Исключение, похожее на нативный `PlatformException` с заданным кодом.
Object _platformException(String code) => Exception('PlatformException($code, ...)');
