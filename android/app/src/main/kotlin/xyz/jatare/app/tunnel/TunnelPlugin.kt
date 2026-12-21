/*
 * Jatare: мост Flutter ↔ нативный туннель.
 *
 * MethodChannel `xyz.jatare.app/tunnel` — команды (разрешение, подключение,
 * отключение, статистика). EventChannel `xyz.jatare.app/tunnel/events` —
 * поток состояния туннеля для UI.
 */
package xyz.jatare.app.tunnel

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/** Плагин туннеля: регистрируется из MainActivity. */
class TunnelPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    ActivityAware,
    PluginRegistry.ActivityResultListener {

    private lateinit var context: Context
    private lateinit var methodChannel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var eventSink: EventChannel.EventSink? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    /** Фоновый поток для подключения: главный поток ждать создания сервиса не может. */
    private val connectExecutor =
        java.util.concurrent.Executors.newSingleThreadExecutor()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL)
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL)
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)

        TunnelManager.setListener { state, error ->
            mainHandler.post {
                eventSink?.success(state.wire)
                if (error != null) eventSink?.error("tunnel", error, null)
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        TunnelManager.setListener(null)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        connectExecutor.shutdown()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivity() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestPermission" -> requestPermission(result)
            "connect" -> connect(call, result)
            "disconnect" -> {
                TunnelManager.disconnect()
                result.success(null)
            }
            "getState" -> result.success(TunnelManager.state.wire)
            "getSessionName" -> result.success(TunnelManager.sessionName)
            "getTunnelAddress" -> result.success(TunnelManager.tunnelAddress)
            "getStats" -> result.success(statsMap())
            "getVpnStatus" -> result.success(vpnStatus())
            "listApps" -> result.success(SplitTunnel.listApps(context))
            "getAppIcon" -> result.success(
                SplitTunnel.getAppIcon(context, call.argument<String>("package").orEmpty()),
            )
            "getSplitTunnel" -> result.success(SplitTunnel.getConfig(context))
            "setSplitTunnel" -> {
                SplitTunnel.setConfig(
                    context,
                    call.argument<String>("mode"),
                    call.argument<List<String>>("packages"),
                )
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Состояние соседних VPN в системе.
     *
     * Отдаём два признака:
     *  - `otherVpnActive` — прямо сейчас поднят VPN-интерфейс другого
     *    приложения. Так проявляется чужой VPN, в том числе включённый в
     *    режиме «Always-on» (система держит его интерфейс постоянно);
     *  - `alwaysOnOtherApp` — в настройках системы выбран постоянный VPN
     *    (Always-on), и это не наше приложение. С таким соседством, особенно
     *    с «блокировать соединения без VPN», наш туннель не поднимется.
     *
     * Свою сеть опознаём по владельцу (`ownerUid`): у VPN-интерфейса это UID
     * приложения, которое его подняло.
     */
    private fun vpnStatus(): Map<String, Any> {
        val myUid = context.applicationInfo.uid
        return mapOf(
            "otherVpnActive" to otherVpnActive(myUid),
            "alwaysOnOtherApp" to alwaysOnOtherApp(),
        )
    }

    private fun otherVpnActive(myUid: Int): Boolean {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE)
            as? ConnectivityManager ?: return false
        for (network in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) continue
            // ownerUid есть с API 29; на более старых считаем чужой любой VPN.
            val owner = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                caps.ownerUid
            } else {
                -1
            }
            if (owner != myUid) return true
        }
        return false
    }

    private fun alwaysOnOtherApp(): Boolean {
        val alwaysOn = try {
            Settings.Secure.getString(
                context.contentResolver, "always_on_vpn_app")
        } catch (_: Exception) {
            null
        }
        return !alwaysOn.isNullOrEmpty() && alwaysOn != context.packageName
    }

    private fun requestPermission(result: MethodChannel.Result) {
        val currentActivity = activity
        if (currentActivity == null) {
            result.error("no_activity", "Нет активного экрана", null)
            return
        }
        val intent = VpnService.prepare(currentActivity)
        if (intent == null) {
            result.success(true)
            return
        }
        pendingPermissionResult = result
        currentActivity.startActivityForResult(intent, VPN_PERMISSION_REQUEST)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != VPN_PERMISSION_REQUEST) return false
        pendingPermissionResult?.success(resultCode == Activity.RESULT_OK)
        pendingPermissionResult = null
        return true
    }

    private fun connect(call: MethodCall, result: MethodChannel.Result) {
        val params = TunnelParams(
            config = call.argument<String>("config").orEmpty(),
            address = call.argument<String>("address").orEmpty(),
            dns = call.argument<List<String>>("dns").orEmpty(),
            allowedIps = call.argument<List<String>>("allowedIps").orEmpty(),
            mtu = call.argument<Int>("mtu") ?: 1280,
            sessionName = call.argument<String>("sessionName") ?: "Jatare",
        )

        // Подключение делаем в фоновом потоке: TunnelManager ждёт, пока система
        // создаст VpnService, а её жизненный цикл выполняется в главном потоке.
        // Если ждать из главного — сервис не успеет стартовать (взаимная
        // блокировка), поэтому нельзя вызывать это прямо в onMethodCall.
        connectExecutor.execute {
            try {
                TunnelManager.connect(context, params)
                mainHandler.post { result.success(null) }
            } catch (e: TunnelException) {
                mainHandler.post { result.error("connect_failed", e.code, null) }
            } catch (e: Exception) {
                mainHandler.post { result.error("connect_failed", e.message, null) }
            }
        }
    }

    private fun statsMap(): Map<String, Any?> {
        val s = TunnelManager.stats()
        return mapOf(
            "rxBytes" to s.rxBytes,
            "txBytes" to s.txBytes,
            "lastHandshakeMs" to s.lastHandshakeMs,
        )
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        events?.success(TunnelManager.state.wire)
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    companion object {
        const val METHOD_CHANNEL = "xyz.jatare.app/tunnel"
        const val EVENT_CHANNEL = "xyz.jatare.app/tunnel/events"
        private const val VPN_PERMISSION_REQUEST = 0x4A31
    }
}
