package dev.opento66.wear.storage

import android.annotation.SuppressLint
import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import dev.opento66.wear.core.storage.SecureBlobStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.nio.charset.StandardCharsets
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Saat oturumunun AES-256-GCM şifreli kalıcı kopyası.
 *
 * AES anahtarı AndroidKeyStore içinde, export edilemez biçimde tutulur.
 * SharedPreferences yalnızca `v1:iv:ciphertext` biçimli şifreli metni görür.
 * Cihazdaki anahtar bozulursa eski veri atılır, açık metne geri düşülmez.
 */
@SuppressLint("ApplySharedPref", "UseKtx")
class KeystoreSecureBlobStore(context: Context) : SecureBlobStore {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    override suspend fun read(): String? = withContext(Dispatchers.IO) {
        val encoded = prefs.getString(DATA, null) ?: return@withContext null
        try {
            val parts = encoded.split(':', limit = 3)
            require(parts.size == 3 && parts[0] == FORMAT_VERSION)
            val iv = Base64.decode(parts[1], Base64.NO_WRAP)
            val ciphertext = Base64.decode(parts[2], Base64.NO_WRAP)
            val key = existingKey()
            if (key == null) {
                // Şifreli kopya var ama anahtar yok: açık metne düşmeden at.
                discardLocalState()
                return@withContext null
            }
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            String(cipher.doFinal(ciphertext), StandardCharsets.UTF_8)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            // Bozuk/ör. keystore sıfırlanmış eski kopya: sil, açık metin yok.
            discardLocalState()
            null
        }
    }

    override suspend fun write(value: String) = withContext(Dispatchers.IO) {
        try {
            val key = getOrCreateKey()
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key)
            val ciphertext = cipher.doFinal(value.toByteArray(StandardCharsets.UTF_8))
            val encoded = listOf(
                FORMAT_VERSION,
                Base64.encodeToString(cipher.iv, Base64.NO_WRAP),
                Base64.encodeToString(ciphertext, Base64.NO_WRAP),
            ).joinToString(":")
            if (!prefs.edit().putString(DATA, encoded).commit()) {
                throw IllegalStateException("secure_store_write_failed")
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            throw IllegalStateException("secure_store_write_failed")
        }
    }

    override suspend fun clear() = withContext(Dispatchers.IO) {
        try {
            // AES anahtarı kalabilir; şifreli içerik tamamen kaldırılır.
            if (!prefs.edit().remove(DATA).commit()) {
                throw IllegalStateException("secure_store_clear_failed")
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            throw IllegalStateException("secure_store_clear_failed")
        }
    }

    private fun existingKey(): SecretKey? {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        return ks.getKey(AES_ALIAS, null) as? SecretKey
    }

    private fun getOrCreateKey(): SecretKey {
        existingKey()?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            AES_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .setUserAuthenticationRequired(false)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    private fun discardLocalState() {
        try {
            prefs.edit().remove(DATA).commit()
            val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
            if (ks.containsAlias(AES_ALIAS)) ks.deleteEntry(AES_ALIAS)
        } catch (_: Throwable) {
            // En iyi çaba; okuma zaten null dönüyor.
        }
    }

    private companion object {
        const val PREFS = "opento66_wear_secure"
        const val DATA = "watch_state_v1"
        const val AES_ALIAS = "opento66_wear_store_aes_v1"
        const val ANDROID_KEYSTORE = "AndroidKeyStore"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val FORMAT_VERSION = "v1"
    }
}
