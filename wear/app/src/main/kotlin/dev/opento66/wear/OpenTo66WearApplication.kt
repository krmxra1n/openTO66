package dev.opento66.wear

import android.app.Application

/**
 * Tek [WearRuntime]'ı tutar. Başlatmaz: kadran servisleri aynı süreçtedir ve
 * radyo ile telefon bağlantısına ihtiyaçları yoktur. `start()` ekran, telefon
 * dinleyicisi, bağlantı servisi ve açılış alıcısından çağrılır.
 */
class OpenTo66WearApplication : Application() {
    val runtime: WearRuntime by lazy { WearRuntime(this) }
}

internal val android.content.Context.runtime: WearRuntime
    get() = (applicationContext as OpenTo66WearApplication).runtime
