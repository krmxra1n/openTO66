package dev.opento66.wear.core.ble

import dev.opento66.wear.core.keystore.WatchSigner
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
class SmartAccessControllerTest {
    private class Sim(
        val fake: FakeBleTransport,
        val app: SyntheticKeyPair,
        val sam: SyntheticKeyPair,
        var status: ByteArray = ByteArray(15) { if (it == 0) 1 else 0 },
        var tamperCarChallengeSignature: Boolean = false,
    ) {
        var ownChallenge: ByteArray? = null
        var counter = 1L
        val carChallenge = ByteArray(10) { (0x30 + it).toByte() }
        var commandChallenge = ByteArray(10) { (0x70 + it).toByte() }

        fun installHandshakeHandler() {
            fake.onWrite = handler@{ ch, b ->
                if (ch != SmartAccessChar.Command || b.isEmpty()) return@handler
                val cmd = b[0].toInt() and 0xff
                when {
                    cmd == 0x21 && b.size >= 8 -> {
                        val current = b[1].toInt() and 0xff
                        val total = getLe16(b, 6)
                        if (current < total) {
                            fake.emitRaw(
                                SmartAccessChar.Command,
                                IlcCodec.encode(IlcMessage(0x10, ILC_STATE_PRE_PACK_RECEIVED, b.size - 8, 0)),
                            )
                        } else {
                            fake.emitRaw(
                                SmartAccessChar.Command,
                                IlcCodec.encode(IlcMessage(0x10, ILC_STATE_PACK_COMPLETE, 0, 0)),
                            )
                        }
                    }
                    b.size == 8 && cmd == 0x10 && (b[1].toInt() and 0xff) == 0 -> {
                        fake.emitRaw(
                            SmartAccessChar.Command,
                            HlcCodec.encode(0x21, sam.publicKey65).single(),
                        )
                    }
                    b.size == 8 && cmd == 0x10 && (b[1].toInt() and 0xff) == 2 -> {
                        fake.emitRaw(SmartAccessChar.Command, HlcCodec.encode(0x27, carChallenge).single())
                        fake.emitRaw(
                            SmartAccessChar.Command,
                            IlcCodec.encode(IlcMessage.request(0x11)),
                        )
                    }
                    cmd == 0x22 -> {
                        fake.emitRaw(
                            SmartAccessChar.Command,
                            IlcCodec.encode(IlcMessage(0x11, ILC_STATE_PACK_COMPLETE, 74, 0)),
                        )
                    }
                    cmd == 0x27 && b.size >= 18 -> {
                        ownChallenge = b.copyOfRange(8, 18)
                    }
                    b.size == 8 && cmd == 0x11 &&
                        (b[1].toInt() and 0xff) == ILC_STATE_FIRST_PACK_WAITING &&
                        ownChallenge != null -> {
                        var payload = carSignedChallengePayload(sam, ownChallenge!!, counter)
                        if (tamperCarChallengeSignature) {
                            payload = payload.copyOf().also { it[it.lastIndex] = (it[it.lastIndex].toInt() xor 1).toByte() }
                        }
                        fake.emitRaw(SmartAccessChar.Command, HlcCodec.encode(0x22, payload).single())
                    }
                    b.size == 8 && cmd == 0x11 &&
                        (b[1].toInt() and 0xff) == ILC_STATE_PACK_COMPLETE &&
                        getLe16(b, 2) == 80 -> {
                        fake.emitRaw(
                            SmartAccessChar.Status,
                            HlcCodec.encode(0x26, carStatusPayload(sam, counter, status)).single(),
                        )
                    }
                }
            }
        }

        fun installCommandHandler() {
            fake.onWrite = handler@{ ch, b ->
                if (ch != SmartAccessChar.Command || b.isEmpty()) return@handler
                val cmd = b[0].toInt() and 0xff
                if (b.size == 8 && cmd == 0x13) {
                    fake.emitRaw(SmartAccessChar.Command, HlcCodec.encode(0x27, commandChallenge).single())
                } else if (cmd == 0x23) {
                    fake.emitRaw(
                        SmartAccessChar.Command,
                        IlcCodec.encode(IlcMessage(0x12, ILC_STATE_PACK_COMPLETE, 82, 1)),
                    )
                }
            }
        }
    }

