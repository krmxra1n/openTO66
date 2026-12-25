package dev.opento66.wear.core.controller

import dev.opento66.wear.core.ble.BleLinkState
import dev.opento66.wear.core.ble.BleScanResult
import dev.opento66.wear.core.ble.CarCommand
import dev.opento66.wear.core.ble.CarStatus
import dev.opento66.wear.core.ble.CommandRejectedException
import dev.opento66.wear.core.ble.CommandRejection
import dev.opento66.wear.core.ble.RememberedCar
import dev.opento66.wear.core.ble.SimulatedCar
import dev.opento66.wear.core.ble.SmartAccessChar
import dev.opento66.wear.core.ble.SmartAccessController
import dev.opento66.wear.core.ble.SmartAccessState
import dev.opento66.wear.core.ble.SmartAccessTimeouts
import dev.opento66.wear.core.ble.SyntheticKeyPair
import dev.opento66.wear.core.ble.TEST_BLUETOOTH
import dev.opento66.wear.core.ble.eventually
import dev.opento66.wear.core.ble.settle
import dev.opento66.wear.core.ble.syntheticAppCertificate
import dev.opento66.wear.core.ble.virtualClock
import dev.opento66.wear.core.keystore.WatchSigner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
class CarLinkTest {
    private val known = RememberedCar("car-1", "Example Car 1")

    /**
     * Gerçek araç gibi davranan ortam: abone olununca el sıkışmayı başlatır, bağlıyken
     * sürekli imzalı durum yollar ve komutu duruma yansıtır.
     */
    private class Garage(
        scope: TestScope,
        var remembered: RememberedCar?,
        pin: ByteArray?,
        timing: CarLink.Timing,
    ) {
        val car = SimulatedCar()
        /** Araç komutları uyguluyor mu? */
        var obeys = true
        /** Bağlantı denemelerinin sertifika için bildirilen sonucu. */
        val reports = mutableListOf<Boolean>()
        val controller: SmartAccessController
        val link: CarLink

        init {
            car.fake.scanResults += BleScanResult("car-1", "Example Car 1", -50)
            car.fake.onSubscribe = { if (it == SmartAccessChar.Status) car.requestCertificate() }
            val answer = car.fake.onWrite!!
            car.fake.onWrite = { ch, bytes ->
                answer(ch, bytes)
                if (bytes[0].toInt() == 0x23 && obeys) {
                    car.status = car.status.copyOf().also {
                        when (bytes[8].toInt()) {
                            0x01 -> it[2] = 1
                            0x02 -> it[2] = 2
                            0x04 -> it[7] = 1
                            0x05 -> it[7] = 0
                        }
                    }
                }
            }
            val clock = scope.virtualClock()
            controller = SmartAccessController(
                transport = car.fake,
                signer = WatchSigner { car.watch.sign(it) },
                certificateProvider = { syntheticAppCertificate(car.watch.publicKey65) },
                bluetoothProvider = { TEST_BLUETOOTH },
                parentScope = scope.backgroundScope,
                samPublicKeyProvider = { pin },
                timeouts = SmartAccessTimeouts(scanMs = 60, handshakeMs = 5_000, pairingMs = 5_000),
                clock = clock,
            )
            link = CarLink(
                car = controller,
                parentScope = scope.backgroundScope,
                loadCar = { remembered },
                saveCar = { remembered = it },
                reportCertificate = { reports += it },
                timing = timing,
                clock = clock,
            )
            car.status = byteArrayOf(1, 1, 1) + ByteArray(9) + byteArrayOf(1, 1, 3)
            scope.backgroundScope.launch {
                while (true) {
                    delay(10)
                    car.counter++
                    if (car.fake.linkState.value == BleLinkState.Connected) car.sendStatus()
                }
            }
        }

        fun open() {
            // Uygulamadaki sıra: önce ekran açılır, sonra sertifika okunup izin verilir.
            link.setForeground(true)
            link.start()
            link.setAllowed(true)
        }

        /** Araca yazılan komut baytları. */
        val sentCommands: List<Int>
            get() = car.fake.writes
                .filter { it.characteristic == SmartAccessChar.Command && it.bytes[0].toInt() == 0x23 }
                .map { it.bytes[8].toInt() }

        val connects: Int get() = car.fake.connectedIds.size
    }

    private fun TestScope.garage(
        remembered: RememberedCar? = null,
        pin: ByteArray? = null,
        // Dolması beklenen süreleri ilgili test kısaltır.
        timing: CarLink.Timing = timing(),
    ) = Garage(this, remembered, pin, timing)

    private fun timing() = CarLink.Timing(
        sendWindowMs = 8_000,
        freshStatusMs = 2_000,
        resumeMs = 2_000,
        lockEffectMs = 3_000,
        trunkEffectMs = 3_000,
        knownCarMs = 60,
        retryMs = 5,
        pollMs = 2,
    )

