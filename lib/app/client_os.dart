import 'dart:io';

import 'package:flutter/foundation.dart';

/// Операционная система приложения — как её понимает API Jatare.
///
/// Совпадает со справочником ОС на бэкенде (`api/models.py`, `OS_CHOICES`).
/// Возвращает пустую строку на платформах без клиента Jatare: тогда ОС просто
/// не сообщаем.
String clientOs() {
  if (kIsWeb) return '';
  if (Platform.isAndroid) return 'android';
  if (Platform.isLinux) return 'linux';
  if (Platform.isIOS) return 'ios';
  if (Platform.isMacOS) return 'macos';
  if (Platform.isWindows) return 'windows';
  return '';
}
