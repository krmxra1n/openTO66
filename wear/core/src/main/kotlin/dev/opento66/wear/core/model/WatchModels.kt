package dev.opento66.wear.core.model

import kotlinx.serialization.Serializable
import kotlin.math.roundToInt

/**
 * Telefondan gelen `jwtData` alanının yalnızca bilinen parçaları.
 *
 * Bu sınıf UI state'ine konmaz ve `toString` ile sır sızdırmaz. Kalıcı kopya
 * Android'de AES-GCM + AndroidKeyStore anahtarıyla şifrelenir.
 */
@Serializable
data class WatchTokens(
    val accessToken: String? = null,
    val refreshToken: String? = null,
    val expiresAtMs: Long? = null,
    val tokenType: String? = null,
) {
    val hasAccessToken: Boolean get() = !accessToken.isNullOrBlank()

    override fun toString(): String = "WatchTokens(redacted)"

    companion object {
        fun fromWire(raw: Any?): WatchTokens? {
            val map = raw.asStringMap() ?: return null
            val access = map.string("accessToken")?.takeIf { it.isNotBlank() } ?: return null
            val refresh = map.string("refreshToken")?.takeIf { it.isNotBlank() }
            val expires = map.finiteDouble("expiresAtMs")?.toLong()
            val type = map.string("tokenType")?.take(64)?.takeIf { it.isNotBlank() }
            return WatchTokens(access, refresh, expires, type)
        }
    }
}

@Serializable
data class WatchQuantity(
    val value: Double? = null,
    val unit: String? = null,
) {
    companion object {
        fun fromWire(raw: Any?): WatchQuantity? {
            val map = raw.asStringMap() ?: return null
            val value = map.finiteDouble("value")
            val unit = map.text("unit", 16)
            if (value == null && unit == null) return null
            return WatchQuantity(value, unit)
        }
    }
}

@Serializable
data class WatchTire(
    val pressure: WatchQuantity? = null,
    val temperature: WatchQuantity? = null,
) {
    companion object {
        fun fromWire(raw: Any?): WatchTire? {
            val map = raw.asStringMap() ?: return null
            val p = WatchQuantity.fromWire(map["pressure"])
            val t = WatchQuantity.fromWire(map["temperature"])
            return if (p == null && t == null) null else WatchTire(p, t)
        }
    }
}

/** Klima durumu. Komutu telefon buluta gönderir; saat yalnızca uzaktan kumandadır. */
@Serializable
data class WatchClimate(
    /** Araç durumu bildirmediyse null. */
    val isOn: Boolean? = null,
    val targetC: Int,
    /** İstek gönderildi, araç henüz uygulamadı. */
    val isPending: Boolean = false,
) {
    companion object {
        /** Aracın kabul ettiği hedef sıcaklıklar (telefondaki sınırlarla aynı). */
        val targets: IntRange = 16..30

        fun fromWire(raw: Any?): WatchClimate? {
            val map = raw.asStringMap() ?: return null
            val target = map.finiteDouble("target") ?: return null
            return WatchClimate(
                isOn = map["on"] as? Boolean,
                // Önce sınırla: aşırı büyük bir değer Int'e taşınmasın.
                targetC = target.coerceIn(targets.first.toDouble(), targets.last.toDouble()).roundToInt(),
                isPending = map["pending"] as? Boolean ?: false,
            )
        }

        /** `climate` mesajının gövdesi. */
        fun request(on: Boolean, targetC: Int): HashMap<String, Any?> =
            hashMapOf("on" to on, "target" to targetC.coerceIn(targets))
    }
}

/**
 * Telefondaki `buildWatchVehicleData` çıktısının saatteki salt-okunur kopyası.
 *
 * Bilinmeyen alanlar (gelecekte eklenebilecek bir VIN/konum dahil) modele
 * alınmaz. Sadece telefonun gönderdiği güvenli alan adları eşlenir.
 */
@Serializable
data class WatchVehicleData(
    val batteryPercent: Int? = null,
    val range: WatchQuantity? = null,
    val batteryEnergyKwh: Double? = null,
    val isCharging: Boolean? = null,
    val chargeMode: String? = null,
    val driveMode: String? = null,
    val lowVoltagePercent: Int? = null,
    val outsideTemp: WatchQuantity? = null,
    val insideTemp: WatchQuantity? = null,
    val odometer: WatchQuantity? = null,
    val lastSyncAt: String? = null,
    val fetchedAt: String? = null,
    val tires: Map<String, WatchTire> = emptyMap(),
    /** Telefonda seçili araç görünümü, ör. `suv_lacivert`. */
    val look: String? = null,
    val climate: WatchClimate? = null,
) {
    val isEmpty: Boolean get() = this == WatchVehicleData()

    companion object {
        private val tireKeys = setOf(
            "frontLeft",
            "frontRight",
            "rearLeft",
            "rearRight",
        )

        fun fromWire(raw: Any?): WatchVehicleData? {
            val map = raw.asStringMap() ?: return null
            val tires = LinkedHashMap<String, WatchTire>()
            val rawTires = map["tires"].asStringMap()
            if (rawTires != null) {
                for ((key, value) in rawTires) {
                    if (key !in tireKeys) continue
                    val tire = WatchTire.fromWire(value) ?: continue
                    tires[key] = tire
                }
            }
            val parsed = WatchVehicleData(
                batteryPercent = map.percent("batteryPercent"),
                range = WatchQuantity.fromWire(map["range"]),
                batteryEnergyKwh = map.finiteDouble("batteryEnergyKwh")?.takeIf { it >= 0 },
                isCharging = map["isCharging"] as? Boolean,
                chargeMode = map.text("chargeMode", 64),
                driveMode = map.text("driveMode", 64),
                lowVoltagePercent = map.percent("lowVoltagePercent"),
                outsideTemp = WatchQuantity.fromWire(map["outsideTemp"]),
                insideTemp = WatchQuantity.fromWire(map["insideTemp"]),
                odometer = WatchQuantity.fromWire(map["odometer"]),
                lastSyncAt = map.text("lastSyncAt", 128),
                fetchedAt = map.text("fetchedAt", 128),
                tires = tires,
                look = map.text("look", 32),
                climate = WatchClimate.fromWire(map["climate"]),
            )
            return parsed.takeUnless { it.isEmpty }
        }
    }
}

private fun Any?.asStringMap(): Map<String, Any?>? {
    if (this !is Map<*, *>) return null
    val out = HashMap<String, Any?>(size)
    for ((k, v) in this) {
        if (k is String) out[k] = v
    }
    return out
}

private fun Map<String, Any?>.string(key: String): String? = this[key] as? String

/** Kırpılmış, en çok [limit] karakter; boşsa null. */
private fun Map<String, Any?>.text(key: String, limit: Int): String? =
    string(key)?.trim()?.take(limit)?.takeIf { it.isNotEmpty() }

/** Önce sınırla, sonra yuvarla. */
private fun Map<String, Any?>.percent(key: String): Int? =
    finiteDouble(key)?.coerceIn(0.0, 100.0)?.roundToInt()

private fun Map<String, Any?>.finiteDouble(key: String): Double? {
    val n = (this[key] as? Number)?.toDouble() ?: return null
    return n.takeIf { it.isFinite() }
}
