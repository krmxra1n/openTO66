package dev.opento66.wear.core.controller

import dev.opento66.wear.core.FakeWatchKeyStore
import dev.opento66.wear.core.FakeWatchLink
import dev.opento66.wear.core.InMemoryBlobStore
import dev.opento66.wear.core.ble.RememberedCar
import dev.opento66.wear.core.ble.TEST_BLUETOOTH
import dev.opento66.wear.core.model.WatchClimate
import dev.opento66.wear.core.TEST_PUBLIC_KEY
import dev.opento66.wear.core.certificateMessage
import dev.opento66.wear.core.initialContext
import dev.opento66.wear.core.model.WatchTokens
import dev.opento66.wear.core.model.WatchVehicleData
import dev.opento66.wear.core.protocol.WatchMessageType
import dev.opento66.wear.core.protocol.WireMessage
import dev.opento66.wear.core.storage.PersistedWatchState
import dev.opento66.wear.core.storage.WatchStateStore
import dev.opento66.wear.core.tokenMap
import dev.opento66.wear.core.validCertificateBase64
import dev.opento66.wear.core.vehicleMap
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
class WatchControllerTest {
    private suspend fun TestScope.start(
        controller: WatchController,
        link: FakeWatchLink,
    ) {
        controller.start()
        link.started.await()
        runCurrent()
    }

    private fun TestScope.newController(
        link: FakeWatchLink,
        keys: FakeWatchKeyStore = FakeWatchKeyStore(),
        blobs: InMemoryBlobStore = InMemoryBlobStore(),
        nowMs: Long = 1_700_000_000_000L,
    ): Triple<WatchController, WatchStateStore, FakeWatchKeyStore> {
        val store = WatchStateStore(blobs)
        val controller = WatchController(
            link = link,
            keys = keys,
            store = store,
            parentScope = this,
            clock = { nowMs },
        )
        return Triple(controller, store, keys)
    }

    @Test
    fun `session-less watch generates key but does not publish it`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val (controller, _, keys) = newController(link)
        start(controller, link)

