package dev.opento66.app

import android.content.SharedPreferences

/**
 * Widget'ın okuduğu sade veri. Anahtarlar `lib/src/home_widget/widget_snapshot.dart`
 * içindeki `WidgetKeys` ile AYNI olmalıdır.
 *
 * GÜVENLİK: VIN, plaka, konum, token YOK; yalnızca gösterim değerleri.
 */
internal class OpenTo66WidgetData(
    val soc: Int?,
    val rangeKm: Int?,
    val charging: Boolean,
    val power: String?,
    val eta: String?,
    val remaining: String?,
    val updatedMs: Long?,
    val updatedText: String?,
    val carPath: String?,
    val energy: String?,
    val inside: Int?,
    val outside: Int?,
    val tireFl: String?,
    val tireFr: String?,
    val tireRl: String?,
    val tireRr: String?,
    val tireUnit: String?,
    private val now: Long,
) {
    /** Hiç veri yazılmadı (ilk kurulum / çıkış sonrası). */
    val hasData: Boolean get() = soc != null && updatedMs != null

    /** 2 saatten eski veri soluk gösterilir; "canlı" iddiası yoktur. */
    val stale: Boolean
        get() = updatedMs == null || now - updatedMs > STALE_AFTER_MS

    companion object {
        const val STALE_AFTER_MS = 2L * 60 * 60 * 1000

        // widget_snapshot.dart / WidgetKeys
        private const val K_SOC = "tw_soc"
        private const val K_RANGE = "tw_range"
        private const val K_CHARGING = "tw_charging"
        private const val K_POWER = "tw_power"
        private const val K_ETA = "tw_eta"
        private const val K_REMAIN = "tw_remain"
        private const val K_UPDATED_MS = "tw_updated_ms"
        private const val K_UPDATED_TEXT = "tw_updated_text"
        private const val K_CAR_FILE = "tw_car"
        private const val K_ENERGY = "tw_energy"
        private const val K_INSIDE = "tw_inside"
        private const val K_OUTSIDE = "tw_outside"
        private const val K_TIRE_FL = "tw_tire_fl"
        private const val K_TIRE_FR = "tw_tire_fr"
        private const val K_TIRE_RL = "tw_tire_rl"
        private const val K_TIRE_RR = "tw_tire_rr"
        private const val K_TIRE_UNIT = "tw_tire_unit"

        fun read(prefs: SharedPreferences, now: Long): OpenTo66WidgetData {
            val all = prefs.all
            fun num(key: String): Long? = (all[key] as? Number)?.toLong()
            fun str(key: String): String? = (all[key] as? String)?.takeIf { it.isNotEmpty() }
            return OpenTo66WidgetData(
                soc = num(K_SOC)?.toInt(),
                rangeKm = num(K_RANGE)?.toInt(),
                charging = (all[K_CHARGING] as? Boolean) ?: false,
                power = str(K_POWER),
                eta = str(K_ETA),
                remaining = str(K_REMAIN),
                updatedMs = num(K_UPDATED_MS),
                updatedText = str(K_UPDATED_TEXT),
                carPath = str(K_CAR_FILE),
                energy = str(K_ENERGY),
                inside = num(K_INSIDE)?.toInt(),
                outside = num(K_OUTSIDE)?.toInt(),
                tireFl = str(K_TIRE_FL),
                tireFr = str(K_TIRE_FR),
                tireRl = str(K_TIRE_RL),
                tireRr = str(K_TIRE_RR),
                tireUnit = str(K_TIRE_UNIT),
                now = now,
            )
        }
    }
}
