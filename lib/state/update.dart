import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analytics/analytics.dart';
import '../api/jatare_api.dart';
import '../api/models.dart';
import '../app/app_version.dart';
import '../app/client_os.dart';
import '../update/update_installer.dart';
import 'analytics.dart';
import 'update_storage.dart';

/// Состояние доступного обновления для плашки в интерфейсе.
class UpdateState {
  const UpdateState({
    this.release,
    this.currentVersion = '',
    this.dismissed = false,
    this.downloading = false,
    this.progress,
    this.downloadedPath,
    this.error,
  });

  /// Данные последнего релиза. `null` — ещё не проверяли.
  final AppRelease? release;

  /// Версия установленного приложения (для сравнения). Пусто у dev-сборки.
  final String currentVersion;

  /// Пользователь скрыл плашку для этой версии.
  final bool dismissed;

  /// Идёт скачивание файла.
  final bool downloading;

  /// Прогресс скачивания, 0…1. `null`, если размер неизвестен.
  final double? progress;

  /// Путь к скачанному файлу (Android/Windows). `null` — ещё не скачано.
  final String? downloadedPath;

  /// Текст ошибки последней попытки скачивания.
  final String? error;

  /// Есть ли более свежая версия, чем установленная.
  bool get hasUpdate {
    final latest = release?.version ?? '';
    if (latest.isEmpty) return false;
    return isNewerVersion(currentVersion, latest);
  }

  /// Показывать ли плашку: есть обновление и пользователь её не скрыл.
  bool get visible => hasUpdate && !dismissed;

  UpdateState copyWith({
    AppRelease? release,
    String? currentVersion,
    bool? dismissed,
    bool? downloading,
    double? progress,
    bool clearProgress = false,
    String? downloadedPath,
    String? error,
    bool clearError = false,
  }) =>
      UpdateState(
        release: release ?? this.release,
        currentVersion: currentVersion ?? this.currentVersion,
        dismissed: dismissed ?? this.dismissed,
        downloading: downloading ?? this.downloading,
        progress: clearProgress ? null : (progress ?? this.progress),
        downloadedPath: downloadedPath ?? this.downloadedPath,
        error: clearError ? null : (error ?? this.error),
      );
}

/// Версия установленного приложения — вынесена в провайдер, чтобы подменять
/// её в тестах (в `flutter test` `APP_VERSION` не задаётся).
final appVersionProvider = Provider<String>((ref) => AppVersion.version);

/// Хранилище «скрытых» версий обновления (между запусками).
final updateDismissStorageProvider =
    Provider<UpdateDismissStorage>((ref) => UpdateDismissStorage());

/// Проверяет обновления и управляет скачиванием/установкой.
class UpdateController extends Notifier<UpdateState> {
  @override
  UpdateState build() {
    final current = ref.read(appVersionProvider);
    unawaited(check());
    return UpdateState(currentVersion: current);
  }

  JatareApi get _api => ref.read(updateApiProvider);

  /// Запрашивает у бэкенда последний релиз и сравнивает версии.
  ///
  /// Best-effort: без сети или при сбое просто не показываем плашку.
  Future<void> check() async {
    try {
      final release = await _api.appRelease(os: clientOs());
      if (!release.hasRelease) return;
      final dismissedVersion =
          await ref.read(updateDismissStorageProvider).read();
      state = state.copyWith(
        release: release,
        // Плашку скрыли именно для этой версии — не показываем снова.
        dismissed: dismissedVersion == release.version,
      );
      // Плашка показывается (пользователь её ещё не скрыл) — фиксируем показ.
      if (state.visible) {
        ref.read(analyticsProvider).event(AnalyticsEventName.updateShown);
      }
    } catch (_) {
      // Проверка обновления не должна мешать работе приложения.
    }
  }

