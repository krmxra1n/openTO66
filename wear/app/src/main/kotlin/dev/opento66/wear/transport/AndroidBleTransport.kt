package dev.opento66.wear.transport

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import androidx.core.content.ContextCompat
import dev.opento66.wear.core.ble.BleLinkState
import dev.opento66.wear.core.ble.BleScanResult
import dev.opento66.wear.core.ble.BleTransport
import dev.opento66.wear.core.ble.BleTransportException
import dev.opento66.wear.core.ble.CarBluetooth
import dev.opento66.wear.core.ble.SmartAccessChar
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import java.util.UUID

/** Radyonun ekrana yansıyan hali. */
enum class BluetoothAvailability { Unknown, Ready, PoweredOff, Unauthorized, Unsupported }

/**
 * Android BluetoothGatt ile Smart Access taşıması. Yalnızca Write Request
 * (cevaplı) ve bildirim kullanır; hiçbir araç yazmasını tekrarlamaz.
 *
 * Her bağlantının kendi [Link] nesnesi (geri çağrı + bekleyenler) vardır; eski
 * bir GATT'ın geç gelen geri çağrısı `current` olmadığı için yenisine dokunamaz.
 * connectGatt'a Handler verilmez: geri çağrılar tek Binder nesnesine sırayla
 * gelir, bildirim sırası korunur.
 */
@SuppressLint("MissingPermission")
class AndroidBleTransport(context: Context) : BleTransport {
    private val appContext = context.applicationContext
    private val adapter: BluetoothAdapter? =
        appContext.getSystemService(BluetoothManager::class.java)?.adapter

    private val _linkState = MutableStateFlow(BleLinkState.Disconnected)
    override val linkState: StateFlow<BleLinkState> = _linkState.asStateFlow()

    private val _availability = MutableStateFlow(BluetoothAvailability.Unknown)
    val availability: StateFlow<BluetoothAvailability> = _availability.asStateFlow()

    /** GATT aynı anda tek işlem kabul eder. Bağlantı beklenirken tutulmaz. */
    private val gattMutex = Mutex()
    private val lock = Any()

    @Volatile
    private var current: Link? = null

