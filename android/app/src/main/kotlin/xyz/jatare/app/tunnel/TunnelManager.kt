/*
 * Jatare: управление жизненным циклом туннеля.
 *
 * Держит единственный туннель на процесс: поднимает VPN-интерфейс через
 * [VpnService], передаёт файловый дескриптор ядру amneziawg-go, защищает
 * сокеты ядра от петли и следит за состоянием рукопожатия.
 */
package xyz.jatare.app.tunnel

import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.system.OsConstants
import android.util.Log
import java.net.InetAddress
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/** Параметры туннеля, пришедшие из Flutter. */
data class TunnelParams(
    val config: String,
    val address: String,
    val dns: List<String>,
    val allowedIps: List<String>,
    val mtu: Int,
    val sessionName: String,
)/** Состояние туннеля для UI. */
enum class TunnelState(val wire: String) {
    DOWN("down"),
    CONNECTING("connecting"),
    UP("up"),
    DISCONNECTING("disconnecting");

    companion object {
        fun fromWire(value: String?): TunnelState =
            entries.firstOrNull { it.wire == value } ?: DOWN
    }
}

/** Статистика туннеля. */
data class TunnelStats(
    val rxBytes: Long,
    val txBytes: Long,
    val lastHandshakeMs: Long?,
)

/** Слушатель смены состояния — пробрасывается в EventChannel. */
fun interface StateListener {
    fun onStateChanged(state: TunnelState, error: String?)
}

/**
 * Единственный туннель приложения. Все методы синхронизированы: Flutter может
 * дёргать их из главного потока, а сервис — из своего.
 */
object TunnelManager {

    private const val TAG = "Jatare/Tunnel"

    private var handle = -1
    private var scheduler: ScheduledExecutorService? = null

    @Volatile
    var state: TunnelState = TunnelState.DOWN
        private set

    @Volatile
    var lastError: String? = null
        private set

    /**
     * Параметры активного туннеля. Живут вместе с процессом: если приложение
     * выгрузили из памяти, а туннель остался поднятым, отсюда можно восстановить
     * имя сессии для UI.
     */
    @Volatile
    private var currentParams: TunnelParams? = null

    @Volatile
    private var listener: StateListener? = null

    fun setListener(listener: StateListener?) {
        this.listener = listener
    }

    /** Имя активной сессии (`null`, если туннель опущен). */
    val sessionName: String?
        get() = currentParams?.sessionName

    /** IP-адрес интерфейса активного туннеля (`null`, если туннель опущен). */
    val tunnelAddress: String?
        get() = currentParams?.address

    private fun publish(newState: TunnelState, error: String? = null) {
        state = newState
        lastError = error
        listener?.onStateChanged(newState, error)
    }

