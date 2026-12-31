/// Скачивание и установка обновления.
///
/// Поведение зависит от платформы:
///  * Android — скачиваем APK во временный каталог и просим систему установить
///    его (`ACTION_VIEW` с `application/vnd.android.package-archive` через
///    нативный плагин);
///  * Windows — скачиваем MSI и запускаем его (`msiexec /i`), установщик сам
///    обновит приложение;
///  * Linux/macOS — единого файла нет: открываем страницу скачивания в браузере,
///    пользователь сам выбирает формат и способ установки.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// Скачивает файл обновления и запускает установку.
abstract class UpdateInstaller {
  /// Скачивает [url] во временный файл. Возвращает путь к файлу или `null`,
  /// если для этой платформы скачивание не нужно (Linux).
  ///
  /// [onProgress] вызывается по мере загрузки (0…1); `null` — размер неизвестен.
  Future<String?> download(String url, {void Function(double?)? onProgress});

  /// Устанавливает скачанный файл (Android/Windows). На Linux — no-op.
  Future<void> install(String path);

  /// Открывает ссылку во внешнем обработчике (браузере).
  Future<void> openUrl(String url);

  /// Инсталлятор для текущей платформы.
  static UpdateInstaller forPlatform() => HttpUpdateInstaller();
}

/// Платформенная реализация по умолчанию.
class HttpUpdateInstaller implements UpdateInstaller {
  HttpUpdateInstaller({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  final http.Client _http;

  /// Канал к нативному плагину установки APK (Android).
  static const MethodChannel _channel =
      MethodChannel('xyz.jatare.app/updater');

  @override
  Future<String?> download(
    String url, {
    void Function(double?)? onProgress,
  }) async {
    // Linux/macOS: файл не качаем — открываем страницу скачивания (см.
    // `install`).
    if (Platform.isLinux || Platform.isMacOS) {
      return null;
    }

    final uri = Uri.tryParse(url);
    if (uri == null) throw const FormatException('Некорректная ссылка');

    final request = http.Request('GET', uri);
    final response = await _http.send(request);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('Сервер вернул ${response.statusCode}');
    }

    final total = response.contentLength;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${_fileName(uri)}');
    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (onProgress != null) {
          onProgress(total != null && total > 0 ? received / total : null);
        }
      }
    } finally {
      await sink.close();
    }
    return file.path;
  }

  @override
  Future<void> install(String path) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('installApk', {'path': path});
      return;
    }
    if (Platform.isWindows) {
      // MSI нельзя запустить напрямую (это не .exe) — передаём установщику.
      await Process.start('msiexec', ['/i', path], mode: ProcessStartMode.detached);
      return;
    }
    // Linux: скачивания нет, `download` вернул null и `install` не вызывается.
  }

  @override
  Future<void> openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// Имя файла из ссылки; иначе — запасное по платформе.
  String _fileName(Uri uri) {
    final last = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
    if (last.isNotEmpty) return last;
    if (Platform.isWindows) return 'jatare-update.msi';
    return 'jatare-update.apk';
  }
}
