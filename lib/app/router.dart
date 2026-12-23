import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../screens/account_screen.dart';
import '../screens/consent_screen.dart';
import '../screens/home_screen.dart';
import '../screens/servers_screen.dart';
import '../screens/sign_in_screen.dart';
import '../screens/split_tunnel_screen.dart';
import '../state/analytics.dart';
import '../state/analytics_storage.dart';
import '../state/session.dart';
import '../theme/jatare_logo.dart';
import '../theme/jatare_theme.dart';

/// Роутер приложения. Экран входа показывается, пока нет сессии.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _AuthRefreshNotifier(ref);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/',
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      if (session.isLoading) return null;

      // Согласие на аналитику спрашиваем при первом запуске — до входа, чтобы
      // под согласие попала и аналитика экрана входа.
      final consent = ref.read(consentProvider);
      if (consent == ConsentStatus.unknown) {
        return state.matchedLocation == '/consent' ? null : '/consent';
      }
      if (state.matchedLocation == '/consent') {
        // Ответ дан — уводим с экрана согласия (дальше решает сессия).
        return ref.read(sessionProvider).value is SessionSignedIn ? '/' : '/sign-in';
      }

      final signedIn = session.value is SessionSignedIn;
      final atSignIn = state.matchedLocation == '/sign-in';

      if (!signedIn && !atSignIn) return '/sign-in';
      if (signedIn && atSignIn) return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/', builder: (context, state) => const HomeScreen()),
      GoRoute(
        path: '/consent',
        builder: (context, state) => const ConsentScreen(),
      ),
      GoRoute(
        path: '/sign-in',
        builder: (context, state) => const SignInScreen(),
      ),
      GoRoute(
        path: '/servers',
        builder: (context, state) => const ServersScreen(),
      ),
      GoRoute(
        path: '/account',
        builder: (context, state) => const AccountScreen(),
      ),
      GoRoute(
        path: '/split-tunnel',
        builder: (context, state) => const SplitTunnelScreen(),
      ),
    ],
  );
});

/// Перестраивает роутер при изменении сессии или согласия.
class _AuthRefreshNotifier extends ChangeNotifier {
  _AuthRefreshNotifier(Ref ref) {
    _sub = ref.listen(sessionProvider, (_, __) => notifyListeners());
    _consentSub = ref.listen(consentProvider, (_, __) => notifyListeners());
  }

  late final ProviderSubscription _sub;
  late final ProviderSubscription _consentSub;

  @override
  void dispose() {
    _sub.close();
    _consentSub.close();
    super.dispose();
  }
}

/// Корневой виджет: темы в стиле jatare.xyz, роутер, сплэш при старте.
class JatareApp extends ConsumerWidget {
  const JatareApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final session = ref.watch(sessionProvider);

    return MaterialApp.router(
      title: 'Jatare',
      debugShowCheckedModeBanner: false,
      theme: JatareThemeFactory.light(),
      darkTheme: JatareThemeFactory.dark(),
      themeMode: ThemeMode.system,
      routerConfig: router,
      builder: (context, child) {
        // Сплэш, пока проверяем сохранённый токен.
        if (session.isLoading) return const _Splash();
        return child ?? const SizedBox.shrink();
      },
    );
  }
}

/// Экран ожидания при старте.
class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: JatareLogo(markSize: 40)));
  }
}
