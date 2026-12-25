package dev.opento66.app

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.X509EncodedKeySpec
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * `smart_access_ble_package` MethodChannel'ının Android tarafı.
 *
 * Güvenlik notları:
 *  - Anahtar çifti AndroidKeyStore içinde üretilir; PRIVATE KEY EXPORT EDİLMEZ
 *    (hiçbir metot private key baytlarını döndürmez, anahtar çıkarılabilir değildir).
 *  - Cihaz bütünlüğü / Play Integrity / key attestation denetimleri atlatılmaz;
 *    herhangi bir hata `result.error(...)` ile Dart tarafına açıkça iletilir.
 *  - Bu kod kullanıcının KENDİ hesabı ve KENDİ aracı içindir.
 *
 * Sözleşme (resmi uygulamayla birebir):
 *  - alias: `opento66_key_<accountId>_<vin>`, EC secp256r1, SHA256withECDSA
 *  - signMsg: ham baytı imzalar → DER → 64 bayt r||s → 128 karakter küçük harf hex
 *  - getPublicKey: 04||X||Y → 130 karakter küçük harf hex
 *  - verifySignature: publicKey 64 bayt X||Y (0x04 burada eklenir), signature 64 bayt r||s
 *
 * NOT: Bu dosya Windows geliştirme makinesinde DERLENEMEDİ; Android Studio / Gradle
 * ile derleme ve gerçek cihazda test gereklidir.
 */
class SmartAccessKeyPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private var channel: MethodChannel? = null
    private var appContext: Context? = null
    private var executor: ExecutorService? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        executor = Executors.newSingleThreadExecutor()
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        executor?.shutdown()
        executor = null
        appContext = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "signMsg",
            "verifySignature",
            "getPublicKey",
            "generateKeystore",
            "deletePrivateKey",
            "isBondedDevice" -> runAsync(result) { dispatch(call) }

            "setPreferredPhySettings" -> setPreferredPhySettings(call, result)

            else -> result.notImplemented()
        }
    }

    // ------------------------------------------------------------------
    // Yönlendirme (arka plan iş parçacığında çalışır)
    // ------------------------------------------------------------------

    private fun dispatch(call: MethodCall): Any {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            throw KeyBridgeException("unsupported", "AndroidKeyStore EC anahtarları için Android 6.0+ gerekir.")
        }
        return when (call.method) {
            "signMsg" -> signMsg(
                requireBytes(call, "data"),
                aliasOf(requireString(call, "accountId"), requireString(call, "vin")),
            )
            "verifySignature" -> verifySignature(
                requireBytes(call, "data"),
                requireBytes(call, "signature"),
                requireBytes(call, "publicKey"),
            )
            "getPublicKey" -> getPublicKey(
                aliasOf(requireString(call, "accountId"), requireString(call, "vin")),
            )
            "generateKeystore" -> generateKeystore(
                aliasOf(requireString(call, "accountId"), requireString(call, "vin")),
            )
            "deletePrivateKey" -> deletePrivateKey(
                aliasOf(requireString(call, "accountId"), requireString(call, "vin")),
            )
            "isBondedDevice" -> findBondedDevice(requireString(call, "deviceName")) != null
            else -> throw KeyBridgeException("unsupported", "Bilinmeyen metot: ${call.method}")
        }
    }

    private fun runAsync(result: MethodChannel.Result, block: () -> Any) {
        val exec = executor
        if (exec == null) {
            result.error("keystore_error", "Plugin motordan ayrılmış.", null)
            return
        }
        exec.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (e: KeyBridgeException) {
                Log.w(TAG, "keybridge hata: ${e.code}")
                mainHandler.post { result.error(e.code, e.message, null) }
            } catch (e: Exception) {
                Log.w(TAG, "keystore hata: ${e.javaClass.simpleName}")
                // Hata yutulmaz; kullanıcıya açık gösterilir.
                mainHandler.post {
                    result.error("keystore_error", e.message ?: e.javaClass.simpleName, null)
                }
            }
        }
    }

    // ------------------------------------------------------------------
    // Keystore işlemleri
    // ------------------------------------------------------------------

    private fun aliasOf(accountId: String, vin: String) = "opento66_key_${accountId}_$vin"

    private fun loadKeyStore(): KeyStore =
        KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }

    /** Yeni P-256 anahtar çifti üretir. Var olan anahtarın ÜZERİNE YAZMAZ. */
    private fun generateKeystore(alias: String): Boolean {
        val keyStore = loadKeyStore()
        if (keyStore.containsAlias(alias)) {
            throw KeyBridgeException(
                "key_exists",
                "Bu alias için anahtar zaten var; önce açıkça silinmeli.",
            )
        }
        // StrongBox (donanım güvenlik çipi) YALNIZCA cihaz bu özelliği bildiriyorsa
        // denenir. Bildirmeyen bazı cihazlarda (ör. özel ROM'lar) StrongBox isteği
        // hata vermek yerine KeyMint servisini süresiz bekleyebilir ve tek iş
        // parçacıklı kuyruğu kilitler. Aksi halde TEE destekli AndroidKeyStore.
        val started = SystemClock.elapsedRealtime()
        val strongBoxOk = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            appContext?.packageManager?.hasSystemFeature(
                PackageManager.FEATURE_STRONGBOX_KEYSTORE,
            ) == true
        Log.i(TAG, "generateKeystore: başladı (strongBox=$strongBoxOk)")
        if (strongBoxOk) {
            try {
                generateKeyPair(alias, strongBox = true)
                Log.i(TAG, "generateKeystore: StrongBox ile tamamlandı (${SystemClock.elapsedRealtime() - started} ms)")
                return true
            } catch (e: Exception) {
                Log.w(TAG, "generateKeystore: StrongBox başarısız (${e.javaClass.simpleName}), TEE'ye geçiliyor")
                // StrongBox yok/çalışmıyor (StrongBoxUnavailableException, bazı
                // cihazlarda KeyStoreException/IllegalStateException). Yarım kalan
                // girdi silinir ve TEE destekli AndroidKeyStore'a düşülür.
                try {
                    if (keyStore.containsAlias(alias)) keyStore.deleteEntry(alias)
                } catch (_: Exception) {
                }
            }
        }
        generateKeyPair(alias, strongBox = false)
        Log.i(TAG, "generateKeystore: TEE ile tamamlandı (${SystemClock.elapsedRealtime() - started} ms)")
        return true
    }

    @SuppressLint("NewApi") // dispatch() başında SDK_INT >= M denetlenir.
    private fun generateKeyPair(alias: String, strongBox: Boolean) {
        val builder = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY,
        )
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setUserAuthenticationRequired(false)
        if (strongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            builder.setIsStrongBoxBacked(true)
        }
        val generator = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, ANDROID_KEYSTORE)
        generator.initialize(builder.build())
        generator.generateKeyPair()
    }

    private fun deletePrivateKey(alias: String): Boolean {
        val keyStore = loadKeyStore()
        if (!keyStore.containsAlias(alias)) return false
        keyStore.deleteEntry(alias)
        return true
    }

    private fun signMsg(data: ByteArray, alias: String): String {
        val keyStore = loadKeyStore()
        val key = keyStore.getKey(alias, null) as? PrivateKey
            ?: throw KeyBridgeException("key_not_found", "Anahtar bulunamadı.")
        val signer = Signature.getInstance("SHA256withECDSA")
        signer.initSign(key)
        signer.update(data)
        val der = signer.sign()
        val raw = try {
            EcdsaCodec.derToRaw(der)
        } catch (e: IllegalArgumentException) {
            throw KeyBridgeException("invalid_signature_encoding", e.message ?: "DER imza çözülemedi.")
        }
        return EcdsaCodec.toHex(raw)
    }

    private fun getPublicKey(alias: String): String {
        val keyStore = loadKeyStore()
        val publicKey = keyStore.getCertificate(alias)?.publicKey as? ECPublicKey
            ?: throw KeyBridgeException("key_not_found", "Anahtar bulunamadı.")
        val x = EcdsaCodec.fixedLength(publicKey.w.affineX.toByteArray())
        val y = EcdsaCodec.fixedLength(publicKey.w.affineY.toByteArray())
        return "04" + EcdsaCodec.toHex(x) + EcdsaCodec.toHex(y)
    }

    private fun verifySignature(data: ByteArray, signature: ByteArray, publicKey: ByteArray): Boolean {
        if (signature.size != EcdsaCodec.RAW_SIGNATURE_LENGTH) {
            throw KeyBridgeException("invalid_argument", "İmza 64 bayt ham r||s olmalı (verilen: ${signature.size}).")
        }
        if (publicKey.size != EcdsaCodec.RAW_PUBLIC_KEY_LENGTH) {
            throw KeyBridgeException("invalid_argument", "Public key 64 bayt ham X||Y olmalı (verilen: ${publicKey.size}).")
        }
        val pub = try {
            // Sözleşme: native taraf 0x04 önekini ekler.
            val spki = EcdsaCodec.P256_SPKI_PREFIX + byteArrayOf(0x04) + publicKey
            KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(spki))
        } catch (e: Exception) {
            throw KeyBridgeException("invalid_public_key", e.message ?: "Public key geçersiz.")
        }
        val der = EcdsaCodec.rawToDer(signature)
        return try {
            val verifier = Signature.getInstance("SHA256withECDSA")
            verifier.initVerify(pub)
            verifier.update(data)
            verifier.verify(der)
        } catch (e: java.security.SignatureException) {
            false
        }
    }

    // ------------------------------------------------------------------
    // BLE yardımcıları (yalnızca Android'de anlamlı)
    // ------------------------------------------------------------------

    private fun ensureBluetoothConnectPermission(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED
        ) {
            // İzin sessizce istenmez/atlanmaz; Dart tarafı kullanıcıya açıkça gösterir.
            throw KeyBridgeException("permission_denied", "BLUETOOTH_CONNECT izni verilmemiş.")
        }
    }

    @SuppressLint("MissingPermission") // İzin ensureBluetoothConnectPermission ile denetleniyor.
    private fun findBondedDevice(deviceName: String): BluetoothDevice? {
        val context = appContext ?: throw KeyBridgeException("keystore_error", "Plugin motordan ayrılmış.")
        ensureBluetoothConnectPermission(context)
        val manager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = manager?.adapter
            ?: throw KeyBridgeException("unsupported", "Bu cihazda Bluetooth yok.")
        return adapter.bondedDevices?.firstOrNull { it.name == deviceName }
    }

    /**
     * Bonded cihaza kısa süreli GATT bağlantısı açıp 2M PHY tercihini ister, sonra
     * bağlantıyı kapatır (komut taşımaz). Sonuç: PHY güncellemesi 2M ile başarılıysa true.
     */
    private fun setPreferredPhySettings(call: MethodCall, result: MethodChannel.Result) {
        val context = appContext
        if (context == null) {
            result.error("keystore_error", "Plugin motordan ayrılmış.", null)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.error("unsupported", "2M PHY için Android 8.0+ gerekir.", null)
            return
        }
        val device = try {
            findBondedDevice(requireString(call, "deviceName"))
                ?: throw KeyBridgeException("device_not_found", "Eşleşmiş (bonded) cihaz bulunamadı.")
        } catch (e: KeyBridgeException) {
            result.error(e.code, e.message, null)
            return
        }
        PhyRequest(context, device, result, mainHandler).start()
    }

    @SuppressLint("MissingPermission", "NewApi") // İzin findBondedDevice'ta, sürüm setPreferredPhySettings'te denetlenir.
    private class PhyRequest(
        private val context: Context,
        private val device: BluetoothDevice,
        private val result: MethodChannel.Result,
        private val mainHandler: Handler,
    ) {
        private val replied = AtomicBoolean(false)
        private var gatt: BluetoothGatt? = null
        private val timeout = Runnable { finish(error = "timeout" to "2M PHY isteği zaman aşımına uğradı.") }

        private val callback = object : BluetoothGattCallback() {
            override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
                if (newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        g.setPreferredPhy(
                            BluetoothDevice.PHY_LE_2M_MASK,
                            BluetoothDevice.PHY_LE_2M_MASK,
                            BluetoothDevice.PHY_OPTION_NO_PREFERRED,
                        )
                    }
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                    finish(ok = false)
                }
            }

            override fun onPhyUpdate(g: BluetoothGatt, txPhy: Int, rxPhy: Int, status: Int) {
                finish(
                    ok = status == BluetoothGatt.GATT_SUCCESS &&
                        txPhy == BluetoothDevice.PHY_LE_2M &&
                        rxPhy == BluetoothDevice.PHY_LE_2M,
                )
            }
        }

        fun start() {
            mainHandler.postDelayed(timeout, TIMEOUT_MS)
            try {
                gatt = device.connectGatt(context, false, callback, BluetoothDevice.TRANSPORT_LE)
            } catch (e: Exception) {
                finish(error = "keystore_error" to (e.message ?: "GATT bağlantısı açılamadı."))
            }
        }

        private fun finish(ok: Boolean = false, error: Pair<String, String>? = null) {
            if (!replied.compareAndSet(false, true)) return
            mainHandler.removeCallbacks(timeout)
            try {
                gatt?.disconnect()
                gatt?.close()
            } catch (e: Exception) {
                // Kapatma hatası sonucu değiştirmez.
            }
            mainHandler.post {
                if (error != null) result.error(error.first, error.second, null) else result.success(ok)
            }
        }

        companion object {
            private const val TIMEOUT_MS = 10_000L
        }
    }

    // ------------------------------------------------------------------
    // Argüman yardımcıları
    // ------------------------------------------------------------------

    private fun requireString(call: MethodCall, key: String): String {
        val value = call.argument<String>(key)
        if (value.isNullOrEmpty()) {
            throw KeyBridgeException("invalid_argument", "'$key' boş olamaz.")
        }
        return value
    }

    private fun requireBytes(call: MethodCall, key: String): ByteArray =
        call.argument<ByteArray>(key)
            ?: throw KeyBridgeException("invalid_argument", "'$key' bayt dizisi olmalı.")

    companion object {
        const val CHANNEL_NAME = "smart_access_ble_package"
        // Log etiketi: yalnızca adım adı/süre/hata türü yazılır (alias, VIN, kimlik YOK).
        private const val TAG = "OpenTo66Key"
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    }
}

