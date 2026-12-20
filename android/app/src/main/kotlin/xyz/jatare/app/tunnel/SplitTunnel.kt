/*
 * Jatare: раздельное туннелирование (split tunneling).
 *
 * Android умеет направлять через VPN только часть приложений:
 *  - `addAllowedApplication` — через VPN идут ТОЛЬКО перечисленные приложения
 *    (включающий список);
 *  - `addDisallowedApplication` — перечисленные приложения идут МИМО VPN
 *    (исключающий список).
 *
 * Смешивать оба вызова в одном `VpnService.Builder` нельзя (система бросит
 * `UnsupportedOperationException`), поэтому режим строго один из трёх:
 * выключено / включающий / исключающий.
 *
 * Настройка хранится в `SharedPreferences` и применяется в момент подключения
 * (вызовы builder'а допустимы только до `establish()`), поэтому смена списка
 * при активном туннеле вступает в силу после переподключения.
 */
package xyz.jatare.app.tunnel

import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.VpnService
import android.util.Log
import java.io.ByteArrayOutputStream
import java.text.Collator
import java.util.Locale

/** Режим раздельного туннелирования. */
enum class SplitMode(val wire: String) {
    OFF("off"),
    INCLUDE("include"),
    EXCLUDE("exclude");

    companion object {
        fun fromWire(value: String?): SplitMode =
            entries.firstOrNull { it.wire == value } ?: OFF
    }
}

/**
 * Настройки и применение раздельного туннелирования.
 *
 * Логика выбора вынесена в чистую функцию [effectivePackages] — её поведение
 * повторяет Dart-сторона (см. `lib/tunnel/split_tunnel.dart`), чтобы UI мог
 * предупредить пользователя о тех же граничных случаях.
 */
object SplitTunnel {

    private const val TAG = "Jatare/SplitTunnel"
    private const val PREFS = "jatare_split_tunnel"
    private const val KEY_MODE = "mode"
    private const val KEY_PACKAGES = "packages"

    /** Текущий режим из настроек. */
    fun loadMode(context: Context): SplitMode =
        SplitMode.fromWire(prefs(context).getString(KEY_MODE, SplitMode.OFF.wire))

    /** Текущий набор пакетов из настроек. */
    fun loadPackages(context: Context): Set<String> =
        prefs(context).getStringSet(KEY_PACKAGES, emptySet())?.toSet() ?: emptySet()

    /** Настройки одним словарём (для MethodChannel). */
    fun getConfig(context: Context): Map<String, Any> = mapOf(
        "mode" to loadMode(context).wire,
        "packages" to loadPackages(context).toList(),
    )

    /** Сохраняет настройки (приходят из UI). */
    fun setConfig(context: Context, mode: String?, packages: List<String>?) {
        prefs(context).edit()
            .putString(KEY_MODE, SplitMode.fromWire(mode).wire)
            .putStringSet(KEY_PACKAGES, packages?.toSet() ?: emptySet())
            .apply()
    }

    /**
     * Набор пакетов, которые реально попадут в маршрутизацию.
     *
     * Во включающем режиме само приложение исключаем (его трафик и так не должен
     * идти в собственный туннель). Пустой включающий список означал бы «VPN для
     * всех» — такой случай намеренно отсекаем на уровне [apply].
     */
    fun effectivePackages(
        mode: SplitMode,
        packages: Set<String>,
        selfPackage: String,
    ): Set<String> = when (mode) {
        SplitMode.OFF -> emptySet()
        SplitMode.INCLUDE -> packages - selfPackage
        SplitMode.EXCLUDE -> packages
    }

    /**
     * Применяет настройку к builder'у VPN. Вызывать строго до `establish()`.
     *
     * Неизвестные пакеты (приложение удалили) молча пропускаем: система бросила
     * бы `NameNotFoundException`, из-за которого туннель не поднялся бы вообще.
     */
    fun apply(context: Context, builder: VpnService.Builder) {
        val mode = loadMode(context)
        if (mode == SplitMode.OFF) return

        val self = context.packageName
        val effective = effectivePackages(mode, loadPackages(context), self)

        // Пустой включающий список — не «VPN для всех», а «ничего не выбрано»:
        // в этом режиме ничего не применяем.
        if (mode == SplitMode.INCLUDE && effective.isEmpty()) return

        for (pkg in effective) {
            try {
                if (mode == SplitMode.INCLUDE) {
                    builder.addAllowedApplication(pkg)
                } else {
                    builder.addDisallowedApplication(pkg)
                }
            } catch (e: PackageManager.NameNotFoundException) {
                Log.w(TAG, "Пакет недоступен, пропускаю: $pkg")
            } catch (e: Exception) {
                Log.w(TAG, "Не удалось применить маршрут для $pkg", e)
            }
        }

        // В исключающем режиме всегда выводим из туннеля самих себя.
        if (mode == SplitMode.EXCLUDE) {
            try {
                builder.addDisallowedApplication(self)
            } catch (e: Exception) {
                Log.w(TAG, "Не удалось исключить собственный пакет", e)
            }
        }
    }

    /** Список приложений с иконкой в лончере (без нашего пакета). */
    fun listApps(context: Context): List<Map<String, Any>> {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val resolved = try {
            pm.queryIntentActivities(intent, 0)
        } catch (e: Exception) {
            Log.w(TAG, "Не удалось получить список приложений", e)
            return emptyList()
        }

        val self = context.packageName
        val seen = HashSet<String>()
        val apps = ArrayList<Map<String, Any>>()

        for (info in resolved) {
            val activityInfo = info.activityInfo ?: continue
            val pkg = activityInfo.packageName ?: continue
            if (pkg == self || !seen.add(pkg)) continue

            val appInfo = activityInfo.applicationInfo ?: continue
            val isSystem = (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            val label = try {
                info.loadLabel(pm).toString()
            } catch (_: Exception) {
                pkg
            }

            apps.add(
                mapOf(
                    "package" to pkg,
                    "label" to label.ifBlank { pkg },
                    "isSystem" to isSystem,
                )
            )
        }

        val collator = Collator.getInstance(Locale.getDefault())
        apps.sortWith(compareBy(collator) { it["label"] as String })
        return apps
    }

    /** Иконка приложения как PNG-байты (или `null`, если недоступна). */
    fun getAppIcon(context: Context, packageName: String): ByteArray? {
        if (packageName.isEmpty()) return null
        return try {
            val pm = context.packageManager
            val drawable = pm.getApplicationIcon(packageName)
            val size = (context.resources.displayMetrics.density * 44)
                .toInt()
                .coerceIn(88, 176)
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(canvas)
            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
            bitmap.recycle()
            out.toByteArray()
        } catch (e: Exception) {
            Log.w(TAG, "Не удалось получить иконку: $packageName", e)
            null
        }
    }

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
}
