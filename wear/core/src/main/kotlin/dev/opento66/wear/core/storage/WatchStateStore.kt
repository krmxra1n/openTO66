package dev.opento66.wear.core.storage

import dev.opento66.wear.core.ble.CarBluetooth
import dev.opento66.wear.core.ble.RememberedCar
import dev.opento66.wear.core.model.WatchTokens
import dev.opento66.wear.core.model.WatchVehicleData
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Android tarafında AndroidKeyStore anahtarıyla şifrelenmiş blob deposu. */
interface SecureBlobStore {
    suspend fun read(): String?
    suspend fun write(value: String)
    suspend fun clear()
}

@Serializable
data class PersistedWatchState(
    val accountId: String? = null,
    val tokens: WatchTokens? = null,
    val vehicle: WatchVehicleData? = null,
    val certificateBase64: String? = null,
    val certificatePublicKeyHex: String? = null,
    val samPublicKeyHex: String? = null,
    val car: RememberedCar? = null,
    /** Yenilenen sertifika araçta bir kez çalışana kadar yedekte tutulan eskisi. */
    val previousCertificateBase64: String? = null,
    /** Araçta çalışmayan yenisi: telefon yine yollasa da kullanılmaz. */
    val rejectedCertificateBase64: String? = null,
    val renewalAskedAtMs: Long? = null,
    /** Telefondaki API dosyasından; oturumla birlikte silinir. */
    val bluetooth: CarBluetooth? = null,
) {
    val hasSession: Boolean
        get() = !accountId.isNullOrBlank() || tokens?.hasAccessToken == true

    val hasCertificateData: Boolean
        get() = certificateBase64 != null || certificatePublicKeyHex != null

    fun withoutCertificate(): PersistedWatchState = copy(
        certificateBase64 = null,
        certificatePublicKeyHex = null,
        previousCertificateBase64 = null,
        rejectedCertificateBase64 = null,
        renewalAskedAtMs = null,
    )

    override fun toString(): String = "PersistedWatchState(redacted)"
}

/** Şifreli blob ile tipli saat durumu arasındaki tek JSON sınırı. */
class WatchStateStore(private val blobs: SecureBlobStore) {
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = false
    }

    internal suspend fun load(): PersistedWatchState? {
        val text = blobs.read() ?: return null
        return try {
            json.decodeFromString<PersistedWatchState>(text)
        } catch (_: Exception) {
            null
        }
    }

    internal suspend fun save(value: PersistedWatchState) {
        blobs.write(json.encodeToString(value))
    }

    internal suspend fun clear() {
        blobs.clear()
    }
}
