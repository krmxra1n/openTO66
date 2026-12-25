package dev.opento66.wear.core.controller

import dev.opento66.wear.core.FakeWatchKeyStore
import dev.opento66.wear.core.FakeWatchLink
import dev.opento66.wear.core.InMemoryBlobStore
import dev.opento66.wear.core.ble.BleScanResult
import dev.opento66.wear.core.ble.CarCommand
import dev.opento66.wear.core.ble.CommandApproval
import dev.opento66.wear.core.ble.SimulatedCar
import dev.opento66.wear.core.ble.SmartAccessController
import dev.opento66.wear.core.ble.SmartAccessState
import dev.opento66.wear.core.ble.TEST_BLUETOOTH
import dev.opento66.wear.core.ble.eventually
import dev.opento66.wear.core.ble.virtualClock
import dev.opento66.wear.core.certificateMessage
import dev.opento66.wear.core.initialContext
import dev.opento66.wear.core.keystore.WatchSigner
import dev.opento66.wear.core.presentation.WatchTexts
import dev.opento66.wear.core.storage.WatchStateStore
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Telefon bir kez kurduktan sonra saat, telefon ve internet olmadan da araç anahtarıdır. */
@OptIn(ExperimentalCoroutinesApi::class)
class OfflineTest {
    @Test
    fun `restarted watch finds and unlocks the car without the phone`() = runTest {
        val blobs = InMemoryBlobStore()
        val keys = FakeWatchKeyStore()
        val phone = FakeWatchLink(WatchLinkStatus.Connected)
        val setup = WatchController(phone, keys, WatchStateStore(blobs), this)
        setup.start()
        phone.started.await()
        runCurrent()
        phone.emit(initialContext())
        phone.emit(certificateMessage())
        runCurrent()
        assertEquals(WatchCertificateStatus.Available, setup.state.value.certificateStatus)
        setup.stop()

        // Saat yeniden açıldı; telefon yok, hiçbir mesaj gelmiyor.
        val nobody = FakeWatchLink(WatchLinkStatus.Disconnected)
        val watch = WatchController(nobody, keys, WatchStateStore(blobs), this)
        watch.start()
        nobody.started.await()
        runCurrent()
        assertNull(WatchTexts.keyObstacle(watch.state.value))

        val car = SimulatedCar()
        car.fake.scanResults += BleScanResult("car-1", "Example Car 1", -50)
        val key = SmartAccessController(
            transport = car.fake,
            signer = WatchSigner { car.watch.sign(it) },
            certificateProvider = { watch.activeCertificate() },
            bluetoothProvider = { watch.carBluetooth() },
            parentScope = backgroundScope,
            clock = virtualClock(),
        )
        val connected = backgroundScope.async { key.connect() }
        eventually("el sıkışma") { key.state.value == SmartAccessState.Handshaking }
        car.requestCertificate()
        connected.await()
        assertEquals(listOf(TEST_BLUETOOTH), car.fake.discovered)
        val result = key.sendCommand(
            CarCommand.DoorOpen.code,
            CommandApproval(userConfirmed = true, safeConditionConfirmed = true),
        )
        assertEquals(CarCommand.DoorOpen, result.command)
        assertTrue(nobody.sent.isEmpty(), "telefona hiçbir şey sorulmadı")

        key.close()
        watch.stop()
    }
}