    private suspend fun TestScope.bringReady(
        controller: SmartAccessController,
        fake: FakeBleTransport,
        sim: Sim,
    ) {
        val connect = backgroundScope.async { controller.connect("synthetic-device") }
        runCurrent()
        sim.installHandshakeHandler()
        fake.emitRaw(
            SmartAccessChar.Command,
            IlcCodec.encode(IlcMessage.request(0x10)),
        )
        runCurrent()
        connect.await()
        assertEquals(SmartAccessState.Ready, controller.state.value)
        assertTrue(controller.carAuthenticated)
        assertTrue(controller.hasSamPublicKey)
    }

    @Test
    fun `watch key and certificate complete the handshake sequence`() = runTest {
        val fake = FakeBleTransport()
        val app = SyntheticKeyPair.generate()
        val sam = SyntheticKeyPair.generate()
        val sim = Sim(fake, app, sam)
        val controller = SmartAccessController(
            transport = fake,
            signer = WatchSigner { app.sign(it) },
            certificateProvider = { syntheticAppCertificate(app.publicKey65) },
            bluetoothProvider = { TEST_BLUETOOTH },
            parentScope = backgroundScope,
            timeouts = SmartAccessTimeouts(handshakeMs = 2_000),
            clock = { 1_000_000L },
            random = java.util.Random(1),
            onSamPublicKeyLearned = {},
        )
        try {
            bringReady(controller, fake, sim)
            assertEquals(SmartAccessState.Ready, controller.state.value)
            assertEquals(1L, controller.lastStatus?.counter)

            // Handshake ilk 0x22'nin imzası watchdog'un sertifika anahtarıyla doğrulanır.
            val handshakeWrite = fake.writes.first { it.bytes.size == 82 && it.bytes[0].toInt() == 0x22 }
            assertContentEquals(
                sim.carChallenge,
                handshakeWrite.bytes.copyOfRange(8, 18),
            )
            assertTrue(EcdsaP256.verify(handshakeWrite.bytes.copyOfRange(8, 18), handshakeWrite.bytes.copyOfRange(18, 82), app.publicKey65))
        } finally {
            controller.close()
        }
    }

    @Test
    fun `approved command is signed over car challenge and gets ACK without retry`() = runTest {
        val fake = FakeBleTransport()
        val app = SyntheticKeyPair.generate()
        val sam = SyntheticKeyPair.generate()
        val sim = Sim(fake, app, sam)
        var now = 1_700_000_000_000L
        val controller = SmartAccessController(
            transport = fake,
            signer = WatchSigner { app.sign(it) },
            certificateProvider = { syntheticAppCertificate(app.publicKey65) },
            bluetoothProvider = { TEST_BLUETOOTH },
            parentScope = backgroundScope,
            timeouts = SmartAccessTimeouts(handshakeMs = 2_000),
            clock = { now },
        )
        try {
            bringReady(controller, fake, sim)
            sim.installCommandHandler()
            val mark = fake.writes.size
            val result = controller.sendCommand(
                CarCommand.DoorClose.code,
                CommandApproval(userConfirmed = true, safeConditionConfirmed = true),
            )
            assertEquals(CarCommand.DoorClose, result.command)
            val writes = fake.writes.subList(mark, fake.writes.size)
            assertEquals(2, writes.size)
            val request = writes[0].bytes
            assertEquals("1300000001000000", request.toHex())
            val command = writes[1].bytes
            assertEquals(0x23, command[0].toInt() and 0xff)
            val payload = command.copyOfRange(8, 90)
            assertEquals(82, payload.size)
            assertEquals(CarCommand.DoorClose.code, payload[0].toInt() and 0xff)
            assertContentEquals(sim.commandChallenge, payload.copyOfRange(8, 18))
            assertTrue(
                EcdsaP256.verify(
                    payload.copyOfRange(0, 18),
                    payload.copyOfRange(18, 82),
                    app.publicKey65,
                )
            )

            // Onaysız ve desteklenmeyen istek hiçbir bayt yazmaz.
            val beforeReject = fake.writes.size
            assertFailsWith<CommandRejectedException> {
                controller.sendCommand(CarCommand.DoorClose.code, CommandApproval(false, false))
            }
            assertFailsWith<CommandRejectedException> {
                controller.sendCommand(0x03, CommandApproval(true, true))
            }
            assertEquals(beforeReject, fake.writes.size)

            // 15 saniyeden eski CarStatus ile komut yazılmaz.
            now += 16_000
            assertFailsWith<CommandRejectedException> {
                controller.sendCommand(CarCommand.DoorOpen.code, CommandApproval(true, true))
            }
            assertEquals(beforeReject, fake.writes.size)
        } finally {
            controller.close()
        }
    }

