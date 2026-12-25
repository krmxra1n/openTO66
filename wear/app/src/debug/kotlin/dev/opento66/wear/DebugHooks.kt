package dev.opento66.wear

import android.content.Intent

/**
 * `adb shell am start -S -n dev.opento66.app/dev.opento66.wear.MainActivity --ez demo true`
 * Çalışma zamanı kurulmadan okunmalıdır; bu yüzden süreç yeniden başlatılır (-S).
 */
internal object DebugHooks {
    var demo: DemoParts? = null
        private set

    fun readIntent(intent: Intent) {
        if (demo != null) return
        when {
            intent.getBooleanExtra("demo", false) -> demo = DemoParts(DemoCar(), DemoSession())
            // Örnek oturum, gerçek Bluetooth: karşısında sahte bir araç yayını gerekir.
            intent.getBooleanExtra("demo-radyo", false) -> demo = DemoParts(null, DemoSession())
        }
    }
}
