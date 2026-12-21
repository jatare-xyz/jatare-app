package xyz.jatare.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import xyz.jatare.app.tunnel.TunnelPlugin
import xyz.jatare.app.update.UpdatePlugin

/**
 * Точка входа приложения. Регистрирует плагины: туннель (доступ к нативному
 * AmneziaWG через MethodChannel/EventChannel) и установку обновлений (APK).
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(TunnelPlugin())
        flutterEngine.plugins.add(UpdatePlugin())
    }
}
