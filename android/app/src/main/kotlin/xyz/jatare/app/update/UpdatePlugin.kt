/*
 * Jatare: установка скачанного обновления (APK).
 *
 * MethodChannel `xyz.jatare.app/updater`: приложение скачивает APK во временный
 * каталог и просит систему установить его. На Android 7+ установщику нельзя
 * отдавать `file://` (FileUriExposedException) — отдаём `content://` через
 * FileProvider. На Android 8+ для установки нужно разрешение пользователя
 * «Устанавливать неизвестные приложения»: если его нет, открываем системный
 * экран настроек.
 */
package xyz.jatare.app.update

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Плагин установки APK: регистрируется из MainActivity. */
class UpdatePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private lateinit var context: Context
    private lateinit var channel: MethodChannel

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "installApk" -> installApk(call.argument<String>("path"), result)
            "canInstall" -> result.success(canRequestPackageInstalls())
            else -> result.notImplemented()
        }
    }

    /**
     * Установка APK. Если разрешение на установку не выдано — открываем
     * настройки и сообщаем об ошибке, чтобы UI объяснил пользователю.
     */
    private fun installApk(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrEmpty()) {
            result.error("bad_path", "Не указан путь к файлу обновления", null)
            return
        }
        val file = File(path)
        if (!file.exists()) {
            result.error("missing_file", "Файл обновления не найден", null)
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !canRequestPackageInstalls()) {
            openInstallSettings()
            result.error(
                "no_permission",
                "Разрешите установку из этого источника и попробуйте снова",
                null,
            )
            return
        }

        try {
            val uri = FileProvider.getUriForFile(
                context,
                "${context.packageName}.fileprovider",
                file,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            result.success(null)
        } catch (e: Exception) {
            result.error("install_failed", e.message, null)
        }
    }

    private fun canRequestPackageInstalls(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return context.packageManager.canRequestPackageInstalls()
    }

    private fun openInstallSettings() {
        try {
            val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                data = Uri.parse("package:${context.packageName}")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
        } catch (_: Exception) {
            // Экран настроек недоступен — обойдёмся сообщением об ошибке.
        }
    }

    companion object {
        const val CHANNEL = "xyz.jatare.app/updater"
    }
}