    @Test
    fun `tampered car signature fails closed and leaves controller Failed`() = runTest {
        val fake = FakeBleTransport()
        val app = SyntheticKeyPair.generate()
        val sam = SyntheticKeyPair.generate()
        val sim = Sim(fake, app, sam, tamperCarChallengeSignature = true)
        val controller = SmartAccessController(
            transport = fake,
            signer = WatchSigner { app.sign(it) },
            certificateProvider = { syntheticAppCertificate(app.publicKey65) },
            bluetoothProvider = { TEST_BLUETOOTH },
            parentScope = backgroundScope,
            timeouts = SmartAccessTimeouts(handshakeMs = 2_000),
            clock = { 1_000_000L },
        )
        try {
            val failure = kotlinx.coroutines.CompletableDeferred<Throwable>()
            val connectJob = launch {
                try {
                    controller.connect("synthetic-device")
                } catch (e: Throwable) {
                    failure.complete(e)
                }
            }
            runCurrent()
            sim.installHandshakeHandler()
            fake.emitRaw(SmartAccessChar.Command, IlcCodec.encode(IlcMessage.request(0x10)))
            runCurrent()
            assertTrue(failure.await() is HandshakeException)
            connectJob.join()
            assertEquals(SmartAccessState.Failed, controller.state.value)
            assertFalse(controller.carAuthenticated)
            // SAM key öğrenildi ama araç doğrulanmadı.
            assertTrue(controller.hasSamPublicKey)
        } finally {
            controller.close()
        }
    }

    private val approved = CommandApproval(userConfirmed = true, safeConditionConfirmed = true)
    private var now = 1_768_473_004_000L

    private fun TestScope.controllerFor(
        car: SimulatedCar,
        certificate: () -> ByteArray? = { syntheticAppCertificate(car.watch.publicKey65) },
        bluetooth: CarBluetooth? = TEST_BLUETOOTH,
        pin: ByteArray? = null,
        learned: MutableList<ByteArray> = mutableListOf(),
        signer: WatchSigner = WatchSigner { car.watch.sign(it) },
        handshakeMs: Long = 3_000,
        commandMs: Long = 3_000,
        scanMs: Long = 3_000,
    ) = SmartAccessController(
        transport = car.fake,
        signer = signer,
        certificateProvider = { certificate() },
        bluetoothProvider = { bluetooth },
        parentScope = backgroundScope,
        samPublicKeyProvider = { pin },
        onSamPublicKeyLearned = { learned += it },
        timeouts = SmartAccessTimeouts(
            scanMs = scanMs,
            handshakeMs = handshakeMs,
            commandChallengeMs = commandMs,
            commandAckMs = commandMs,
        ),
        clock = { now },
    )

    private fun <T> TestScope.attempt(block: suspend () -> T): Deferred<Result<T>> =
        backgroundScope.async { runCatching { block() } }

    /** Bağlantıyı başlatır, el sıkışma aşamasında aracı konuşturur. */
    private suspend fun TestScope.handshake(controller: SmartAccessController, car: SimulatedCar) {
        val connected = attempt { controller.connect("synthetic-device") }
        eventually("el sıkışma") { controller.state.value == SmartAccessState.Handshaking }
        car.requestCertificate()
        connected.await().getOrThrow()
    }

    private suspend fun TestScope.ready(car: SimulatedCar, commandMs: Long = 3_000): SmartAccessController {
        val controller = controllerFor(car, commandMs = commandMs)
        handshake(controller, car)
        assertEquals(SmartAccessState.Ready, controller.state.value)
        return controller
    }

