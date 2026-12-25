package dev.opento66.wear.core.protocol

import java.util.Base64

/**
 * Telefonla konuşulan mesaj türleri (sözleşme: `docs/SAAT.md`).
 *
 * Sayısal değerler telefon tarafındaki `WatchMessageType` ile aynıdır. 7–10
 * ayrılmış numaralardır, araç komutuna çevrilmez.
 */
enum class WatchMessageType(val code: Int, val wireName: String) {
    InitialContext(0, "initialContext"),
    SignOutContext(1, "signOutContext"),
    Jwt(2, "jwt"),
    WatchPublishPubKey(3, "watchPublishPubKey"),
    RefreshDeviceInfo(4, "refreshDeviceInfo"),
    WatchCertShared(5, "watchCertShared"),
    DeleteCarData(6, "deleteCarData"),
    Action1(7, "action1"),
    Action2(8, "action2"),
    Action3(9, "action3"),
    Action4(10, "action4"),
    Climate(11, "climate");

    val isUnverifiedAction: Boolean
        get() = this == Action1 || this == Action2 || this == Action3 || this == Action4

    companion object {
        private const val PREFIX = "WatchCommunicationType."

        fun fromWire(raw: Any?): WatchMessageType? {
            if (raw is Number) {
                val n = raw.toDouble()
                if (!n.isFinite()) return null
                val i = n.toInt()
                if (i.toDouble() != n) return null
                return entries.firstOrNull { it.code == i }
            }
            if (raw is String) {
                val s = raw.trim()
                val bare = if (s.startsWith(PREFIX)) s.removePrefix(PREFIX) else s
                return entries.firstOrNull { it.wireName == bare }
            }
            return null
        }
    }
}

/**
 * WatchConnectivity üzerinden giden/gelen zarf.
 *
 * Bilinmeyen alanlar bilinçli olarak modele alınmaz. `toString()` oturum,
 * anahtar veya sertifika değerlerini asla yazmaz.
 */
data class WireMessage(
    val type: WatchMessageType,
    val pubKey: String? = null,
    val jwtData: Any? = null,
    val vehicleData: Any? = null,
    val certificateBase64: String? = null,
    val accountId: String? = null,
    val climate: Any? = null,
    val bluetooth: Any? = null,
    /** Telefona: anahtarın geçerlilik tarihleri; anahtar yoksa boş. */
    val keyInfo: Any? = null,
) {
    fun toWireMap(): HashMap<String, Any?> {
        val m = HashMap<String, Any?>()
        m["type"] = type.code
        if (pubKey != null) m["pubKey"] = pubKey
        if (jwtData != null) m["jwtData"] = jwtData
        if (vehicleData != null) m["vehicleData"] = vehicleData
        if (certificateBase64 != null) m["certificateBase64"] = certificateBase64
        if (accountId != null) m["accountId"] = accountId
        if (climate != null) m["climate"] = climate
        if (bluetooth != null) m["bluetooth"] = bluetooth
        if (keyInfo != null) m["keyInfo"] = keyInfo
        return m
    }

    override fun toString(): String = "WireMessage(${type.wireName})"

    companion object {
        fun tryParse(raw: Any?): WireMessage? {
            if (raw !is Map<*, *>) return null
            fun value(name: String): Any? = raw.entries.firstOrNull { it.key == name }?.value
            val type = WatchMessageType.fromWire(value("type") ?: value("messageType")) ?: return null
            return WireMessage(
                type = type,
                pubKey = text(value("pubKey")),
                jwtData = value("jwtData"),
                vehicleData = value("vehicleData"),
                certificateBase64 = text(value("certificateBase64")),
                accountId = text(value("accountId")),
                climate = value("climate"),
                bluetooth = value("bluetooth"),
                keyInfo = value("keyInfo"),
            )
        }

        private fun text(v: Any?): String? =
            (v as? String)?.takeIf { it.trim().isNotEmpty() }
    }
}

/** Telefon tarafı `WatchMessage.certificateBase64` sözleşmesiyle ortak kurallar. */
object WatchWireValidation {
    const val CERTIFICATE_BYTE_LENGTH: Int = 247
    private val p256UncompressedHex = Regex("^04[0-9a-f]{128}$")

    /** 65 baytlık `04 || X || Y` P-256 key'ini küçük harfli 130 hex'e normalize eder. */
    fun normalizePublicKeyHex(raw: String?): String? {
        val s = raw?.trim()?.lowercase() ?: return null
        return s.takeIf { p256UncompressedHex.matches(it) }
    }

    /** Sertifikayı çözer; tam 247 bayt değilse null döner. */
    fun decodeCertificateBase64(raw: String?): ByteArray? {
        if (raw == null) return null
        // Bazı üreticiler base64'ü satır sonlarıyla veya URL-safe alfabeyle döndürür.
        // Dart çözücüsü bunları tolere ettiğinden telefon başarılı sanabilir.
        // Eksik `=` dolgusunu Java çözücüsü kendisi kabul eder.
        val s = raw.filterNot { it.isWhitespace() }.replace('-', '+').replace('_', '/')
        return try {
            Base64.getDecoder().decode(s).takeIf { it.size == CERTIFICATE_BYTE_LENGTH }
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    fun isValidCertificateBase64(raw: String?): Boolean = decodeCertificateBase64(raw) != null
}