    private suspend fun TestScope.opened(g: Garage): Garage {
        g.open()
        eventually("hazır") { g.link.phase.value == CarLinkPhase.Ready }
        return g
    }

    private fun TestScope.tap(g: Garage, command: CarCommand = CarCommand.DoorOpen) =
        backgroundScope.async { runCatching { g.link.send(command) } }

    private fun assertNotReady(error: Throwable?) =
        assertEquals(CommandRejection.NotReady, (error as CommandRejectedException).rejection)

    // ---------------------------------------------------------------- automatic connection

    @Test
    fun `connects by itself only when allowed and open`() = runTest {
        val g = garage()
        g.link.start()
        g.link.setForeground(true)
        settle()
        assertEquals(0, g.car.fake.scanCalls)
        assertEquals<CarLinkPhase>(CarLinkPhase.Off, g.link.phase.value)

        g.link.setAllowed(true)
        eventually("hazır") { g.link.phase.value == CarLinkPhase.Ready }
        assertEquals(known, g.remembered)
        assertTrue(g.sentCommands.isEmpty(), "Kendiliğinden komut gitmemeli")

        g.link.setAllowed(false)
        eventually("kapandı") { g.link.phase.value == CarLinkPhase.Off }
        assertEquals(BleLinkState.Disconnected, g.car.fake.linkState.value)
    }

    @Test
    fun `known car skips the scan and an unknown car is refused`() = runTest {
        val direct = opened(garage(remembered = known))
        assertEquals(0, direct.car.fake.scanCalls)
        assertEquals(listOf("car-1"), direct.car.fake.connectedIds)

        // Yakında yalnızca komşunun aracı var.
        val g = garage(remembered = RememberedCar("mine", "Example Car 7"))
        g.car.fake.isInRange.value = false
        g.open()
        eventually("uzakta") { g.link.phase.value == CarLinkPhase.Away }
        eventually("tarandı") { g.car.fake.scanCalls > 1 }
        assertEquals(setOf("mine"), g.car.fake.connectedIds.toSet())

        g.car.fake.isInRange.value = true
        eventually("hazır") { g.link.phase.value == CarLinkPhase.Ready }
    }

    @Test
    fun `reconnects after link loss`() = runTest {
        val g = opened(garage())
        g.car.fake.dropLink()
        eventually("yeniden bağlandı") { g.connects == 2 && g.link.phase.value == CarLinkPhase.Ready }
        assertTrue(g.sentCommands.isEmpty())
    }

    @Test
    fun `wrong car key stops until the user taps`() = runTest {
        val g = garage(remembered = known, pin = SyntheticKeyPair.generate().publicKey65)
        g.open()
        eventually("engellendi") { g.link.phase.value is CarLinkPhase.Blocked }
        val before = g.connects
        settle()
        assertEquals(before, g.connects, "Çözülmeyecek hatada döngüye girilmemeli")
        assertEquals(listOf(false), g.reports)

        assertNotReady(runCatching { g.link.send(CarCommand.DoorOpen) }.exceptionOrNull())
        assertEquals(before + 1, g.connects, "Dokunuş yeniden denemeli")
        assertTrue(g.sentCommands.isEmpty())
    }

    // ---------------------------------------------------------------- command

    @Test
    fun `tap sends once and confirms from the signed status`() = runTest {
        val g = opened(garage())
        val steps = listOf<Pair<CarCommand, (CarStatus) -> Boolean>>(
            CarCommand.DoorOpen to { it.isLocked == false },
            CarCommand.DoorClose to { it.isLocked == true },
            CarCommand.TrunkOpen to { it.isTrunkOpen },
            CarCommand.TrunkClose to { !it.isTrunkOpen },
        )
        for ((command, isDone) in steps) {
            assertEquals(CommandOutcome.Confirmed, g.link.send(command))
            assertTrue(isDone(g.controller.status.value!!.status))
        }
        assertEquals(
            CommandOutcome.Accepted,
            g.link.send(CarCommand.CarStart),
            "Motor için duruma bakıp onay uydurulmaz",
        )
        assertEquals(listOf(0x02, 0x01, 0x04, 0x05, 0x0e), g.sentCommands)
    }

    @Test
    fun `ignored command is not reported as done`() = runTest {
        val g = opened(garage(timing = timing().copy(lockEffectMs = 200)))
        g.obeys = false
        assertEquals(CommandOutcome.Accepted, g.link.send(CarCommand.DoorOpen))
        assertEquals(listOf(0x02), g.sentCommands, "Komut tekrarlanmamalı")
    }