    private suspend fun assertRejected(reason: CommandRejection, block: suspend () -> Unit) {
        assertEquals(reason, assertFailsWith<CommandRejectedException> { block() }.rejection)
    }

    private fun SimulatedCar.writesOf(id: Int) = fake.writes.filter { it.bytes[0].toInt() == id }

    // ---------------------------------------------------------------- handshake

    @Test
    fun `handshake follows the expected sequence`() = runTest {
        val car = SimulatedCar()
        val learned = mutableListOf<ByteArray>()
        val controller = controllerFor(car, learned = learned)
        handshake(controller, car)

        assertEquals(SmartAccessState.Ready, controller.state.value)
        assertEquals(1L, controller.status.value?.counter)
        assertTrue(controller.carAuthenticated)
        assertContentEquals(car.sam.publicKey65, learned.single())
        assertEquals(listOf(SmartAccessChar.Command, SmartAccessChar.Status), car.fake.subscriptionOrder)

        val writes = car.fake.writes
        assertEquals(
            listOf(0x21, 0x21, 0x10, 0x10, 0x22, 0x27, 0x11, 0x11, 0x14),
            writes.map { it.bytes[0].toInt() },
        )
        assertEquals(List(8) { SmartAccessChar.Command } + SmartAccessChar.Status, writes.map { it.characteristic })
        assertEquals("2101ef00f7000200", writes[0].bytes.copyOf(8).toHex())
        assertContentEquals(
            syntheticAppCertificate(car.watch.publicKey65),
            writes[0].bytes.drop(8).toByteArray() + writes[1].bytes.drop(8).toByteArray(),
        )
        assertEquals("1002410000000000", writes[3].bytes.toHex())
        assertEquals("1100000000000000", writes[6].bytes.toHex())
        assertEquals("1402550000000000", writes[8].bytes.toHex())

        val answer = writes[4].bytes
        assertEquals(82, answer.size)
        assertContentEquals(car.carChallenge, answer.copyOfRange(8, 18))
        assertTrue(EcdsaP256.verify(car.carChallenge, answer.copyOfRange(18, 82), car.watch.publicKey65))
    }

    @Test
    fun `small MTU splits blocks both ways`() = runTest {
        val car = SimulatedCar()
        car.fake.mtu = 60
        car.blockSize = 40
        val controller = ready(car)
        assertTrue(car.fake.writes.all { it.bytes.size <= 60 })
        assertEquals(5, car.writesOf(0x21).size)
        controller.sendCommand(CarCommand.DoorClose.code, approved)
    }

    @Test
    fun `too small MTU fails without writing`() = runTest {
        val car = SimulatedCar()
        car.fake.mtu = 31
        val controller = controllerFor(car)
        assertFailsWith<BleTransportException> { controller.connect("x") }
        assertEquals(SmartAccessState.Failed, controller.state.value)
        assertTrue(car.fake.writes.isEmpty())
    }

    @Test
    fun `bad car signature drops the link and is not acknowledged`() = runTest {
        val car = SimulatedCar()
        car.tamperSignature = true
        val controller = controllerFor(car)
        assertFailsWith<HandshakeException> { handshake(controller, car) }
        assertEquals(SmartAccessState.Failed, controller.state.value)
        assertFalse(controller.carAuthenticated)
        assertEquals(BleLinkState.Disconnected, car.fake.linkState.value)
        assertFalse(car.writesOf(0x11).any { it.bytes[1].toInt() == 2 })
    }

    @Test
    fun `pinned SAM key mismatch is rejected`() = runTest {
        val car = SimulatedCar()
        val learned = mutableListOf<ByteArray>()
        val controller = controllerFor(car, pin = SyntheticKeyPair.generate().publicKey65, learned = learned)
        assertFailsWith<HandshakeException> { handshake(controller, car) }
        assertEquals(SmartAccessState.Failed, controller.state.value)
        assertTrue(learned.isEmpty())
    }

    @Test
    fun `matching pin is not learned again`() = runTest {
        val car = SimulatedCar()
        val learned = mutableListOf<ByteArray>()
        val controller = controllerFor(car, pin = car.sam.publicKey65, learned = learned)
        handshake(controller, car)
        assertEquals(SmartAccessState.Ready, controller.state.value)
        assertTrue(learned.isEmpty())
    }