  /// Скачивает файл обновления. На Android/Windows — установочный файл,
  /// на Linux установщик вернёт ссылку на страницу скачивания.
  Future<void> download() async {
    final release = state.release;
    if (release == null || release.downloadUrl.isEmpty) return;
    if (state.downloading) return;

    state = state.copyWith(
      downloading: true,
      clearProgress: true,
      clearError: true,
      downloadedPath: '',
    );

    try {
      final installer = ref.read(updateInstallerProvider);
      final path = await installer.download(
        release.downloadUrl,
        onProgress: (value) => state = state.copyWith(progress: value),
      );
      state = state.copyWith(
        downloading: false,
        downloadedPath: path,
        clearProgress: true,
      );
      if (path != null) {
        await installer.install(path);
        // Версию в props не кладём: в белом списке полей её нет.
        ref.read(analyticsProvider).event(AnalyticsEventName.updateInstalled);
      }
    } catch (e) {
      state = state.copyWith(
        downloading: false,
        clearProgress: true,
        error: _humanError(e),
      );
    }
  }

  /// Открывает страницу скачивания (Linux и запасной вариант).
  Future<void> openDownloadPage() async {
    final release = state.release;
    final url = (release?.downloadUrl.isNotEmpty ?? false)
        ? release!.downloadUrl
        : (release?.pageUrl ?? '');
    if (url.isEmpty) return;
    await ref.read(updateInstallerProvider).openUrl(downloadPageUrl(url));
  }

  /// Скрывает плашку для текущей предложенной версии.
  ///
  /// Версия запоминается: при следующем запуске, пока предлагается та же
  /// версия, плашка не появится. Выйдет новая — покажется снова.
  Future<void> dismiss() async {
    final version = state.release?.version ?? '';
    state = state.copyWith(dismissed: true);
    if (version.isNotEmpty) {
      await ref.read(updateDismissStorageProvider).write(version);
    }
  }

  String _humanError(Object e) {
    final text = e.toString();
    if (text.contains('SocketException') || text.contains('ClientException')) {
      return 'Нет связи. Проверьте интернет и попробуйте снова.';
    }
    // Ошибки нативного установщика (Android) — это не сбой скачивания: файл
    // уже загружен, не хватило разрешения или система не нашла его. Раньше все
    // такие случаи сваливались в «не удалось скачать», что путало пользователя.
    if (text.contains('no_permission')) {
      return 'Разрешите установку из этого источника и нажмите снова.';
    }
    if (text.contains('missing_file')) {
      return 'Файл обновления не найден. Скачайте заново.';
    }
    if (text.contains('install_failed')) {
      return 'Не удалось запустить установку. Попробуйте позже.';
    }
    return 'Не удалось скачать обновление. Попробуйте позже.';
  }
}

/// API-клиент для проверки обновлений. Публичный эндпоинт — токен не нужен,
/// поэтому не зависим от сессии: проверяем и на экране входа.
final updateApiProvider = Provider<JatareApi>((ref) => JatareApi());

/// Инсталлятор/загрузчик для текущей платформы (подменяется в тестах).
final updateInstallerProvider = Provider<UpdateInstaller>(
  (ref) => UpdateInstaller.forPlatform(),
);

/// Провайдер состояния обновления.
final updateProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);

/// Проверка обновлений доступна только на поддерживаемых платформах.
bool get updateSupported {
  if (kIsWeb) return false;
  return defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux ||
      defaultTargetPlatform == TargetPlatform.macOS;
}

/// Дополняет адрес страницы скачивания якорем на раздел нужной ОС.
///
/// Бэкенд уже отдаёт ссылку с якорем (`/download/#linux`), но при старом
/// бэкенде или запасном `page_url` приходит общая `/download/` — тогда клиент
/// сам подставляет раздел, чтобы пользователь попал сразу на свой блок, а не
/// на верх страницы. Ссылки на файлы (APK/MSI) и адреса с якорем не трогаем.
String downloadPageUrl(String url, {TargetPlatform? platform}) {
  final target = platform ?? defaultTargetPlatform;
  final anchor = switch (target) {
    TargetPlatform.android => 'android',
    TargetPlatform.windows => 'windows',
    TargetPlatform.linux => 'linux',
    TargetPlatform.macOS => 'macos',
    _ => '',
  };
  if (anchor.isEmpty) return url;
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  // Дополняем только страницу скачивания на сайте и только если якоря ещё нет.
  if (!uri.path.endsWith('/download/') || uri.fragment.isNotEmpty) return url;
  return uri.replace(fragment: anchor).toString();
}
