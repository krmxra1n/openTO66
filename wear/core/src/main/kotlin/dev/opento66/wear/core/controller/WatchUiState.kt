package dev.opento66.wear.core.controller

import dev.opento66.wear.core.model.WatchClimate
import dev.opento66.wear.core.model.WatchVehicleData

/** Wear Data Layer'daki telefon bağlantısının UI'a açık özeti. */
enum class WatchLinkStatus { Starting, Connected, Disconnected }

/** Saatin araç anahtarı sertifikasının kullanıcıya gösterilebilir durumu. */
enum class WatchCertificateStatus { None, Requesting, Available, Failed }

/** UI'ın Türkçe metne çevireceği sabit bildirim kodları. Ham hata metni yoktur. */
enum class WatchNotice {
    SessionUpdated,
    SignedOut,
    DataDeleted,
    CertificateAvailable,
    CertificateRejected,
    UnsupportedMessage,
    SendFailed,
    KeyUnavailable,
    StorageFailed,
    PhoneNotResponding,
}

/**
 * Saat UI'ının gözlemleyeceği tek durum.
 *
 * Token, refresh token, sertifika baytı, public key veya ham hata bu sınıfta
 * YOKTUR. Araç verisi telefonun gönderdiği kimliksiz özetle sınırlıdır.
 */
data class WatchUiState(
    val link: WatchLinkStatus = WatchLinkStatus.Starting,
    val keyReady: Boolean = false,
    val hasSession: Boolean = false,
    val certificateStatus: WatchCertificateStatus = WatchCertificateStatus.None,
    val certificateExpiresAtMs: Long? = null,
    /** Telefon, aracı bulmak için gereken Bluetooth kimliklerini yolladı mı? */
    val hasCarBluetooth: Boolean = false,
    val vehicle: WatchVehicleData? = null,
    val lastUpdatedAtMs: Long? = null,
    val refreshing: Boolean = false,
    /** Telefon yanıtlayana kadar istek, sonra aracın bildirdiği durum. */
    val climate: WatchClimate? = null,
    /** Son klima isteği araca ulaşmadı. */
    val climateFailed: Boolean = false,
    val notice: WatchNotice? = null,
    val noticeId: Long = 0,
)
