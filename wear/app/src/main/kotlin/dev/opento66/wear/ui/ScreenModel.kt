package dev.opento66.wear.ui

import dev.opento66.wear.core.ble.CarCommand
import dev.opento66.wear.core.ble.CarStatus
import dev.opento66.wear.core.controller.CarLinkPhase
import dev.opento66.wear.core.controller.WatchUiState

/** Ekranların gördüğü her şey. Token, sertifika ve anahtar değerleri buraya hiç gelmez. */
data class ScreenState(
    val watch: WatchUiState = WatchUiState(),
    val phase: CarLinkPhase = CarLinkPhase.Off,
    val carStatus: CarStatus? = null,
    /** Sonucu beklenen ve az önce tamamlanan komut. */
    val running: CarCommand? = null,
    val done: CarCommand? = null,
    val commandMessage: String? = null,
    val refreshFailure: String? = null,
    /** Anahtar düğmeleri açık mı? */
    val showsKeys: Boolean = false,
    /** Uygulama kapalıyken de araç yakınında bağlansın mı? */
    val staysConnected: Boolean = true,
    /** Anahtar neden kullanılamıyor? Hazırsa null. */
    val keyObstacle: KeyObstacle? = null,
)

data class KeyObstacle(
    val icon: Icon,
    val text: String,
    val detail: String? = null,
    val action: Action? = null,
) {
    enum class Icon { Phone, Permission, Warning }
    enum class Action(val title: String) {
        RetryCertificate("Yeniden iste"),
        GrantBluetooth("İzin ver"),
    }
}

/** Ekrandaki dokunuşlar. Uygulaması `WearRuntime`'dır; önizleme ve testte sahtesi verilir. */
interface ScreenActions {
    fun refresh()

    /** Halkaya dokunuldu ya da kadrandaki anahtar kısayolu kullanıldı. */
    fun openKeys()

    /** Anahtar ekranı kapandı: araca henüz yazılmamış komuttan vazgeçilir. */
    fun closeKeys()

    /** Dokunuş onaydır: komut hemen (bağlantı kuruluyorsa kurulunca) bir kez gider. */
    fun send(command: CarCommand)
    fun resolve(action: KeyObstacle.Action)
    fun setStaysConnected(value: Boolean)
    fun deleteWatchData()
    fun setClimate(on: Boolean, targetC: Int)

    /** Klima sayfası açıldı: araç durumu bilinmiyorsa telefondan istenir. */
    fun climateShown()
}