    init {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                val state = intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)
                // Radyo kapanırken GATT geri çağrısı gelmeyebilir.
                if (state == BluetoothAdapter.STATE_TURNING_OFF || state == BluetoothAdapter.STATE_OFF) {
                    current?.let { close(it, "Bluetooth kapandı.", retryable = false) }
                }
                refreshAvailability()
            }
        }
        // Korumalı sistem yayını; Bluetooth süreci sistem UID'si olmadığından "exported" gerekir.
        ContextCompat.registerReceiver(
            appContext,
            receiver,
            IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED),
            ContextCompat.RECEIVER_EXPORTED,
        )
        refreshAvailability()
    }

    /** Araç eşleştirme kodu bekliyor mu? */
    val isPairing: Boolean
        get() = current?.gatt?.device?.bondState == BluetoothDevice.BOND_BONDING

    /** İzin değişikliği yayın yollamaz; ekrana dönünce elle tazelenir. */
    fun refreshAvailability() {
        _availability.value = when {
            adapter == null || !appContext.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE) ->
                BluetoothAvailability.Unsupported
            !hasPermissions(appContext) -> BluetoothAvailability.Unauthorized
            !adapter.isEnabled -> BluetoothAvailability.PoweredOff
            else -> BluetoothAvailability.Ready
        }
    }

    override fun scan(devicePrefix: String): Flow<BleScanResult> = callbackFlow {
        val scanner = readyAdapter().bluetoothLeScanner
            ?: throw BleTransportException("Bluetooth tarayıcısı kullanılamıyor.", retryable = false)
        val wanted = devicePrefix.trimEnd()
        val callback = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                val device = result.device ?: return
                // Ad çoğu zaman tarama yanıtında gelir; sondaki boşluk kırpılmış olabilir.
                val name = result.scanRecord?.deviceName ?: device.name ?: return
                if (!name.trimEnd().startsWith(wanted)) return
                trySend(BleScanResult(device.address, name, result.rssi))
            }

            override fun onScanFailed(errorCode: Int) {
                close(BleTransportException("Bluetooth taraması başlatılamadı ($errorCode)."))
            }
        }
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        try {
            scanner.startScan(null, settings, callback)
        } catch (_: SecurityException) {
            throw BleTransportException("Bluetooth izni verilmedi.", retryable = false)
        }
        awaitClose {
            // Radyo kapandıysa stopScan hata atar.
            runCatching { scanner.stopScan(callback) }
        }
    }

    /**
     * [timeoutMs] null ise istek sistemde açık kalır (autoConnect) ve araç menzile
     * girince tamamlanır. İptal edilirse GATT kapatılır.
     */
    override suspend fun connect(deviceId: String, timeoutMs: Long?) {
        val device: BluetoothDevice = try {
            readyAdapter().getRemoteDevice(deviceId)
        } catch (_: IllegalArgumentException) {
            throw BleTransportException("Geçersiz araç adresi.", retryable = false)
        }
        val link = Link()
        current?.let { close(it, "Yeni bağlantı nedeniyle kapatıldı.") }
        synchronized(lock) {
            current = link
            _linkState.value = BleLinkState.Connecting
        }
        var connected = false
        try {
            val gatt = try {
                device.connectGatt(appContext, timeoutMs == null, link, BluetoothDevice.TRANSPORT_LE)
            } catch (_: SecurityException) {
                throw BleTransportException("Bluetooth izni verilmedi.", retryable = false)
            } ?: throw BleTransportException("GATT bağlantısı açılamadı.")
            // Geri çağrı connectGatt dönmeden bağlantıyı kapatmış olabilir.
            val stale = synchronized(lock) {
                if (current === link) link.gatt = gatt
                current !== link
            }
            if (stale) gatt.close()

            if (timeoutMs == null) {
                link.connected.await()
            } else {
                withTimeoutOrNull(timeoutMs) { link.connected.await() }
                    ?: throw BleTransportException("Bağlantı zaman aşımı.")
            }
            gatt.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH)
            connected = true
        } finally {
            if (!connected) close(link, "Bağlantı kurulamadı.")
        }
    }

    override suspend fun discoverServices(car: CarBluetooth): Unit = gattMutex.withLock {
        val link = connectedLink()
        link.car = car
        val status = link.perform(Op.Services, SERVICES_MS, "GATT servis keşfi") { it.discoverServices() }
        if (status != BluetoothGatt.GATT_SUCCESS) {
            throw BleTransportException("GATT servis keşfi başarısız ($status).")
        }
        SmartAccessChar.entries.forEach { link.characteristic(it) }
    }

    override suspend fun requestMtu(mtu: Int): Int = gattMutex.withLock {
        val link = connectedLink()
        val status = link.perform(Op.Mtu, MTU_MS, "MTU pazarlığı") { it.requestMtu(mtu) }
        if (status != BluetoothGatt.GATT_SUCCESS) {
            throw BleTransportException("MTU pazarlığı başarısız ($status).")
        }
        link.mtu
    }

    /**
     * İlk bağlantıda araç eşleştirme kodu ister; yetki hatası [timeoutMs] dolana
     * kadar denemeyi bitirmez. Eşleşme tamamlanınca CCCD bir kez daha yazılır
     * (bu bir araç komutu değildir).
     */
    override suspend fun subscribe(characteristic: SmartAccessChar, timeoutMs: Long): Flow<ByteArray> =
        gattMutex.withLock {
            val link = connectedLink()
            if (characteristic !in link.notifying) {
                val deadline = SystemClock.elapsedRealtime() + timeoutMs
                fun left() = (deadline - SystemClock.elapsedRealtime()).coerceAtLeast(1)
                if (link.device().bondState == BluetoothDevice.BOND_BONDING) awaitBond(link, deadline)
                var status = link.writeCccd(characteristic, true, left())
                if (status in AUTH_ERRORS) {
                    if (link.device().bondState == BluetoothDevice.BOND_NONE) link.device().createBond()
                    awaitBond(link, deadline)
                    status = link.writeCccd(characteristic, true, left())
                }
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    throw BleTransportException("Bildirim aboneliği başarısız ($status).")
                }
                link.notifying += characteristic
            }
            link.notifications.getValue(characteristic).asSharedFlow()
        }

    override suspend fun setNotifying(characteristic: SmartAccessChar, enabled: Boolean): Unit =
        gattMutex.withLock {
            val link = connectedLink()
            if ((characteristic in link.notifying) == enabled) return@withLock
            val status = link.writeCccd(characteristic, enabled, NOTIFY_MS)
            if (status != BluetoothGatt.GATT_SUCCESS) {
                throw BleTransportException("Bildirim değiştirilemedi ($status).")
            }
            if (enabled) link.notifying += characteristic else link.notifying -= characteristic
            // Durum akışı durunca el sıkışmanın hızlı aralığına gerek kalmaz (pil).
            if (characteristic == SmartAccessChar.Status) {
                link.gatt?.requestConnectionPriority(
                    if (enabled) {
                        BluetoothGatt.CONNECTION_PRIORITY_BALANCED
                    } else {
                        BluetoothGatt.CONNECTION_PRIORITY_LOW_POWER
                    },
                )
            }
        }

    /** ATT_MTU-3'ten uzun paketi yığın kendisi "long write" olarak yollar. */
    override suspend fun writeRequest(characteristic: SmartAccessChar, value: ByteArray): Unit =
        gattMutex.withLock {
            val link = connectedLink()
            val target = link.characteristic(characteristic)
            val pending = Pending(Op.Write)
            link.pending = pending
            try {
                val gatt = link.requireGatt()
                val started = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    gatt.writeCharacteristic(target, value, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) ==
                        BluetoothStatusCodes.SUCCESS
                } else {
                    @Suppress("DEPRECATION")
                    run {
                        target.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
                        target.value = value
                        gatt.writeCharacteristic(target)
                    }
                }
                if (!started) {
                    pending.result.cancel()
                    throw BleTransportException("GATT yazma başlatılamadı.")
                }
                var status = withTimeoutOrNull(WRITE_MS) { pending.result.await() }
                // Eşleştirme sürerken yanıt gecikir; yazma tekrarlanmaz, yalnızca beklenir.
                if (status == null && gatt.device.bondState == BluetoothDevice.BOND_BONDING) {
                    status = withTimeoutOrNull(BONDING_MS) { pending.result.await() }
                }
                if (status == null) throw BleTransportException("GATT yazma zaman aşımı.")
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    throw BleTransportException("GATT yazma başarısız ($status).")
                }
            } finally {
                link.pending = null
                // Yanıtı bilinmeyen yazmadan sonra bağlantı kullanılamaz: geç gelen
                // onay bir sonraki yazmaya sayılabilirdi.
                if (!pending.result.isCompleted) close(link, "GATT yazma tamamlanmadı.")
            }
        }

    override suspend fun disconnect() {
        current?.let { close(it, "Bağlantı kapatıldı.") }
    }

    private fun close(link: Link, reason: String, retryable: Boolean = true) {
        val gatt = synchronized(lock) {
            if (current !== link) return
            current = null
            _linkState.value = BleLinkState.Disconnected
            link.gatt.also { link.gatt = null }
        }
        val error = BleTransportException(reason, retryable)
        link.connected.completeExceptionally(error)
        link.pending?.result?.completeExceptionally(error)
        if (gatt != null) {
            // Radyo kapalıyken bu çağrılar hata atabilir.
            runCatching { gatt.disconnect() }
            runCatching { gatt.close() }
        }
    }

    private fun connectedLink(): Link {
        val link = current
        if (link == null || _linkState.value != BleLinkState.Connected) {
            throw BleTransportException("BLE bağlantısı hazır değil.")
        }
        return link
    }

    private suspend fun awaitBond(link: Link, deadline: Long) {
        val device = link.device()
        var bonding = false
        while (SystemClock.elapsedRealtime() < deadline) {
            if (current !== link) throw BleTransportException("Bağlantı koptu.")
            when (device.bondState) {
                BluetoothDevice.BOND_BONDED -> return
                BluetoothDevice.BOND_BONDING -> bonding = true
                // Başlayıp geri dönen eşleştirme reddedilmiştir.
                else -> if (bonding) break
            }
            delay(BOND_POLL_MS)
        }
        throw BleTransportException("Eşleştirme tamamlanmadı.")
    }

    private fun readyAdapter(): BluetoothAdapter {
        if (!hasPermissions(appContext)) throw BleTransportException("Bluetooth izni verilmedi.", retryable = false)
        val a = adapter ?: throw BleTransportException("Bu cihazda Bluetooth yok.", retryable = false)
        if (!a.isEnabled) throw BleTransportException("Bluetooth kapalı.", retryable = false)
        return a
    }

    private enum class Op { Services, Mtu, Write, Descriptor }

    private class Pending(val op: Op) {
        /** GATT durum kodu. */
        val result = CompletableDeferred<Int>()
    }

    private inner class Link : BluetoothGattCallback() {
        @Volatile
        var gatt: BluetoothGatt? = null

        @Volatile
        var pending: Pending? = null

        @Volatile
        var mtu = 0

        /** Servis keşfinden önce verilir; bildirimler buna göre ayrılır. */
        @Volatile
        var car: CarBluetooth? = null
        val connected = CompletableDeferred<Unit>()
        val notifying = mutableSetOf<SmartAccessChar>()

        // Abonelik onayından hemen sonra gelen bildirim kaybolmasın diye tekrar tamponu.
        val notifications = SmartAccessChar.entries.associateWith {
            MutableSharedFlow<ByteArray>(replay = 16, extraBufferCapacity = 64)
        }

        fun requireGatt(): BluetoothGatt = gatt ?: throw BleTransportException("BLE bağlantısı yok.")

        fun device(): BluetoothDevice = requireGatt().device

        fun characteristic(type: SmartAccessChar): BluetoothGattCharacteristic {
            val ids = car ?: throw BleTransportException("GATT servisleri henüz okunmadı.")
            return requireGatt().getService(UUID.fromString(ids.service))
                ?.getCharacteristic(UUID.fromString(ids.characteristic(type)))
                ?: throw BleTransportException(
                    "Smart Access GATT servisi/karakteristikleri bulunamadı.",
                    retryable = false,
                )
        }

        suspend fun perform(op: Op, timeoutMs: Long, what: String, start: (BluetoothGatt) -> Boolean): Int {
            val request = Pending(op)
            pending = request
            try {
                if (!start(requireGatt())) throw BleTransportException("$what başlatılamadı.")
                return withTimeoutOrNull(timeoutMs) { request.result.await() }
                    ?: throw BleTransportException("$what zaman aşımı.")
            } finally {
                pending = null
            }
        }

        suspend fun writeCccd(type: SmartAccessChar, enabled: Boolean, timeoutMs: Long): Int {
            val target = characteristic(type)
            if (!requireGatt().setCharacteristicNotification(target, enabled)) {
                throw BleTransportException("Bildirim aboneliği değiştirilemedi.")
            }
            val descriptor = target.getDescriptor(CCCD_UUID)
                ?: throw BleTransportException("Bildirim descriptor'ı bulunamadı.")
            val value = if (enabled) {
                BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            } else {
                BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
            }
            return perform(Op.Descriptor, timeoutMs, "Bildirim aboneliği") { gatt ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    gatt.writeDescriptor(descriptor, value) == BluetoothStatusCodes.SUCCESS
                } else {
                    @Suppress("DEPRECATION")
                    run {
                        descriptor.value = value
                        gatt.writeDescriptor(descriptor)
                    }
                }
            }
        }

        private fun finish(op: Op, status: Int) {
            if (current !== this) return
            pending?.takeIf { it.op == op }?.result?.complete(status)
        }

        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS) {
                synchronized(lock) {
                    if (current !== this) return
                    _linkState.value = BleLinkState.Connected
                }
                connected.complete(Unit)
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED || status != BluetoothGatt.GATT_SUCCESS) {
                close(this, if (status == BluetoothGatt.GATT_SUCCESS) "Bağlantı koptu." else "GATT bağlantı hatası ($status).")
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) = finish(Op.Services, status)

        override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) {
            this.mtu = mtu
            finish(Op.Mtu, status)
        }

        override fun onCharacteristicWrite(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            status: Int,
        ) = finish(Op.Write, status)

        override fun onDescriptorWrite(g: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) =
            finish(Op.Descriptor, status)

        override fun onCharacteristicChanged(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
        ) = dispatch(characteristic, value)

        @Deprecated("Deprecated in Java")
        override fun onCharacteristicChanged(g: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            @Suppress("DEPRECATION")
            dispatch(characteristic, characteristic.value ?: return)
        }

        private fun dispatch(characteristic: BluetoothGattCharacteristic, value: ByteArray) {
            if (current !== this) return
            val ids = car ?: return
            val uuid = characteristic.uuid.toString().lowercase()
            val type = SmartAccessChar.entries.firstOrNull { ids.characteristic(it) == uuid } ?: return
            notifications.getValue(type).tryEmit(value.copyOf())
        }
    }

    companion object {
        private val CCCD_UUID: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

        /** GATT_INSUFFICIENT_AUTHENTICATION / AUTHORIZATION / ENCRYPTION ve 0x89 (AUTH_FAIL). */
        private val AUTH_ERRORS = setOf(5, 8, 15, 137)
        private const val SERVICES_MS = 10_000L
        private const val MTU_MS = 5_000L
        private const val NOTIFY_MS = 2_000L
        private const val WRITE_MS = 6_000L
        private const val BONDING_MS = 45_000L
        private const val BOND_POLL_MS = 250L

        /** Çalışma zamanında istenen izinler. Android 11'de tarama konum izni ister. */
        fun runtimePermissions(): Array<String> =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
            } else {
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
            }

        fun hasPermissions(context: Context): Boolean = runtimePermissions().all {
            ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
        }
    }
}