    @Test
    fun `broken stored pin does not block connecting`() = runTest {
        val car = SimulatedCar()
        val learned = mutableListOf<ByteArray>()
        val controller = controllerFor(car, pin = ByteArray(65), learned = learned)
        handshake(controller, car)
        assertContentEquals(car.sam.publicKey65, learned.single())
    }

    @Test
    fun `status alone is not enough without car authentication`() = runTest {
        val car = SimulatedCar()
        car.signsChallenge = false
        val controller = controllerFor(car, pin = car.sam.publicKey65, handshakeMs = 200)
        assertFailsWith<HandshakeException> { handshake(controller, car) }
        assertNotNull(controller.status.value, "İmzalı durum kabul edildi ama bağlantı hazır sayılmadı")
        assertEquals(SmartAccessState.Failed, controller.state.value)
    }

    @Test
    fun `rejected status gets no ACK and does not replace state`() = runTest {
        val car = SimulatedCar()
        val controller = ready(car)
        fun acks() = car.writesOf(0x14).size
        assertEquals(1, acks())

        car.sendStatus() // aynı sayaç: yeniden oynatma
        eventually("tekrar reddi") { controller.lastEvent.value?.message?.contains("CounterNotIncreasing") == true }
        car.counter = 5
        car.sendStatus(signedBy = SyntheticKeyPair.generate())
        eventually("imza reddi") { controller.lastEvent.value?.message?.contains("InvalidSignature") == true }
        assertEquals(1, acks())
        assertEquals(1L, controller.status.value?.counter)

        car.sendStatus()
        eventually("yeni durum") { controller.status.value?.counter == 5L && acks() == 2 }
    }

    @Test
    fun `handshake timeout is retryable`() = runTest {
        val controller = controllerFor(SimulatedCar(), handshakeMs = 50)
        assertTrue(assertFailsWith<HandshakeException> { controller.connect("x") }.retryable)
        assertEquals(SmartAccessState.Failed, controller.state.value)
    }

    @Test
    fun `missing or malformed certificate never opens the radio`() = runTest {
        for (certificate in listOf(null, ByteArray(246))) {
            val car = SimulatedCar()
            val controller = controllerFor(car, certificate = { certificate })
            assertFailsWith<HandshakeException> { controller.connect("x") }
            assertTrue(car.fake.connectedIds.isEmpty())
            assertEquals(SmartAccessState.Failed, controller.state.value)
        }
    }

    @Test
    fun `without the car's Bluetooth identity the radio stays closed`() = runTest {
        val car = SimulatedCar()
        val controller = controllerFor(car, bluetooth = null)
        // El sıkışma hatası sayılsaydı yenilenen sertifika boşuna geri alınırdı.
        val error = assertFailsWith<BleTransportException> { controller.connect("x") }
        assertFalse(error.retryable)
        assertEquals(0, car.fake.scanCalls)
        assertTrue(car.fake.connectedIds.isEmpty())
        assertEquals(SmartAccessState.Failed, controller.state.value)
    }

    // ---------------------------------------------------------------- scan and link loss

    @Test
    fun `scan picks the remembered car and times out when absent`() = runTest {
        val car = SimulatedCar()
        car.fake.scanResults += BleScanResult("lamp", "Lamba", -30)
        car.fake.scanResults += BleScanResult("car-1", "Example Car 1", -50)
        val controller = controllerFor(car)
        val connected = attempt { controller.connect() }
        eventually("el sıkışma") { controller.state.value == SmartAccessState.Handshaking }
        car.requestCertificate()
        connected.await().getOrThrow()
        assertEquals(listOf("car-1"), car.fake.connectedIds)
        assertEquals(RememberedCar("car-1", "Example Car 1"), controller.connectedCar)
        assertEquals(listOf(TEST_BLUETOOTH), car.fake.discovered)

        // Araç hatırlanıyorsa taramada görülen başka bir araç kabul edilmez.
        val other = controllerFor(car, scanMs = 50)
        assertFailsWith<BleTransportException> { other.connect(name = "Example Car 2") }
        assertEquals(listOf("car-1"), car.fake.connectedIds)

        val empty = controllerFor(SimulatedCar(), scanMs = 50)
        assertFailsWith<BleTransportException> { empty.connect() }
    }