/** Dart tarafına `result.error(code, message)` olarak giden, kodlu hata. */
internal class KeyBridgeException(val code: String, message: String) : Exception(message)

/** ECDSA imza (DER ↔ ham r||s) ve hex yardımcıları. */
internal object EcdsaCodec {
    const val COORDINATE_LENGTH = 32
    const val RAW_SIGNATURE_LENGTH = 64
    const val RAW_PUBLIC_KEY_LENGTH = 64

    /** P-256 SubjectPublicKeyInfo başlığı (son bayt BIT STRING 00; ardından 04||X||Y gelir). */
    val P256_SPKI_PREFIX: ByteArray = hexToBytes("3059301306072a8648ce3d020106082a8648ce3d030107034200")

    fun toHex(bytes: ByteArray): String {
        val sb = StringBuilder(bytes.size * 2)
        for (b in bytes) {
            val v = b.toInt() and 0xff
            sb.append(HEX[v ushr 4]).append(HEX[v and 0x0f])
        }
        return sb.toString()
    }

    private fun hexToBytes(hex: String): ByteArray =
        ByteArray(hex.length / 2) { i -> hex.substring(i * 2, i * 2 + 2).toInt(16).toByte() }

    /** İşaretli BigInteger baytlarını (baştaki 0x00 olabilir) tam 32 bayta çevirir. */
    fun fixedLength(value: ByteArray): ByteArray {
        var start = 0
        while (start < value.size - 1 && value[start].toInt() == 0) start++
        val trimmed = value.copyOfRange(start, value.size)
        require(trimmed.size <= COORDINATE_LENGTH) { "Değer 32 bayttan uzun." }
        val out = ByteArray(COORDINATE_LENGTH)
        System.arraycopy(trimmed, 0, out, COORDINATE_LENGTH - trimmed.size, trimmed.size)
        return out
    }

