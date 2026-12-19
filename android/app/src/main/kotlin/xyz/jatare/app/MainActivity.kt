package xyz.jatare.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import xyz.jatare.app.tunnel.TunnelPlugin

/**
 * Точка входа приложения. Регистрирует плагин туннеля — он даёт Flutter
 * доступ к нативному AmneziaWG через MethodChannel/EventChannel.
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(TunnelPlugin())
    }
}
