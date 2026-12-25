package dev.opento66.wear.core.presentation

import dev.opento66.wear.core.model.WatchVehicleData
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Saat kadranında görünen son araç bilgisi. Kimlik, konum ve oturum içermez. */
@Serializable
data class FaceSnapshot(
    val batteryPercent: Int,
    /** Hazır yazı: "294 km". */
    val range: String? = null,
    val isCharging: Boolean = false,
    val updatedAtMs: Long,
) {
    fun isStale(nowMs: Long): Boolean = nowMs - updatedAtMs > STALE_AFTER_MS
    fun showsCharging(nowMs: Long): Boolean = isCharging && !isStale(nowMs)

    companion object {
        /** Bu süreden eski veri soluk gösterilir ve "şarjda" denmez (telefondaki widget'larla aynı). */
        const val STALE_AFTER_MS: Long = 2 * 60 * 60 * 1_000

        /** Bataryası bilinmeyen araç için kadranda gösterilecek bir şey yoktur. */
        fun of(vehicle: WatchVehicleData, updatedAtMs: Long): FaceSnapshot? {
            val percent = vehicle.batteryPercent ?: return null
            return FaceSnapshot(
                batteryPercent = percent.coerceIn(0, 100),
                range = WatchTexts.quantity(vehicle.range),
                isCharging = vehicle.isCharging == true,
                updatedAtMs = updatedAtMs,
            )
        }
    }
}

/** Uygulamanın yazdığı, kadranın okuduğu kayıt. */
class FaceStore(private val slot: Slot) {
    /** Android'de SharedPreferences ile uygulanır. */
    interface Slot {
        fun read(): String?
        fun write(value: String?)
    }

    fun load(): FaceSnapshot? {
        val text = slot.read() ?: return null
        return try {
            Json.decodeFromString<FaceSnapshot>(text)
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    /**
     * Yazar; kadranın yeniden çizilmesi gerekiyorsa `true` döner. Yalnızca
     * saati değişen aynı bilgi, bilgi eskimeden önce yeniden çizdirmez.
     */
    fun save(snapshot: FaceSnapshot?): Boolean {
        val old = load()
        if (snapshot == null) {
            slot.write(null)
            return old != null
        }
        if (snapshot == old) return false
        slot.write(Json.encodeToString(snapshot))
        return old == null ||
            old.batteryPercent != snapshot.batteryPercent ||
            old.range != snapshot.range ||
            old.isCharging != snapshot.isCharging ||
            snapshot.updatedAtMs - old.updatedAtMs >= REDRAW_AFTER_MS
    }

    private companion object {
        const val REDRAW_AFTER_MS = 15 * 60 * 1_000L
    }
}

/** Kadrandan açılışta gidilecek yer. */
enum class FaceLink(val uri: String) {
    Home("opento66-saat://home"),
    Key("opento66-saat://key");

    companion object {
        fun parse(uri: String?): FaceLink? = entries.firstOrNull { it.uri == uri }
    }
}