    @Test
    fun `tap while connecting waits then sends once`() = runTest {
        val g = garage(remembered = known)
        g.car.fake.isInRange.value = false
        g.open()
        val first = tap(g)
        settle() // İlk dokunuş sıraya girsin.
        val busy = assertFailsWith<CommandRejectedException> { g.link.send(CarCommand.DoorClose) }
        assertEquals(CommandRejection.Busy, busy.rejection)
        assertTrue(g.sentCommands.isEmpty())
        g.car.fake.isInRange.value = true
        assertEquals(CommandOutcome.Confirmed, first.await().getOrThrow())
        assertEquals(listOf(0x02), g.sentCommands)
    }

    @Test
    fun `late, abandoned and cancelled taps are dropped`() = runTest {
        val expired = garage(remembered = known, timing = timing().copy(sendWindowMs = 80))
        expired.car.fake.isInRange.value = false
        expired.open()
        assertNotReady(runCatching { expired.link.send(CarCommand.DoorOpen) }.exceptionOrNull())

        val left = garage(remembered = known)
        left.car.fake.isInRange.value = false
        left.open()
        val abandoned = tap(left)
        settle()
        left.link.setForeground(false)
        assertNotReady(abandoned.await().exceptionOrNull())

        val cancelled = garage(remembered = known)
        cancelled.car.fake.isInRange.value = false
        cancelled.open()
        val closedPad = backgroundScope.async { cancelled.link.send(CarCommand.DoorOpen) }
        settle()
        closedPad.cancel()
        assertFailsWith<CancellationException> { closedPad.await() }

        // Araç sonradan menzile girse de vazgeçilen dokunuş gönderilmez.
        for (g in listOf(expired, left, cancelled)) g.car.fake.isInRange.value = true
        eventually("bağlandı") {
            expired.link.phase.value == CarLinkPhase.Ready && cancelled.link.phase.value == CarLinkPhase.Ready
        }
        settle()
        for (g in listOf(expired, left, cancelled)) assertTrue(g.sentCommands.isEmpty())
    }

    @Test
    fun `car appearing just after the send window gets no command`() = runTest {
        val g = garage(remembered = known, timing = timing().copy(sendWindowMs = 20_000, knownCarMs = 30_000))
        g.car.fake.isInRange.value = false
        g.open()
        val late = tap(g)
        delay(20_001)
        g.car.fake.isInRange.value = true
        assertNotReady(late.await().exceptionOrNull())
        eventually("bağlandı") { g.link.phase.value == CarLinkPhase.Ready }
        assertTrue(g.sentCommands.isEmpty())
    }

    @Test
    fun `silent session is replaced before sending`() = runTest {
        val g = opened(garage(timing = timing().copy(freshStatusMs = 200, resumeMs = 100)))
        g.car.fake.sendsStatus = false
        delay(300)
        val pending = tap(g)
        eventually("yeniden bağlandı") { g.connects >= 2 }
        g.car.fake.sendsStatus = true
        assertEquals(CommandOutcome.Confirmed, pending.await().getOrThrow())
        assertEquals(listOf(0x02), g.sentCommands)
    }

    // ---------------------------------------------------------------- background

    @Test
    fun `background keeps the session silent and resumes instantly`() = runTest {
        val g = opened(garage())
        g.link.setForeground(false)
        eventually("durum sustu") { g.car.fake.notifyChanges == listOf(false) }
        assertEquals(SmartAccessState.Ready, g.controller.state.value)
        assertEquals<CarLinkPhase>(CarLinkPhase.Connecting, g.link.phase.value, "Eski durum güncel gibi gösterilmemeli")
        assertNotReady(runCatching { g.link.send(CarCommand.DoorOpen) }.exceptionOrNull())

        g.link.setForeground(true)
        eventually("sürdü") { g.link.phase.value == CarLinkPhase.Ready }
        assertEquals(listOf(false, true), g.car.fake.notifyChanges)
        assertEquals(1, g.connects, "Yaşayan oturum yeniden kurulmamalı")
        assertEquals(CommandOutcome.Confirmed, g.link.send(CarCommand.DoorOpen))
    }

    @Test
    fun `dead background session is replaced on return`() = runTest {
        val g = opened(garage(timing = timing().copy(resumeMs = 100)))
        g.link.setForeground(false)
        eventually("durum sustu") { g.car.fake.notifyChanges == listOf(false) }
        g.car.fake.sendsStatus = false
        g.link.settle() // Uygulama uyumadan önceki gibi: yoldaki son durum işlensin.
        g.link.setForeground(true)
        eventually("yeni oturum") { g.connects == 2 }
        g.car.fake.sendsStatus = true
        eventually("hazır") { g.link.phase.value == CarLinkPhase.Ready }
    }