    @Test
    fun `disconnect during scan never connects`() = runTest {
        val car = SimulatedCar()
        val controller = controllerFor(car)
        val connecting = attempt { controller.connect() }
        eventually("tarama") { controller.state.value == SmartAccessState.Scanning }
        controller.disconnect()
        assertTrue(connecting.await().exceptionOrNull() is CancellationException)
        assertEquals(SmartAccessState.Disconnected, controller.state.value)
        assertTrue(car.fake.connectedIds.isEmpty())
    }

    @Test
    fun `cancelling the caller of connect tears the session down`() = runTest {
        val car = SimulatedCar()
        val controller = controllerFor(car)
        val connecting = backgroundScope.async { controller.connect("x") }
        eventually("el sıkışma") { controller.state.value == SmartAccessState.Handshaking }
        connecting.cancel()
        connecting.join()
        assertEquals(SmartAccessState.Disconnected, controller.state.value)
        assertEquals(BleLinkState.Disconnected, car.fake.linkState.value)
        handshake(controller, car)
        assertEquals(SmartAccessState.Ready, controller.state.value)
    }

    @Test
    fun `second connect cannot slip through`() = runTest {
        val controller = controllerFor(SimulatedCar())
        attempt { controller.connect() }
        eventually("tarama") { controller.state.value == SmartAccessState.Scanning }
        assertFailsWith<HandshakeException> { controller.connect("x") }
        assertEquals(SmartAccessState.Scanning, controller.state.value)
    }

    @Test
    fun `link loss drops readiness and reconnect works`() = runTest {
        val car = SimulatedCar()
        val controller = ready(car)
        car.fake.dropLink()
        eventually("kopma") { controller.state.value == SmartAccessState.Disconnected }
        val count = car.fake.writes.size
        assertRejected(CommandRejection.NotReady) { controller.sendCommand(0x01, approved) }
        assertEquals(count, car.fake.writes.size)

        car.counter = 2
        handshake(controller, car)
        assertEquals(SmartAccessState.Ready, controller.state.value)
        assertEquals(2L, controller.status.value?.counter)
    }

    @Test
    fun `forgetting the car allows a different SAM key`() = runTest {
        val car = SimulatedCar()
        val controller = ready(car)
        controller.forgetCar()
        assertFalse(controller.hasSamPublicKey)
        assertNull(controller.status.value)
        assertNull(controller.connectedCar)
        assertEquals(SmartAccessState.Disconnected, controller.state.value)

        car.sam = SyntheticKeyPair.generate()
        handshake(controller, car) // sayaç da yeni anahtarla baştan başlar
        assertEquals(SmartAccessState.Ready, controller.state.value)
        assertEquals(1L, controller.status.value?.counter)
    }

    // ---------------------------------------------------------------- commands

    @Test
    fun `every command is signed over the car challenge and written once`() = runTest {
        val car = SimulatedCar()
        val controller = ready(car)
        val year = java.time.Instant.ofEpochMilli(now)
        for (command in CarCommand.entries) {
            val mark = car.fake.writes.size
            assertEquals(command, controller.sendCommand(command.code, approved).command)
            assertEquals(SmartAccessState.Ready, controller.state.value)
            val writes = car.fake.writes.drop(mark).map { it.bytes }
            assertEquals(2, writes.size, "Komut yalnızca bir kez yazılır")
            assertEquals("1300000001000000", writes[0].toHex())
            assertEquals("2301520052000100", writes[1].copyOf(8).toHex())
            val payload = writes[1].copyOfRange(8, writes[1].size)
            assertEquals(byteArrayOf(command.code.toByte()).toHex() + "07ea010f0a1e04", payload.copyOf(8).toHex(), "$year")
            assertContentEquals(car.commandChallenge, payload.copyOfRange(8, 18))
            assertTrue(
                EcdsaP256.verify(payload.copyOf(18), payload.copyOfRange(18, payload.size), car.watch.publicKey65)
            )
        }
    }

