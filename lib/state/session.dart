import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/jatare_api.dart';
import '../api/models.dart';
import '../app/client_os.dart';
import 'token_storage.dart';
import 'tunnel.dart';

/// Хранилище токена устройства.
final tokenStorageProvider = Provider<TokenStorage>((ref) => TokenStorage());

/// Текущая сессия: API-клиент, профиль и состояние входа.
sealed class Session {
  const Session();
}

/// Идёт проверка сохранённого токена при старте.
class SessionLoading extends Session {
  const SessionLoading();
}

/// Не авторизован — нужен вход через Telegram.
class SessionSignedOut extends Session {
  const SessionSignedOut();
}

/// Авторизован: есть рабочий токен и профиль.
class SessionSignedIn extends Session {
  const SessionSignedIn({required this.api, required this.customer});

  final JatareApi api;
  final Customer customer;
}

/// Управляет сессией: восстановление токена, вход, выход.
class SessionController extends AsyncNotifier<Session> {
  @override
  Future<Session> build() async {
    final storage = ref.read(tokenStorageProvider);
    final token = await storage.read();
    if (token == null || token.isEmpty) {
      return const SessionSignedOut();
    }
    final api = JatareApi()..token = token;
    try {
      final customer = await api.me();
      await _reportDevice(api);
      return SessionSignedIn(api: api, customer: customer);
    } on ApiException catch (e) {
      // Токен протух/отозван — чистим и просим войти заново. Сетевые сбои
      // не считаем разлогином: оставляем токен, покажем экран входа.
      if (e.statusCode == 401 || e.statusCode == 403) {
        await storage.clear();
        return const SessionSignedOut();
      }
      rethrow;
    }
  }

  /// Сохраняет токен после успешного входа и загружает профиль.
  Future<void> signIn(String token) async {
    state = const AsyncValue.loading();
    final storage = ref.read(tokenStorageProvider);
    await storage.write(token);
    final api = JatareApi()..token = token;
    try {
      final customer = await api.me();
      await _reportDevice(api);
      state = AsyncValue.data(SessionSignedIn(api: api, customer: customer));
    } catch (e, st) {
      await storage.clear();
      state = AsyncValue.error(e, st);
    }
  }

  /// Сообщает серверу ОС этого устройства. Best-effort: сбой не мешает входу.
  Future<void> _reportDevice(JatareApi api) async {
    final os = clientOs();
    if (os.isEmpty) return;
    try {
      await api.reportDevice(os);
    } on ApiException {
      // ОС — вспомогательные данные; вход из-за неё не отменяем.
    }
  }

  /// Отзывает токен на сервере и локально.
  ///
  /// Перед выходом опускаем туннель: ключ отзывается, и оставлять поднятое
  /// соединение с недействительным ключом нельзя — иначе устройство остаётся
  /// под VPN уже без доступа.
  Future<void> signOut() async {
    try {
      await ref.read(tunnelControllerProvider.notifier).disconnect();
    } catch (_) {
      // Нативная сторона недоступна — всё равно выходим.
    }

    final current = state.value;
    if (current is SessionSignedIn) {
      try {
        await current.api.logout();
      } on ApiException {
        // Даже если сервер недоступен, локально выходим.
      }
    }
    await ref.read(tokenStorageProvider).clear();
    state = const AsyncValue.data(SessionSignedOut());
  }

  /// Перечитывает профиль (после активации подписки и т. п.).
  Future<void> refreshProfile() async {
    final current = state.value;
    if (current is! SessionSignedIn) return;
    try {
      final customer = await current.api.me();
      state = AsyncValue.data(
        SessionSignedIn(api: current.api, customer: customer),
      );
    } on ApiException {
      // Оставляем прежние данные, если сеть подвела.
    }
  }
}

/// Провайдер сессии.
final sessionProvider =
    AsyncNotifierProvider<SessionController, Session>(SessionController.new);

/// Удобный доступ к API-клиенту авторизованной сессии.
final apiProvider = Provider<JatareApi?>((ref) {
  final session = ref.watch(sessionProvider).value;
  return session is SessionSignedIn ? session.api : null;
});
