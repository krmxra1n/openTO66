package dev.opento66.wear.core.controller

import dev.opento66.wear.core.FakeWatchKeyStore
import dev.opento66.wear.core.FakeWatchLink
import dev.opento66.wear.core.InMemoryBlobStore
import dev.opento66.wear.core.TEST_PUBLIC_KEY
import dev.opento66.wear.core.ble.CertificateDates
import dev.opento66.wear.core.certificateMessage
import dev.opento66.wear.core.presentation.WatchTexts
import dev.opento66.wear.core.protocol.WatchMessageType
import dev.opento66.wear.core.protocol.WireMessage
import dev.opento66.wear.core.storage.PersistedWatchState
import dev.opento66.wear.core.storage.WatchStateStore
import dev.opento66.wear.core.validCertificateBase64
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import java.time.Instant
import java.time.ZoneOffset
import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private const val HOUR = 60 * 60 * 1_000L
private const val DAY = 24 * HOUR
private const val SETUP_DAY = 1_796_128_200_000L // 01.12.2026 12:30 UTC

/** Saat sertifikasının süresi dolmadan sessizce yenilenmesi. */
@OptIn(ExperimentalCoroutinesApi::class)
class CertificateRenewalTest {
    private fun certificate(issuedAtMs: Long): String {
        val issued = Instant.ofEpochMilli(issuedAtMs).atZone(ZoneOffset.UTC)
        val cert = Base64.getDecoder().decode(validCertificateBase64())
        listOf(issued, issued.plusYears(1)).forEachIndexed { i, date ->
            intArrayOf(date.minute, date.hour, date.dayOfMonth, date.monthValue, date.year and 0xff, date.year shr 8)
                .forEachIndexed { j, value -> cert[34 + 6 * i + j] = value.toByte() }
        }
        return Base64.getEncoder().encodeToString(cert)
    }

    private class Rig(
        private val test: TestScope,
        val link: FakeWatchLink,
        val store: WatchStateStore,
        var nowMs: Long,
        val original: String,
    ) {
        lateinit var controller: WatchController
        val ui: WatchUiState get() = controller.state.value
        val requests: Int get() = link.pubKeyRequests.size
        suspend fun saved(): PersistedWatchState = assertNotNull(store.load())

        fun receive(certificate: String) {
            link.setContext(certificateMessage(certificate))
            test.runCurrent()
        }

        fun refresh(): WireMessage {
            controller.requestRefresh()
            test.runCurrent()
            return link.sent.last()
        }

        /** Telefonla bağlantı kesilip gelir; saat her seferinde ihtiyacına bakar. */
        fun reconnect() {
            link.setLink(WatchLinkStatus.Disconnected)
            test.runCurrent()
            link.setLink(WatchLinkStatus.Connected)
            test.runCurrent()
        }
    }

    private fun rig(daysAfterSetup: Long, body: suspend Rig.() -> Unit) = runTest {
        val original = certificate(SETUP_DAY)
        val store = WatchStateStore(InMemoryBlobStore())
        store.save(
            PersistedWatchState(
                accountId = "user-123",
                certificateBase64 = original,
                certificatePublicKeyHex = TEST_PUBLIC_KEY,
            )
        )
        val rig = Rig(this, FakeWatchLink(WatchLinkStatus.Connected), store, SETUP_DAY + daysAfterSetup * DAY, original)
        rig.controller = WatchController(rig.link, FakeWatchKeyStore(present = true), store, this, clock = { rig.nowMs })
        rig.controller.start()
        runCurrent()
        assertEquals(WatchCertificateStatus.Available, rig.ui.certificateStatus)
        rig.body()
        rig.controller.stop()
    }

    /** Süresi yaklaşan sertifikanın yenisi telefondan gelmiş saat. */
    private fun renewedRig(body: suspend Rig.(renewed: String) -> Unit) = rig(daysAfterSetup = 100) {
        val renewed = certificate(nowMs)
        receive(renewed)
        assertEquals(renewed, saved().certificateBase64)
        body(renewed)
    }

    @Test
    fun `dates are read from the certificate`() {
        val cert = ByteArray(247)
        // 15.01.2026 10:30 → 15.01.2027 10:30 (dakika, saat, gün, ay, yıl).
        intArrayOf(30, 10, 15, 1, 0xea, 0x07, 30, 10, 15, 1, 0xeb, 0x07)
            .forEachIndexed { i, value -> cert[34 + i] = value.toByte() }
        val dates = assertNotNull(CertificateDates.of(cert))
        assertEquals(1_768_473_000_000L, dates.issuedAtMs)
        assertEquals(365 * DAY, dates.expiresAtMs - dates.issuedAtMs)
        assertFalse(dates.needsRenewal(dates.issuedAtMs + 90 * DAY))
        assertTrue(dates.needsRenewal(dates.issuedAtMs + 92 * DAY))
        assertFalse(dates.isExpired(dates.expiresAtMs - 1))
        assertTrue(dates.isExpired(dates.expiresAtMs))

        cert[36] = 31
        cert[37] = 2
        assertNull(CertificateDates.of(cert), "31 Şubat")
        assertNull(CertificateDates.of(ByteArray(247)))
        assertNull(CertificateDates.of(byteArrayOf(1, 2, 3)))
    }

