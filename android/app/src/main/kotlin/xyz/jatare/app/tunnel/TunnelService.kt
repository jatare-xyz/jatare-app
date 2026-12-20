/*
 * Jatare: VpnService, поднимающий туннель через ядро amneziawg-go.
 *
 * Собран по образцу официального клиента AmneziaWG (Apache-2.0), но упрощён:
 * один туннель на процесс, конфиг приходит строкой UAPI от Flutter.
 */
package xyz.jatare.app.tunnel

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.OsConstants
import android.util.Log
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Поднимает и опускает туннель. Экземпляр создаётся системой; плагин ждёт его
 * появления через [TunnelService.awaitInstance].
 */
class TunnelService : VpnService() {

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        instance = this
        ready.countDown()
        startForegroundIfNeeded()
        return START_STICKY
    }

    override fun onDestroy() {
        TunnelManager.onServiceDestroyed()
        if (instance === this) instance = null
        super.onDestroy()
    }

    /**
     * Вызывается системой, когда VPN-право отобрано — например, пользователь
     * поднял другой VPN, и система деактивировала наш интерфейс. Гасим ядро и
     * сообщаем UI, что туннель опущен (иначе приложение считало бы, что
     * соединение живо, хотя трафик уже идёт мимо).
     */
    override fun onRevoke() {
        TunnelManager.onServiceDestroyed()
        super.onRevoke()
    }

    /** Строитель VPN-интерфейса, как требует android.net.VpnService. */
    fun newBuilder(): Builder = Builder()

    private fun startForegroundIfNeeded() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "VPN",
                NotificationManager.IMPORTANCE_LOW,
            ).apply { description = "Состояние защищённого соединения" }
            manager.createNotificationChannel(channel)
        }

        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val pending = PendingIntent.getActivity(
            this,
            0,
            launch,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        val notification: Notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Jatare")
            .setContentText("Соединение защищено")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentIntent(pending)
            .setOngoing(true)
            .build()

        startForeground(NOTIFICATION_ID, notification)
    }

    companion object {
        private const val CHANNEL_ID = "jatare_vpn"
        private const val NOTIFICATION_ID = 1
        private const val TAG = "Jatare/TunnelService"

        @Volatile
        var instance: TunnelService? = null
            private set

        private var ready = CountDownLatch(1)

        /** Ждёт, пока система создаст сервис. `null`, если не дождались. */
        fun awaitInstance(timeoutMs: Long = 5000): TunnelService? {
            instance?.let { return it }
            ready = CountDownLatch(1)
            return try {
                if (ready.await(timeoutMs, TimeUnit.MILLISECONDS)) instance
                else null
            } catch (e: InterruptedException) {
                Log.w(TAG, "Ожидание сервиса прервано", e)
                null
            }
        }
    }
}