    /** Поднимает туннель. Бросает [TunnelException] при ошибке. */
    @Synchronized
    fun connect(context: Context, params: TunnelParams) {
        if (state == TunnelState.UP || state == TunnelState.CONNECTING) return
        publish(TunnelState.CONNECTING)
        currentParams = params

        try {
            AwgBackend.load(context)

            // Разрешение системы на VPN.
            if (VpnService.prepare(context) != null) {
                throw TunnelException("vpn_not_authorized")
            }

            context.startService(Intent(context, TunnelService::class.java))
            val service = TunnelService.awaitInstance()
                ?: throw TunnelException("vpn_service_timeout")

            val builder = service.newBuilder()
            builder.setSession(params.sessionName)

            // Адрес интерфейса, например 10.8.3.3/32.
            val (addr, prefix) = splitCidr(params.address)
            builder.addAddress(addr, prefix)

            for (dns in params.dns) {
                if (dns.isBlank()) continue
                builder.addDnsServer(dns)
            }

            var sawDefaultRoute = false
            for (route in params.allowedIps) {
                if (route.isBlank()) continue
                val (net, mask) = splitCidr(route)
                if (mask == 0) sawDefaultRoute = true
                builder.addRoute(net, mask)
            }

            // Kill-switch: если маршрут не «весь трафик», не даём утечь мимо.
            if (!sawDefaultRoute) {
                builder.allowFamily(OsConstants.AF_INET)
                builder.allowFamily(OsConstants.AF_INET6)
            }

            // Раздельное туннелирование: список приложений, которые идут через
            // VPN или мимо него. Вызывать строго до establish().
            SplitTunnel.apply(context, builder)

            builder.setMtu(params.mtu.coerceIn(576, 1500))
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                builder.setMetered(false)
            }
            builder.setBlocking(true)

            val tun = builder.establish()
                ?: throw TunnelException("tun_creation_error")

            // detachFd отдаёт владение дескриптором ядру: оно закроет его при
            // awgTurnOff. Сам ParcelFileDescriptor после этого закрываем —
            // на OS-дескриптор это уже не влияет.
            val rawFd = tun.detachFd()
            tun.close()

            // Имя интерфейса нужно ядру для логирования и сокета UAPI; реальное
            // имя TUN ядро определяет по дескриптору.
            val newHandle = AwgBackend.awgTurnOn("jatare0", rawFd, params.config)
            if (newHandle < 0) {
                throw TunnelException("go_activation_error")
            }
            handle = newHandle

            // Защищаем сокеты ядра от попадания в собственный туннель.
            service.protect(AwgBackend.awgGetSocketV4(newHandle))
            service.protect(AwgBackend.awgGetSocketV6(newHandle))

            publish(TunnelState.UP)
            startHandshakeWatch()
            Log.i(TAG, "Туннель поднят, ядро ${AwgBackend.awgVersion()}")
        } catch (e: Exception) {
            Log.e(TAG, "Не удалось поднять туннель", e)
            teardown()
            publish(TunnelState.DOWN, e.message ?: "connect_failed")
            throw if (e is TunnelException) e else TunnelException("connect_failed")
        }
    }

    /** Опускает туннель. */
    @Synchronized
    fun disconnect() {
        if (state == TunnelState.DOWN) return
        publish(TunnelState.DISCONNECTING)
        teardown()
        publish(TunnelState.DOWN)
    }

    private fun teardown() {
        scheduler?.shutdownNow()
        scheduler = null
        currentParams = null

        if (handle >= 0) {
            try {
                AwgBackend.awgTurnOff(handle)
            } catch (e: Exception) {
                Log.w(TAG, "Ошибка остановки ядра", e)
            }
            handle = -1
        }

        TunnelService.instance?.stopSelf()
    }

    /** Вызывается сервисом при уничтожении системой. */
    fun onServiceDestroyed() {
        if (state != TunnelState.DOWN) {
            teardown()
            publish(TunnelState.DOWN)
        }
    }

    /** Читает статистику из ядра (UAPI get). */
    @Synchronized
    fun stats(): TunnelStats {
        val currentHandle = handle
        if (currentHandle < 0) return TunnelStats(0, 0, null)
        val config = AwgBackend.awgGetConfig(currentHandle) ?: return TunnelStats(0, 0, null)

        var rx = 0L
        var tx = 0L
        var handshakeMs: Long? = null
        for (line in config.lineSequence()) {
            when {
                line.startsWith("rx_bytes=") -> rx += line.removePrefix("rx_bytes=").toLongOrNull() ?: 0
                line.startsWith("tx_bytes=") -> tx += line.removePrefix("tx_bytes=").toLongOrNull() ?: 0
                line.startsWith("last_handshake_time_sec=") -> {
                    val sec = line.removePrefix("last_handshake_time_sec=").toLongOrNull() ?: 0
                    if (sec > 0) handshakeMs = sec * 1000
                }
            }
        }
        return TunnelStats(rx, tx, handshakeMs)
    }

    /**
     * Первые секунды после поднятия следим за рукопожатием. Если оно не
     * состоялось — сообщаем об ошибке, но туннель не роняем: сеть могла быть
     * недоступна мгновение.
     */
    private fun startHandshakeWatch() {
        scheduler?.shutdownNow()
        val exec = Executors.newSingleThreadScheduledExecutor()
        scheduler = exec
        var attempts = 0
        exec.scheduleWithFixedDelay({
            if (state != TunnelState.UP) {
                exec.shutdownNow()
                return@scheduleWithFixedDelay
            }
            attempts++
            val s = stats()
            if (s.lastHandshakeMs != null) {
                exec.shutdownNow()
            } else if (attempts >= 15) {
                publish(TunnelState.UP, "handshake_timeout")
                exec.shutdownNow()
            }
        }, 1, 1, TimeUnit.SECONDS)
    }

    /** Делит `10.0.0.1/24` на адрес и префикс. Без «/» — префикс 32. */
    private fun splitCidr(value: String): Pair<String, Int> {
        val trimmed = value.trim()
        val slash = trimmed.indexOf('/')
        if (slash < 0) return trimmed to 32
        val host = trimmed.substring(0, slash)
        val prefix = trimmed.substring(slash + 1).toIntOrNull() ?: 32
        return host to prefix
    }
}

/** Ошибка поднятия туннеля с машинным кодом для UI. */
class TunnelException(val code: String) : Exception(code)