    @Test
    fun `background waits for the known car and gives up at range edge`() = runTest {
        val g = garage(remembered = known, timing = timing().copy(backgroundConnects = 2))
        g.car.fake.isInRange.value = false
        g.link.start()
        g.link.setAllowed(true)
        eventually("bekliyor") { g.car.fake.connectTimeouts == listOf<Long?>(null) }
        settle()
        assertEquals(0, g.car.fake.scanCalls, "Arka planda taranmamalı")

        g.car.fake.isInRange.value = true
        eventually("hazır ve sessiz") {
            g.controller.state.value == SmartAccessState.Ready && g.car.fake.notifyChanges == listOf(false)
        }
        g.car.fake.dropLink()
        eventually("ikinci bağlantı") { g.car.fake.notifyChanges == listOf(false, false) }
        g.car.fake.dropLink()
        settle()
        assertEquals(2, g.connects, "Menzil kenarında sınırsız yeniden bağlanmamalı")
        assertTrue(g.sentCommands.isEmpty())

        g.link.setForeground(true)
        eventually("önde yeniden bağlandı") { g.link.phase.value == CarLinkPhase.Ready }
    }

    @Test
    fun `background link can be turned off`() = runTest {
        val g = opened(garage())
        g.link.setStaysConnected(false)
        g.link.setForeground(false)
        eventually("bırakıldı") {
            g.car.fake.linkState.value == BleLinkState.Disconnected && g.link.phase.value == CarLinkPhase.Off
        }
        settle()
        assertEquals(1, g.connects)
    }

    @Test
    fun `unknown car is not sought in background`() = runTest {
        val g = garage()
        g.link.start()
        g.link.setAllowed(true)
        settle()
        assertEquals(0, g.connects)
        assertEquals(0, g.car.fake.scanCalls)
        assertFalse(g.link.needsKeepAlive.value)
    }

    @Test
    fun `mode change waits for the command in flight`() = runTest {
        val g = opened(garage())
        g.car.answersCommands = false
        val pending = tap(g)
        eventually("komut yolda") { g.controller.state.value == SmartAccessState.CommandInFlight }
        g.link.setAllowed(false)
        settle()
        assertEquals(SmartAccessState.CommandInFlight, g.controller.state.value)
        g.car.answersCommands = true
        g.car.fake.emitBlocks(SmartAccessChar.Command, dev.opento66.wear.core.ble.carHlc(0x27, g.car.commandChallenge))
        pending.await()
        assertEquals(listOf(0x02), g.sentCommands)
        eventually("kapandı") { g.link.phase.value == CarLinkPhase.Off }
    }

    // ---------------------------------------------------------------- keep alive

    @Test
    fun `keep alive needs a known car and can be turned off`() = runTest {
        val g = garage()
        g.link.start()
        g.link.setForeground(true)
        g.link.setAllowed(true)
        assertFalse(g.link.needsKeepAlive.value)
        eventually("araç öğrenildi") { g.link.needsKeepAlive.value }

        g.link.setStaysConnected(false)
        eventually("kapatıldı") { !g.link.needsKeepAlive.value }
        g.link.setStaysConnected(true)
        eventually("açıldı") { g.link.needsKeepAlive.value }

        g.link.setForeground(false)
        settle()
        assertTrue(g.link.needsKeepAlive.value)
    }

    @Test
    fun `keep alive ends after three background connects and returns in foreground`() = runTest {
        val g = garage(remembered = known)
        g.link.start()
        g.link.setAllowed(true)
        eventually("ilk bağlantı") { g.car.fake.notifyChanges.size == 1 }
        assertTrue(g.link.needsKeepAlive.value)
        for (count in 2..3) {
            g.car.fake.dropLink()
            eventually("bağlantı $count") { g.car.fake.notifyChanges.size == count }
            assertTrue(g.link.needsKeepAlive.value)
        }
        g.car.fake.dropLink()
        eventually("vazgeçildi") { !g.link.needsKeepAlive.value }
        assertEquals(3, g.connects)

        g.link.setForeground(true)
        eventually("önde yeniden") { g.link.needsKeepAlive.value }
    }

    @Test
    fun `keep alive ends when the background attempt is blocked`() = runTest {
        val g = garage(remembered = known, pin = SyntheticKeyPair.generate().publicKey65)
        g.link.start()
        g.link.setAllowed(true)
        eventually("engellendi") { g.link.phase.value is CarLinkPhase.Blocked }
        eventually("vazgeçildi") { !g.link.needsKeepAlive.value }
    }

    @Test
    fun `wiped session ends keep alive`() = runTest {
        val g = opened(garage())
        assertTrue(g.link.needsKeepAlive.value)
        g.link.setAllowed(false)
        eventually("gerek kalmadı") { !g.link.needsKeepAlive.value }
    }
}