        val s = controller.state.first { it.link == WatchLinkStatus.Connected && it.keyReady }
        assertFalse(s.hasSession)
        assertEquals(WatchCertificateStatus.None, s.certificateStatus)
        assertTrue(link.pubKeyRequests.isEmpty())
        assertEquals(1, keys.generated)
        controller.stop()
    }

    @Test
    fun `initial context persists session and announces key exactly once`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val blobs = InMemoryBlobStore()
        val (controller, store, keys) = newController(link, blobs = blobs)
        start(controller, link)
        val initialNoticeId = controller.state.value.noticeId

        link.emit(initialContext())
        runCurrent()
        val s = controller.state.first {
            it.hasSession && it.certificateStatus == WatchCertificateStatus.Requesting
        }
        assertEquals(79, s.vehicle?.batteryPercent)
        assertEquals(1_700_000_000_000L, s.lastUpdatedAtMs)
        assertEquals(WatchNotice.SessionUpdated, s.notice)
        assertTrue(s.noticeId > initialNoticeId)

        val pubKey = link.pubKeyRequests.single()
        assertEquals(TEST_PUBLIC_KEY, pubKey.pubKey)
        assertEquals(WatchMessageType.WatchPublishPubKey, pubKey.type)
        val persisted = assertNotNull(store.load())
        assertEquals("test-access-token", persisted.tokens?.accessToken)
        assertEquals("user-123", persisted.accountId)
        assertEquals(79, persisted.vehicle?.batteryPercent)
        assertTrue(keys.present)
        // UI state'inin string hali sır taşımamalı.
        assertFalse(controller.state.value.toString().contains("test-access-token"))
        controller.stop()
    }

    @Test
    fun `valid certificate is stored and never exposed in UI state`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val blobs = InMemoryBlobStore()
        val (controller, store, _) = newController(link, blobs = blobs)
        start(controller, link)
        link.emit(initialContext())
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Requesting }

        val cert = validCertificateBase64()
        link.emit(certificateMessage(cert))
        runCurrent()
        val s = controller.state.first { it.certificateStatus == WatchCertificateStatus.Available }
        assertEquals(WatchNotice.CertificateAvailable, s.notice)
        val persisted = assertNotNull(store.load())
        assertEquals(cert, persisted.certificateBase64)
        assertEquals(TEST_PUBLIC_KEY, persisted.certificatePublicKeyHex)
        assertEquals(1, link.pubKeyRequests.size)
        assertFalse(controller.state.value.toString().contains(cert))

        // Sertifika geldikten sonra otomatik yeniden ilan yok.
        controller.retryCertificate()
        runCurrent()
        assertEquals(1, link.pubKeyRequests.size)
        assertEquals(WatchCertificateStatus.Available, controller.state.value.certificateStatus)
        controller.stop()
    }

    @Test
    fun `initial context can carry the certificate alongside session`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val (controller, store, _) = newController(link)
        start(controller, link)
        val cert = validCertificateBase64()
        link.emit(initialContext().copy(certificateBase64 = cert))
        runCurrent()
        val s = controller.state.first {
            it.hasSession && it.certificateStatus == WatchCertificateStatus.Available
        }
        assertEquals(WatchNotice.CertificateAvailable, s.notice)
        assertEquals(cert, store.load()?.certificateBase64)
        assertTrue(link.pubKeyRequests.isEmpty())
        controller.stop()
    }

    @Test
    fun `invalid certificate does not erase an existing valid certificate`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val blobs = InMemoryBlobStore()
        val (controller, store, _) = newController(link, blobs = blobs)
        start(controller, link)
        link.emit(initialContext())
        runCurrent()
        val cert = validCertificateBase64()
        link.emit(certificateMessage(cert))
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Available }
        val noticeId = controller.state.value.noticeId

        link.emit(certificateMessage("AA=="))
        runCurrent()
        val s = controller.state.first { it.notice == WatchNotice.CertificateRejected }
        assertEquals(WatchCertificateStatus.Available, s.certificateStatus)
        assertTrue(s.noticeId > noticeId)
        assertEquals(cert, store.load()?.certificateBase64)
        assertEquals(1, link.pubKeyRequests.size)
        controller.stop()
    }

    @Test
    fun `certificate for a different public key is rejected`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val blobs = InMemoryBlobStore()
        val (controller, store, _) = newController(link, blobs = blobs)
        start(controller, link)
        link.emit(initialContext())
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Requesting }
        val foreignCert = validCertificateBase64("04" + "cd".repeat(64))

        link.emit(certificateMessage(foreignCert))
        runCurrent()
        val s = controller.state.first { it.notice == WatchNotice.CertificateRejected }
        assertEquals(WatchCertificateStatus.Failed, s.certificateStatus)
        assertNull(store.load()?.certificateBase64)
        assertEquals(1, link.pubKeyRequests.size)
        controller.stop()
    }

    @Test
    fun `jwt message updates only credentials and keeps vehicle data`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val blobs = InMemoryBlobStore()
        val (controller, store, _) = newController(link, blobs = blobs)
        start(controller, link)
        link.emit(initialContext())
        runCurrent()
        link.emit(certificateMessage())
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Available }

        link.emit(
            WireMessage(
                type = WatchMessageType.Jwt,
                accountId = "user-456",
                jwtData = tokenMap(access = "new-access", refresh = "new-refresh"),
            )
        )
        runCurrent()
        val persisted = assertNotNull(store.load())
        assertEquals("new-access", persisted.tokens?.accessToken)
        assertEquals("new-refresh", persisted.tokens?.refreshToken)
        assertEquals("user-456", persisted.accountId)
        assertEquals(79, persisted.vehicle?.batteryPercent)
        assertEquals(79, controller.state.value.vehicle?.batteryPercent)
        assertEquals(WatchCertificateStatus.Available, controller.state.value.certificateStatus)
        assertEquals(1, link.pubKeyRequests.size)
        controller.stop()
    }

    @Test
    fun `sign out context wipes session vehicle and certificate but keeps hardware key`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val blobs = InMemoryBlobStore()
        val keys = FakeWatchKeyStore()
        val (controller, store, _) = newController(link, keys = keys, blobs = blobs)
        start(controller, link)
        link.emit(initialContext())
        runCurrent()
        link.emit(certificateMessage())
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Available }

        link.setContext(WireMessage(WatchMessageType.SignOutContext))
        runCurrent()
        val s = controller.state.first {
            !it.hasSession && it.vehicle == null && it.notice == WatchNotice.SignedOut
        }
        assertEquals(WatchCertificateStatus.None, s.certificateStatus)
        assertNull(s.lastUpdatedAtMs)
        assertNull(store.load())
        assertTrue(keys.present)
        assertEquals(1, link.pubKeyRequests.size) // Yeni oturum yokken ilan yok.
        controller.stop()
    }

    @Test
    fun `incoming delete car data clears and unsupported actions never send commands`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val (controller, _, _) = newController(link)
        start(controller, link)
        link.emit(WireMessage(WatchMessageType.Action1))
        runCurrent()
        val unsupported = controller.state.first { it.notice == WatchNotice.UnsupportedMessage }
        assertTrue(link.sent.isEmpty())
        assertEquals(WatchCertificateStatus.None, unsupported.certificateStatus)

        link.emit(initialContext())
        runCurrent()
        controller.state.first { it.hasSession }
        val sentBefore = link.sent.size
        link.emit(WireMessage(WatchMessageType.DeleteCarData))
        runCurrent()
        val wiped = controller.state.first { it.notice == WatchNotice.DataDeleted }
        assertFalse(wiped.hasSession)
        assertNull(wiped.vehicle)
        // Gelen silme mesajı araç komutuna veya ek bir mesaja dönüşmez.
        assertEquals(sentBefore, link.sent.size)
        controller.stop()
    }

    @Test
    fun `refresh request sets refreshing and next context replaces vehicle`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val (controller, store, _) = newController(link)
        start(controller, link)
        link.emit(initialContext())
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Requesting }

        controller.requestRefresh()
        runCurrent()
        val s = controller.state.first { it.refreshing }
        assertTrue(link.sent.any { it.type == WatchMessageType.RefreshDeviceInfo })
        assertEquals(79, s.vehicle?.batteryPercent)

        link.setContext(initialContext(access = "second-access", batteryPercent = 65))
        runCurrent()
        val next = controller.state.first {
            !it.refreshing && it.vehicle?.batteryPercent == 65 && it.notice == WatchNotice.SessionUpdated
        }
        assertFalse(next.refreshing)
        assertEquals("second-access", store.load()?.tokens?.accessToken)
        assertEquals(1, link.pubKeyRequests.size)
        controller.stop()
    }

    @Test
    fun `jwt and delete requests use the right numeric message types`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val (controller, _, _) = newController(link)
        start(controller, link)
        link.emit(initialContext())
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Requesting }

        controller.requestJwt()
        runCurrent()
        val jwtRequest = link.sent.last()
        assertEquals(WatchMessageType.Jwt, jwtRequest.type)
        assertEquals(2, jwtRequest.toWireMap()["type"])
        assertNull(jwtRequest.jwtData)

        controller.requestDeleteCarData()
        runCurrent()
        val deleteRequest = link.sent.last()
        assertEquals(WatchMessageType.DeleteCarData, deleteRequest.type)
        assertEquals(6, deleteRequest.toWireMap()["type"])
        // Telefondan onay gelmeden oturum silinmez.
        assertTrue(controller.state.value.hasSession)

        link.emit(WireMessage(WatchMessageType.DeleteCarData))
        runCurrent()
        val wiped = controller.state.first { it.notice == WatchNotice.DataDeleted }
        assertFalse(wiped.hasSession)
        controller.stop()
    }

    @Test
    fun `reconnect re-announces key only while certificate is missing`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val (controller, _, _) = newController(link)
        start(controller, link)
        link.emit(initialContext())
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Requesting }
        assertEquals(1, link.pubKeyRequests.size)

        link.setLink(WatchLinkStatus.Disconnected)
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.None }
        link.setLink(WatchLinkStatus.Connected)
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Requesting }
        assertEquals(2, link.pubKeyRequests.size)

        link.emit(certificateMessage())
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Available }
        link.setLink(WatchLinkStatus.Disconnected)
        runCurrent()
        link.setLink(WatchLinkStatus.Connected)
        runCurrent()
        controller.state.first { it.link == WatchLinkStatus.Connected }
        assertEquals(2, link.pubKeyRequests.size)
        assertEquals(WatchCertificateStatus.Available, controller.state.value.certificateStatus)
        controller.stop()
    }

    @Test
    fun `persisted session with matching certificate does not reannounce on restart`() = runTest {
        val blobs = InMemoryBlobStore()
        val store = WatchStateStore(blobs)
        val cert = validCertificateBase64()
        store.save(
            PersistedWatchState(
                accountId = "user-123",
                tokens = WatchTokens("old-access", "old-refresh", 1L, "Bearer"),
                vehicle = WatchVehicleData.fromWire(vehicleMap(51)),
                certificateBase64 = cert,
                certificatePublicKeyHex = TEST_PUBLIC_KEY,
            )
        )
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val keys = FakeWatchKeyStore(present = true)
        val controller = WatchController(
            link = link,
            keys = keys,
            store = store,
            parentScope = this,
            clock = { 1L },
        )
        start(controller, link)
        val s = controller.state.first {
            it.link == WatchLinkStatus.Connected && it.hasSession && it.keyReady
        }
        assertEquals(WatchCertificateStatus.Available, s.certificateStatus)
        assertEquals(51, s.vehicle?.batteryPercent)
        assertTrue(link.pubKeyRequests.isEmpty())
        assertEquals(0, keys.generated)
        controller.stop()
    }

    @Test
    fun `persisted session without certificate announces key after connecting`() = runTest {
        val blobs = InMemoryBlobStore()
        val store = WatchStateStore(blobs)
        store.save(
            PersistedWatchState(
                accountId = "user-123",
                tokens = WatchTokens("old-access", "old-refresh", 1L, "Bearer"),
                vehicle = WatchVehicleData.fromWire(vehicleMap(50)),
            )
        )
        val link = FakeWatchLink(WatchLinkStatus.Disconnected)
        val keys = FakeWatchKeyStore(present = true)
        val controller = WatchController(link, keys, store, this, clock = { 1L })
        start(controller, link)
        controller.state.first { it.keyReady && it.hasSession && it.link == WatchLinkStatus.Disconnected }
        assertTrue(link.pubKeyRequests.isEmpty())

        link.setLink(WatchLinkStatus.Connected)
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Requesting }
        assertEquals(1, link.pubKeyRequests.size)
        assertEquals(TEST_PUBLIC_KEY, link.pubKeyRequests.single().pubKey)
        controller.stop()
    }

    @Test
    fun `certificate bound to a different old key is discarded and key is reannounced`() = runTest {
        val blobs = InMemoryBlobStore()
        val store = WatchStateStore(blobs)
        store.save(
            PersistedWatchState(
                accountId = "user-123",
                tokens = WatchTokens("old-access", "old-refresh", 1L, "Bearer"),
                vehicle = WatchVehicleData.fromWire(vehicleMap(50)),
                certificateBase64 = validCertificateBase64(),
                certificatePublicKeyHex = "04" + "cd".repeat(64),
            )
        )
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val keys = FakeWatchKeyStore(present = true)
        val controller = WatchController(link, keys, store, this, clock = { 1L })
        start(controller, link)
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Requesting }
        assertNull(store.load()?.certificateBase64)
        assertEquals(1, link.pubKeyRequests.size)
        controller.stop()
    }

    @Test
    fun `persisted certificate without a session is discarded`() = runTest {
        val blobs = InMemoryBlobStore()
        val store = WatchStateStore(blobs)
        store.save(
            PersistedWatchState(
                certificateBase64 = validCertificateBase64(),
                certificatePublicKeyHex = TEST_PUBLIC_KEY,
            )
        )
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val keys = FakeWatchKeyStore(present = true)
        val controller = WatchController(link, keys, store, this, clock = { 1L })
        start(controller, link)
        controller.state.first { it.keyReady && it.link == WatchLinkStatus.Connected }
        runCurrent()
        assertFalse(controller.state.value.hasSession)
        assertEquals(WatchCertificateStatus.None, controller.state.value.certificateStatus)
        assertNull(store.load()?.certificateBase64)
        assertTrue(link.pubKeyRequests.isEmpty())
        controller.stop()
    }

    @Test
    fun `key generation failure is a safe state and never publishes`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val keys = FakeWatchKeyStore(fail = true)
        val (controller, _, _) = newController(link, keys = keys)
        start(controller, link)
        val s = controller.state.first { it.notice == WatchNotice.KeyUnavailable }
        assertFalse(s.keyReady)
        assertTrue(link.pubKeyRequests.isEmpty())

        link.emit(initialContext())
        runCurrent()
        controller.state.first { it.hasSession }
        assertTrue(link.pubKeyRequests.isEmpty())
        controller.stop()
    }

    @Test
    fun `send failure marks certificate failed and retry can recover`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val (controller, _, _) = newController(link)
        start(controller, link)
        link.sendFailure = true
        link.emit(initialContext())
        runCurrent()
        val failed = controller.state.first {
            it.certificateStatus == WatchCertificateStatus.Failed && it.notice == WatchNotice.SendFailed
        }
        assertTrue(failed.hasSession)
        assertTrue(link.pubKeyRequests.isEmpty())

        link.sendFailure = false
        controller.retryCertificate()
        runCurrent()
        controller.state.first { it.certificateStatus == WatchCertificateStatus.Requesting }
        assertEquals(1, link.pubKeyRequests.size)
        controller.stop()
    }

    @Test
    fun `storage failure is reported but session remains usable in memory`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val blobs = InMemoryBlobStore().apply { failWrites = true }
        val (controller, _, _) = newController(link, blobs = blobs)
        start(controller, link)
        link.emit(initialContext())
        runCurrent()
        val s = controller.state.first {
            it.notice == WatchNotice.StorageFailed && it.hasSession
        }
        assertEquals(79, s.vehicle?.batteryPercent)
        assertEquals(WatchCertificateStatus.Requesting, s.certificateStatus)
        assertFalse(s.toString().contains("test-access-token"))
        controller.stop()
    }

    @Test
    fun `stop cancels collectors and link shutdown is called once`() = runTest {
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val (controller, _, _) = newController(link)
        start(controller, link)
        assertEquals(1, link.startCallCount)
        controller.stop()
        assertEquals(1, link.stopCallCount)
        // Durdurulan denetleyici artık yeni istek göndermez.
        controller.requestJwt()
        runCurrent()
        assertTrue(link.sent.isEmpty())
    }

    private class Rig(
        val link: FakeWatchLink,
        val store: WatchStateStore,
        val controller: WatchController,
    ) {
        val ui: WatchUiState get() = controller.state.value
    }

    /** Başlatır, gövdeyi sanal zamanda çalıştırır ve durdurur. */
    private fun rig(
        keys: FakeWatchKeyStore = FakeWatchKeyStore(),
        saved: PersistedWatchState? = null,
        body: suspend TestScope.(Rig) -> Unit,
    ) = runTest {
        val store = WatchStateStore(InMemoryBlobStore())
        saved?.let { store.save(it) }
        val link = FakeWatchLink(WatchLinkStatus.Connected)
        val controller = WatchController(link, keys, store, this, clock = { 1_700_000_000_000L })
        start(controller, link)
        body(Rig(link, store, controller))
        controller.stop()
    }

    private suspend fun TestScope.receive(rig: Rig, message: WireMessage) {
        rig.link.emit(message)
        runCurrent()
    }

    private fun TestScope.pass(ms: Long) {
        advanceTimeBy(ms)
        runCurrent()
    }

    private fun climateMessage(vararg fields: Pair<String, Any>) =
        WireMessage(WatchMessageType.Climate, climate = hashMapOf(*fields))

    @Test
    fun `same certificate repeated does not repeat the notice`() = rig { rig ->
        receive(rig, initialContext())
        receive(rig, certificateMessage())
        val before = rig.ui.noticeId
        receive(rig, certificateMessage(" " + validCertificateBase64() + "\n"))
        assertEquals(before, rig.ui.noticeId)
        assertEquals(WatchCertificateStatus.Available, rig.ui.certificateStatus)
        assertNotNull(rig.controller.activeCertificate())
    }

    @Test
    fun `sign out forgets the pinned car key and the remembered car`() = rig { rig ->
        val car = RememberedCar("car-1", "Example Car 1")
        rig.controller.rememberCar(car)
        assertNull(rig.controller.rememberedCar(), "oturum yokken araç saklanmaz")

        receive(rig, initialContext())
        rig.controller.rememberCar(car)
        rig.controller.recordSamPublicKey(SAM_KEY)
        runCurrent()
        assertEquals(car, rig.controller.rememberedCar())
        assertEquals(car, rig.store.load()?.car)
        assertContentEquals(SAM_KEY, rig.controller.samPublicKeyForBle())

        receive(rig, WireMessage(WatchMessageType.SignOutContext))
        assertNull(rig.controller.rememberedCar())
        assertNull(rig.controller.samPublicKeyForBle())
        assertNull(rig.store.load())
    }

    @Test
    fun `car Bluetooth identity comes from the phone and leaves with the session`() = rig { rig ->
        assertNull(rig.controller.carBluetooth())
        assertFalse(rig.ui.hasCarBluetooth)

        // Eski API dosyasında bu bölüm yoktur; oturum yine de açılır.
        receive(rig, initialContext().copy(bluetooth = null))
        assertTrue(rig.ui.hasSession)
        assertFalse(rig.ui.hasCarBluetooth)
        assertNull(rig.controller.carBluetooth())

        receive(rig, initialContext())
        assertTrue(rig.ui.hasCarBluetooth)
        assertEquals(TEST_BLUETOOTH, rig.controller.carBluetooth())
        assertEquals(TEST_BLUETOOTH, rig.store.load()?.bluetooth)

        // Bozuk bilgi, elde çalışanı silmez.
        receive(rig, initialContext(batteryPercent = 40).copy(bluetooth = hashMapOf("namePrefix" to "x")))
        assertEquals(TEST_BLUETOOTH, rig.controller.carBluetooth())

        receive(rig, WireMessage(WatchMessageType.SignOutContext))
        assertFalse(rig.ui.hasCarBluetooth)
        assertNull(rig.controller.carBluetooth())
        assertNull(rig.store.load())
    }

    @Test
    fun `climate request goes once and follows the phone answer`() = rig { rig ->
        receive(rig, initialContext())
        rig.controller.requestClimate(on = true, targetC = 45)
        runCurrent()
        val sent = rig.link.sent.single { it.type == WatchMessageType.Climate }
        assertEquals(hashMapOf<String, Any?>("on" to true, "target" to 30), sent.climate)
        assertEquals(WatchClimate(isOn = true, targetC = 30, isPending = true), rig.ui.climate)

        receive(rig, climateMessage("on" to true, "pending" to true, "target" to 22))
        assertEquals(WatchClimate(isOn = true, targetC = 22, isPending = true), rig.ui.climate)
        receive(rig, climateMessage("on" to true, "target" to 22))
        pass(60_000)
        assertEquals(WatchClimate(isOn = true, targetC = 22), rig.ui.climate)
        assertFalse(rig.ui.climateFailed)
        assertEquals(WatchClimate(isOn = true, targetC = 22), rig.store.load()?.vehicle?.climate)
        assertEquals(1, rig.link.sent.count { it.type == WatchMessageType.Climate })
    }

    @Test
    fun `climate failure keeps the last known state`() = rig { rig ->
        receive(rig, initialContext())
        receive(rig, climateMessage("on" to false, "target" to 21))
        val off = WatchClimate(isOn = false, targetC = 21)

        // Telefon yanıt vermiyor.
        rig.controller.requestClimate(true, 21)
        pass(29_999)
        assertFalse(rig.ui.climateFailed)
        pass(1)
        assertTrue(rig.ui.climateFailed)
        assertEquals(off, rig.ui.climate)

        // Telefon gönderemediğini söylüyor; yeni istek eski hatayı siler.
        rig.controller.requestClimate(true, 21)
        runCurrent()
        assertFalse(rig.ui.climateFailed)
        receive(rig, climateMessage("on" to false, "target" to 21, "failed" to true))
        assertTrue(rig.ui.climateFailed)
        assertEquals(off, rig.ui.climate)

        // Telefona ulaşılamıyor.
        rig.link.sendFailure = true
        rig.controller.requestClimate(true, 21)
        runCurrent()
        assertTrue(rig.ui.climateFailed)
        assertEquals(off, rig.ui.climate)
    }

    @Test
    fun `climate needs a session`() = rig { rig ->
        rig.controller.requestClimate(true, 21)
        runCurrent()
        assertTrue(rig.link.sent.isEmpty())
        assertNull(rig.ui.climate)
    }

    @Test
    fun `unanswered refresh ends with phone not responding`() = rig { rig ->
        receive(rig, initialContext())
        rig.controller.requestRefresh()
        pass(24_999)
        assertTrue(rig.ui.refreshing)
        pass(1)
        assertFalse(rig.ui.refreshing)
        assertEquals(WatchNotice.PhoneNotResponding, rig.ui.notice)
    }

    @Test
    fun `lost certificate reply can be retried and a late reply is accepted`() = rig { rig ->
        receive(rig, initialContext())
        pass(119_999)
        assertEquals(WatchCertificateStatus.Requesting, rig.ui.certificateStatus)
        pass(1)
        assertEquals(WatchCertificateStatus.Failed, rig.ui.certificateStatus)
        assertEquals(WatchNotice.PhoneNotResponding, rig.ui.notice)

        rig.controller.retryCertificate()
        runCurrent()
        assertEquals(2, rig.link.pubKeyRequests.size)
        pass(120_000)
        assertEquals(WatchCertificateStatus.Failed, rig.ui.certificateStatus)

        rig.controller.retryCertificate()
        receive(rig, certificateMessage())
        pass(200_000)
        assertEquals(WatchCertificateStatus.Available, rig.ui.certificateStatus)
    }

    @Test
    fun `certificate bound to a regenerated key is discarded`() = rig(
        saved = PersistedWatchState(
            accountId = "user-123",
            certificateBase64 = validCertificateBase64(),
            certificatePublicKeyHex = TEST_PUBLIC_KEY,
        ),
    ) { rig ->
        runCurrent()
        assertEquals(1, rig.link.pubKeyRequests.size)
        assertNull(rig.store.load()?.certificateBase64)
    }

    private companion object {
        /** P-256 üreteç noktası: eğri üzerinde geçerli bir anahtar. */
        val SAM_KEY = (
            "046b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296" +
                "4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5"
            ).chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    }
}