    @Test
    fun `fresh certificate is left alone`() = rig(daysAfterSetup = 60) {
        reconnect()
        assertEquals(0, requests)
    }

    @Test
    fun `ageing certificate is replaced without disturbing the user`() = rig(daysAfterSetup = 100) {
        assertEquals(1, requests)
        assertEquals(WatchCertificateStatus.Available, ui.certificateStatus, "anahtar bu sırada da kullanılır")
        val noticeId = ui.noticeId

        val renewed = certificate(nowMs)
        receive(renewed)
        assertEquals(renewed, saved().certificateBase64)
        assertEquals(original, saved().previousCertificateBase64)
        assertEquals(noticeId, ui.noticeId, "sessizce yenilenir")

        // Araçta çalışınca yedek atılır; bir daha istenmez.
        controller.activeCertificate()
        controller.reportCertificate(worked = true)
        assertEquals(renewed, saved().certificateBase64)
        assertNull(saved().previousCertificateBase64)
        reconnect()
        assertEquals(1, requests)
    }

    @Test
    fun `unanswered renewal is asked again the next day`() = rig(daysAfterSetup = 100) {
        reconnect()
        assertEquals(1, requests)
        nowMs += DAY
        reconnect()
        assertEquals(2, requests)
        assertEquals(original, saved().certificateBase64)
    }

    @Test
    fun `certificate that fails in the car is rolled back`() = renewedRig { renewed ->
        controller.activeCertificate()
        controller.reportCertificate(worked = false)
        assertEquals(original, saved().certificateBase64)
        assertNull(saved().previousCertificateBase64)

        // Telefon aynısını yine yollarsa kullanılmaz.
        receive(original)
        receive(renewed)
        assertEquals(original, saved().certificateBase64)

        nowMs += 29 * DAY
        reconnect()
        assertEquals(1, requests)
        nowMs += 2 * DAY
        reconnect()
        assertEquals(2, requests, "bir ay sonra yeniden denenir")
    }

    @Test
    fun `connection made with the old certificate does not judge the new one`() = rig(daysAfterSetup = 100) {
        controller.activeCertificate()
        val renewed = certificate(nowMs)
        receive(renewed)
        for (worked in listOf(true, false)) {
            controller.reportCertificate(worked)
            assertEquals(renewed, saved().certificateBase64)
            assertEquals(original, saved().previousCertificateBase64)
        }
    }

    @Test
    fun `expired certificate is asked for hourly and is no backup`() = rig(daysAfterSetup = 400) {
        assertEquals(1, requests)
        nowMs += 2 * HOUR
        reconnect()
        assertEquals(2, requests)

        val renewed = certificate(nowMs)
        receive(renewed)
        assertEquals(renewed, saved().certificateBase64)
        assertNull(saved().previousCertificateBase64)
    }

    @Test
    fun `older queued certificate does not undo the renewal`() = renewedRig { renewed ->
        controller.activeCertificate()
        controller.reportCertificate(worked = true)
        receive(original)
        assertEquals(renewed, saved().certificateBase64)
    }

    @Test
    fun `validity is reported once per launch even if data is fresh`() = rig(daysAfterSetup = 5) {
        fun reports() = link.sent.count { it.type == WatchMessageType.RefreshDeviceInfo }
        assertEquals(1, reports())
        link.setContext(WireMessage(WatchMessageType.InitialContext, accountId = "user-123"))
        reconnect()
        assertFalse(ui.refreshing)
        reconnect()
        assertEquals(1, reports(), "Her bağlanışta telefonu yormasın")
        assertEquals(0, requests, "Geçerli anahtar yeniden istenmez")
    }

    @Test
    fun `slow phone does not delay the car connection`() = rig(daysAfterSetup = 5) {
        link.setContext(WireMessage(WatchMessageType.InitialContext, accountId = "user-123"))
        reconnect()
        val gate = CompletableDeferred<Unit>()
        link.sendGate = gate
        val before = link.sent.size
        controller.requestRefresh()
        reconnect()
        assertTrue(ui.refreshing)
        assertEquals(before, link.sent.size, "Gönderim sonuçlanmadı")

        // Araca bağlanırken okunanlar telefonun yanıtını beklemez.
        assertNotNull(controller.activeCertificate())
        controller.rememberedCar()

        gate.complete(Unit)
        reconnect()
        assertEquals(before + 1, link.sent.size)
    }

    @Test
    fun `validity is shown and reported without the certificate`() = rig(daysAfterSetup = 5) {
        val end = SETUP_DAY + 365 * DAY
        assertEquals(end, ui.certificateExpiresAtMs)
        assertEquals("1 Ara 2027", WatchTexts.day(end, ZoneOffset.UTC))
        assertNull(WatchTexts.day(null))
        assertEquals(
            WireMessage(
                WatchMessageType.RefreshDeviceInfo,
                keyInfo = hashMapOf("issuedAtMs" to SETUP_DAY, "expiresAtMs" to end),
            ),
            refresh(),
        )
    }
}
