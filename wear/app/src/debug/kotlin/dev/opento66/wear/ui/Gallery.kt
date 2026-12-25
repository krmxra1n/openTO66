package dev.opento66.wear.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import dev.opento66.wear.core.ble.CarCommand
import dev.opento66.wear.core.ble.CarStatus
import dev.opento66.wear.core.controller.CarLinkPhase
import dev.opento66.wear.core.controller.WatchCertificateStatus
import dev.opento66.wear.core.controller.WatchLinkStatus
import dev.opento66.wear.core.controller.WatchUiState
import dev.opento66.wear.core.model.WatchClimate
import dev.opento66.wear.core.model.WatchQuantity
import dev.opento66.wear.core.model.WatchTire
import dev.opento66.wear.core.model.WatchVehicleData

/** Emülatörde tek tek bakılacak durumlar. */
val galleryNames: List<String> = listOf(
    "ana-kilitli", "ana-baglaniyor", "ana-sarj", "ana-dusuk", "ana-uzak", "kurulum",
    "anahtar-kilitli", "anahtar-acik", "anahtar-bagaj", "anahtar-calisiyor",
    "anahtar-engel-izin", "anahtar-engel-telefon", "klima-acik", "klima-kapali", "klima-hata",
    "lastikler", "lastik-yok", "ayrintilar",
)

/** Adı verilen durumu sabit örnek veriyle tam ekran gösterir. */
@Composable
fun Gallery(name: String) {
    val state = sample(name)
    val page = when {
        name.startsWith("klima") -> 0
        name.startsWith("lastik") -> 2
        else -> 1
    }
    CompositionLocalProvider(LocalInitialItem provides if (name == "ayrintilar") 2 else 0) {
        OpenTo66Screens(state, NoActions, page)
    }
}

private object NoActions : ScreenActions {
    override fun refresh() {}
    override fun openKeys() {}
    override fun closeKeys() {}
    override fun send(command: CarCommand) {}
    override fun resolve(action: KeyObstacle.Action) {}
    override fun setStaysConnected(value: Boolean) {}
    override fun deleteWatchData() {}
    override fun setClimate(on: Boolean, targetC: Int) {}
    override fun climateShown() {}
}

private fun sample(name: String): ScreenState {
    val tire = WatchTire(WatchQuantity(2.4, "bar"), WatchQuantity(21.0, "°C"))
    val vehicle = WatchVehicleData(
        batteryPercent = when (name) {
            "ana-sarj" -> 100
            "ana-dusuk" -> 8
            else -> 58
        },
        range = WatchQuantity(if (name == "ana-dusuk") 31.0 else 170.0, "km"),
        isCharging = name == "ana-sarj",
        outsideTemp = WatchQuantity(12.0, "°C"),
        insideTemp = WatchQuantity(18.0, "°C"),
        odometer = WatchQuantity(12450.0, "km"),
        tires = if (name == "lastik-yok") {
            emptyMap()
        } else {
            listOf("frontLeft", "frontRight", "rearLeft", "rearRight").associateWith { tire }
        },
        look = "suv_gri",
    )
    val watch = WatchUiState(
        link = if (name == "ana-uzak") WatchLinkStatus.Disconnected else WatchLinkStatus.Connected,
        keyReady = true,
        hasSession = name != "kurulum",
        certificateStatus = WatchCertificateStatus.Available,
        vehicle = vehicle,
        lastUpdatedAtMs = System.currentTimeMillis() - 3 * 60_000,
        climate = WatchClimate(isOn = name == "klima-acik", targetC = 25),
        climateFailed = name == "klima-hata",
    )
    val bytes = ByteArray(CarStatus.LENGTH)
    bytes[2] = if (name == "anahtar-acik" || name == "anahtar-bagaj") 2 else 1
    bytes[7] = if (name == "anahtar-bagaj") 1 else 0
    val obstacle = when (name) {
        "anahtar-engel-izin" -> KeyObstacle(
            KeyObstacle.Icon.Permission,
            "Bluetooth izni gerekli",
            "Araca bağlanmak için",
            KeyObstacle.Action.GrantBluetooth,
        )
        "anahtar-engel-telefon" -> KeyObstacle(
            KeyObstacle.Icon.Phone,
            "Telefonda openTO66’yı aç",
            "Anahtar telefondan geliyor",
            KeyObstacle.Action.RetryCertificate,
        )
        else -> null
    }
    val phase = when (name) {
        "ana-baglaniyor" -> CarLinkPhase.Connecting
        "ana-uzak" -> CarLinkPhase.Off
        else -> CarLinkPhase.Ready
    }
    return ScreenState(
        watch = watch,
        phase = phase,
        carStatus = if (phase == CarLinkPhase.Ready) CarStatus.fromBytes(bytes) else null,
        running = CarCommand.CarStart.takeIf { name == "anahtar-calisiyor" },
        showsKeys = name.startsWith("anahtar"),
        keyObstacle = obstacle,
    )
}
