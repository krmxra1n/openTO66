package dev.opento66.wear.keystore

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import dev.opento66.wear.core.keystore.WatchKeyIdentity
import dev.opento66.wear.core.keystore.WatchKeyStore
import dev.opento66.wear.core.ble.EcdsaP256
import dev.opento66.wear.core.protocol.WatchWireValidation
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.cert.X509Certificate
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec

/**
 * Saatin private key'i AndroidKeyStore'dan hiç çıkmaz.
 *
 * Public key `04 || X || Y` biçiminde 130 hex'e çevrilir. Yalnızca ilk
 * kurulumda üretilir; kullanıcı uygulamayı kaldırınca Keystore da temizlenir.
 * Private key ile imza API'si bilinçli olarak burada yoktur: önce sertifika
 * zincirinin hangi anahtara ait olduğu Bluetooth kanıtıyla belirlenmeli.
 */
class KeystoreWatchKeyStore(
    private val alias: String = "opento66_wear_p256_v1",
) : WatchKeyStore {
    override suspend fun hasKey(): Boolean = withContext(Dispatchers.IO) {
        keyStore().containsAlias(alias)
    }

    override suspend fun ensureKey(): WatchKeyIdentity = withContext(Dispatchers.IO) {
        try {
            val ks = keyStore()
            if (!ks.containsAlias(alias)) {
                val generator = KeyPairGenerator.getInstance(
                    KeyProperties.KEY_ALGORITHM_EC,
                    ANDROID_KEYSTORE,
                )
                val spec = KeyGenParameterSpec.Builder(
                    alias,
                    KeyProperties.PURPOSE_SIGN,
                )
                    .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                    .setDigests(KeyProperties.DIGEST_SHA256)
                    .setUserAuthenticationRequired(false)
                    .build()
                generator.initialize(spec)
                generator.generateKeyPair()
            }
            val cert = ks.getCertificate(alias) as? X509Certificate
                ?: throw IllegalStateException("watch_key_unavailable")
            val pub = cert.publicKey as? ECPublicKey
                ?: throw IllegalStateException("watch_key_unavailable")
            val hex = uncompressedHex(pub)
            val normalized = WatchWireValidation.normalizePublicKeyHex(hex)
                ?: throw IllegalStateException("watch_key_unavailable")
            WatchKeyIdentity(normalized)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            throw IllegalStateException("watch_key_unavailable")
        }
    }

    override suspend fun deleteKey() = withContext(Dispatchers.IO) {
        try {
            val ks = keyStore()
            if (ks.containsAlias(alias)) ks.deleteEntry(alias)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            throw IllegalStateException("watch_key_unavailable")
        }
    }

    override suspend fun sign(data: ByteArray): ByteArray = withContext(Dispatchers.IO) {
        try {
            val key = keyStore().getKey(alias, null) as? PrivateKey
                ?: throw IllegalStateException("watch_key_unavailable")
            val signer = Signature.getInstance("SHA256withECDSA")
            signer.initSign(key)
            signer.update(data)
            val raw = EcdsaP256.derToRaw(signer.sign())
            if (raw.size != EcdsaP256.RAW_SIGNATURE_LENGTH) {
                throw IllegalStateException("watch_sign_failed")
            }
            raw
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            throw IllegalStateException("watch_sign_failed")
        }
    }

    private fun keyStore(): KeyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply {
        load(null)
    }

    private fun uncompressedHex(key: ECPublicKey): String {
        val x = fixed32(key.w.affineX)
        val y = fixed32(key.w.affineY)
        val out = StringBuilder(130).apply { append("04") }
        for (b in x) out.appendHex(b)
        for (b in y) out.appendHex(b)
        return out.toString().lowercase()
    }

    private fun fixed32(value: BigInteger): ByteArray {
        val raw = value.toByteArray()
        val withoutSign = if (raw.size == 33 && raw[0].toInt() == 0) {
            raw.copyOfRange(1, raw.size)
        } else {
            raw
        }
        return ByteArray(32).also { out ->
            if (withoutSign.size > 32) {
                System.arraycopy(withoutSign, withoutSign.size - 32, out, 0, 32)
            } else {
                System.arraycopy(withoutSign, 0, out, 32 - withoutSign.size, withoutSign.size)
            }
        }
    }

    private fun StringBuilder.appendHex(b: Byte) {
        val i = b.toInt() and 0xff
        append(HEX[i ushr 4])
        append(HEX[i and 0x0f])
    }

    private companion object {
        const val ANDROID_KEYSTORE = "AndroidKeyStore"
        const val HEX = "0123456789abcdef"
    }
}