    /** ASN.1 DER `SEQUENCE { INTEGER r, INTEGER s }` → 64 bayt r||s. */
    fun derToRaw(der: ByteArray): ByteArray {
        require(der.size > 6 && (der[0].toInt() and 0xff) == 0x30) { "DER imza SEQUENCE ile başlamalı." }
        val (seqLen, afterSeqLen) = readLength(der, 1)
        require(afterSeqLen + seqLen == der.size) { "DER SEQUENCE uzunluğu tutarsız." }
        val (r, afterR) = readInteger(der, afterSeqLen)
        val (s, afterS) = readInteger(der, afterR)
        require(afterS == der.size) { "DER imzada fazladan bayt var." }
        return r + s
    }

    /** 64 bayt r||s → ASN.1 DER `SEQUENCE { INTEGER r, INTEGER s }`. */
    fun rawToDer(raw: ByteArray): ByteArray {
        require(raw.size == RAW_SIGNATURE_LENGTH) { "Ham imza 64 bayt olmalı." }
        val r = derInteger(raw.copyOfRange(0, COORDINATE_LENGTH))
        val s = derInteger(raw.copyOfRange(COORDINATE_LENGTH, RAW_SIGNATURE_LENGTH))
        val body = r + s // en fazla 70 bayt → kısa biçim uzunluk yeterli
        return byteArrayOf(0x30, body.size.toByte()) + body
    }

