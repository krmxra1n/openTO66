package dev.opento66.wear.core.keystore

/** Saatin P-256 kimliğinin UI'a kapalı, sadece public kısmının açık özeti. */
data class WatchKeyIdentity(val publicKeyHex: String) {
    override fun toString(): String = "WatchKeyIdentity(redacted)"
}

/** `data` baytlarını SHA-256/ECDSA-P256 ile imzalar; 64 bayt ham `r‖s` döner. */
fun interface WatchSigner {
    suspend fun sign(data: ByteArray): ByteArray
}

/**
 * Saat private key'ine erişim sınırı.
 *
 * Private key AndroidKeyStore'dan dışarı çıkmaz. [sign] SHA-256 özetli ECDSA
 * üretir ve araç protokolünün beklediği 64 bayt ham `r‖s` biçimine çevirir.
 * Sertifikanın gövdesindeki public key saat anahtarıyla eşleşmeden BLE
 * bağlantısında kullanılmaz.
 */
interface WatchKeyStore : WatchSigner {
    suspend fun hasKey(): Boolean

    /**
     * Anahtar yoksa üretir. Dönen hex her zaman `04 || X || Y` biçimindedir.
     * Üretim/değişim çağıran tarafından eski sertifikayı geçersiz kılmak için
     * `hasKey()` gözlemiyle birlikte kullanılmalıdır.
     */
    suspend fun ensureKey(): WatchKeyIdentity

    suspend fun deleteKey()
}