    @Test
    fun `closed gates write nothing`() = runTest {
        val car = SimulatedCar()
        car.status = ByteArray(15) // canStart == 0
        val controller = ready(car)
        val before = car.fake.writes.size
        for ((command, approval, rejection) in listOf(
            Triple(0x01, CommandApproval(false, true), CommandRejection.NotApproved),
            Triple(0x01, CommandApproval(true, false), CommandRejection.NotApproved),
            Triple(0x03, approved, CommandRejection.UnsupportedCommand),
            Triple(0x06, approved, CommandRejection.UnsupportedCommand),
            Triple(0x0e, approved, CommandRejection.EngineNotStartable),
        )) {
            assertRejected(rejection) { controller.sendCommand(command, approval) }
        }
        // Tam sınırda taze; 1 ms sonra bayat; geri alınmış saat de bayat.
        now += 15_000
        controller.sendCommand(0x01, approved)
        val afterFresh = car.fake.writes.size
        assertEquals(before + 2, afterFresh)
        for (shift in listOf(1L, -15_002L)) {
            now += shift
            assertRejected(CommandRejection.StaleStatus) { controller.sendCommand(0x02, approved) }
        }
        assertEquals(afterFresh, car.fake.writes.size)
    }

    @Test
    fun `command before connection is rejected`() = runTest {
        val car = SimulatedCar()
        val controller = controllerFor(car)
        assertRejected(CommandRejection.NotReady) { controller.sendCommand(0x01, approved) }
        assertTrue(car.fake.writes.isEmpty())
    }

    @Test
    fun `missing challenge sends no command and second command is busy`() = runTest {
        val car = SimulatedCar()
        car.answersCommands = false
        val controller = ready(car, commandMs = 300)
        val first = attempt { controller.sendCommand(0x01, approved) }
        eventually("komut yolda") { controller.state.value == SmartAccessState.CommandInFlight }
        assertRejected(CommandRejection.Busy) { controller.sendCommand(0x02, approved) }
        assertTrue(first.await().exceptionOrNull() is CommandFailedException)
        assertTrue(car.writesOf(0x23).isEmpty())
        assertEquals(SmartAccessState.Ready, controller.state.value)
    }

    @Test
    fun `unexpected ACK is uncertain and not retried`() = runTest {
        val car = SimulatedCar()
        car.commandAck = IlcMessage(0x12, ILC_STATE_PACK_COMPLETE, 81, 1)
        val controller = ready(car)
        val error = assertFailsWith<CommandFailedException> { controller.sendCommand(0x04, approved) }
        assertTrue("BELİRSİZ" in error.message.orEmpty())
        delay(10_000)
        assertEquals(1, car.writesOf(0x23).size)
    }

    @Test
    fun `link loss during a command fails without retry`() = runTest {
        val car = SimulatedCar()
        car.answersCommands = false
        val controller = ready(car)
        val command = attempt { controller.sendCommand(0x01, approved) }
        eventually("komut yolda") { controller.state.value == SmartAccessState.CommandInFlight }
        car.fake.dropLink()
        assertTrue(command.await().exceptionOrNull() is CommandFailedException)
        assertEquals(SmartAccessState.Disconnected, controller.state.value)
        assertTrue(car.writesOf(0x23).isEmpty())
    }

    @Test
    fun `command finishes even if the caller goes away`() = runTest {
        val car = SimulatedCar()
        car.answersCommands = false
        val controller = ready(car)
        val caller = attempt { controller.sendCommand(0x01, approved) }
        eventually("komut yolda") { controller.state.value == SmartAccessState.CommandInFlight }
        caller.cancel()
        car.fake.emitBlocks(SmartAccessChar.Command, carHlc(0x27, car.commandChallenge))
        eventually("komut bitti") { controller.state.value == SmartAccessState.Ready }
        assertEquals(1, car.writesOf(0x23).size)
    }

    @Test
    fun `signing failure sends no command`() = runTest {
        val car = SimulatedCar()
        val controller = controllerFor(
            car,
            signer = WatchSigner { if (it.size == 10) car.watch.sign(it) else error("imza yok") },
        )
        handshake(controller, car)
        assertFailsWith<CommandFailedException> { controller.sendCommand(0x01, approved) }
        assertTrue(car.writesOf(0x23).isEmpty())
    }
}