    private fun derInteger(fixed: ByteArray): ByteArray {
        var start = 0
        while (start < fixed.size - 1 && fixed[start].toInt() == 0) start++
        var content = fixed.copyOfRange(start, fixed.size)
        if ((content[0].toInt() and 0x80) != 0) content = byteArrayOf(0x00) + content
        return byteArrayOf(0x02, content.size.toByte()) + content
    }

    private fun readLength(buf: ByteArray, pos: Int): Pair<Int, Int> {
        require(pos < buf.size) { "DER uzunluk alanı eksik." }
        val first = buf[pos].toInt() and 0xff
        if (first < 0x80) return Pair(first, pos + 1)
        val count = first and 0x7f
        require(count in 1..2 && pos + 1 + count <= buf.size) { "Desteklenmeyen DER uzunluk biçimi." }
        var len = 0
        for (i in 0 until count) len = (len shl 8) or (buf[pos + 1 + i].toInt() and 0xff)
        return Pair(len, pos + 1 + count)
    }

    private fun readInteger(buf: ByteArray, pos: Int): Pair<ByteArray, Int> {
        require(pos < buf.size && (buf[pos].toInt() and 0xff) == 0x02) { "DER INTEGER bekleniyordu." }
        val (len, start) = readLength(buf, pos + 1)
        require(len > 0 && start + len <= buf.size) { "DER INTEGER uzunluğu geçersiz." }
        return Pair(fixedLength(buf.copyOfRange(start, start + len)), start + len)
    }

    private const val HEX = "0123456789abcdef"
}
