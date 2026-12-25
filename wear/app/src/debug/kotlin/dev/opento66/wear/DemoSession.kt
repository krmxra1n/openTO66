package dev.opento66.wear

import android.util.Base64
import dev.opento66.wear.core.storage.SecureBlobStore
import dev.opento66.wear.keystore.KeystoreWatchKeyStore
import org.json.JSONObject
import java.time.Instant

/**
 * Örnek araçlı oturum. Gerçek depoya dokunmaz: bellekteki bu depoyu `WatchStateStore`
 * gerçek kayıt gibi okuyup yazar.
 */
internal class DemoSession : SecureBlobStore {
    private var value: String? = null
    private var seeded = false

    override suspend fun read(): String? {
        if (!seeded) {
            seeded = true
            value = sample()
        }
        return value
    }

    override suspend fun write(value: String) {
        this.value = value
    }

    override suspend fun clear() {
        value = null
        seeded = true
    }

    private suspend fun sample(): String {
        val keyHex = KeystoreWatchKeyStore().ensureKey().publicKeyHex
        // Yalnızca biçimi doğru, imzasız sertifika: gerçek araç bunu kabul etmez.
        val certificate = ByteArray(247)
        keyHex.chunked(2).map { it.toInt(16).toByte() }.toByteArray().copyInto(certificate, 54)

        fun quantity(value: Number, unit: String) = JSONObject().put("value", value).put("unit", unit)
        val tire = JSONObject().put("pressure", quantity(2.4, "bar")).put("temperature", quantity(21, "°C"))
        val tires = JSONObject()
        listOf("frontLeft", "frontRight", "rearLeft", "rearRight").forEach { tires.put(it, tire) }
        val vehicle = JSONObject()
            .put("batteryPercent", 58)
            .put("range", quantity(170, "km"))
            .put("batteryEnergyKwh", 51.2)
            .put("isCharging", false)
            .put("driveMode", "Konfor")
            .put("lowVoltagePercent", 87)
            .put("insideTemp", quantity(18, "°C"))
            .put("outsideTemp", quantity(12, "°C"))
            .put("odometer", quantity(24_518, "km"))
            .put("fetchedAt", Instant.now().minusSeconds(180).toString())
            .put("climate", JSONObject().put("isOn", false).put("targetC", 21))
            .put("tires", tires)
        // `docs/api-ornek.json` içindeki uydurma kimlikler; sahte araç da bunlarla yayın yapar.
        val bluetooth = JSONObject()
            .put("namePrefix", "Example Car")
            .put("service", "00000000-0000-4000-8000-000000000001")
            .put("command", "00000000-0000-4000-8000-000000000002")
            .put("status", "00000000-0000-4000-8000-000000000003")
        return JSONObject()
            .put("accountId", "demo")
            .put("vehicle", vehicle)
            .put("bluetooth", bluetooth)
            .put("certificateBase64", Base64.encodeToString(certificate, Base64.NO_WRAP))
            .put("certificatePublicKeyHex", keyHex)
            .toString()
    }
}
