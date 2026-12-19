/*
 * Jatare: обвязка над нативной библиотекой `libwg-go.so` (amneziawg-go).
 *
 * Имена методов и JNI-сигнатуры должны совпадать с `native/libwg-go/jni.c`
 * (Java_xyz_jatare_app_tunnel_AwgBackend_*).
 */
package xyz.jatare.app.tunnel

import android.content.Context

/** Мост к Go-ядру AmneziaWG. */
object AwgBackend {
    @Volatile
    private var loaded = false

    /** Загружает библиотеку один раз. Бросает, если не удалось. */
    @Synchronized
    fun load(context: Context) {
        if (loaded) return
        System.loadLibrary("wg-go")
        loaded = true
    }

    external fun awgTurnOn(ifName: String, tunFd: Int, settings: String): Int

    external fun awgTurnOff(handle: Int)

    external fun awgGetSocketV4(handle: Int): Int

    external fun awgGetSocketV6(handle: Int): Int

    external fun awgGetConfig(handle: Int): String?

    external fun awgVersion(): String?
}
