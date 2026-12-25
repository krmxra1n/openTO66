package dev.opento66.wear.core.presentation

import dev.opento66.wear.core.ble.CarCommand
import dev.opento66.wear.core.ble.CarStatus
import dev.opento66.wear.core.ble.CommandRejectedException
import dev.opento66.wear.core.ble.CommandRejection
import dev.opento66.wear.core.controller.CarLinkPhase
import dev.opento66.wear.core.controller.CommandOutcome
import dev.opento66.wear.core.controller.WatchCertificateStatus
import dev.opento66.wear.core.controller.WatchNotice
import dev.opento66.wear.core.controller.WatchUiState
import dev.opento66.wear.core.model.WatchClimate
import dev.opento66.wear.core.model.WatchQuantity
import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeParseException
import kotlin.math.abs
import kotlin.math.floor

/** Ekranın kısa Türkçe metinleri; davranışı test edilebilsin diye çekirdektedir. */
object WatchTexts {
    enum class Tone { Locked, Unlocked, Charging, Plain, Connecting, Unavailable }

    /** Aracın tek satırlık durumu. */
    data class Headline(val text: String, val tone: Tone)

    /** Halkanın içi: bağlıyken kilit, değilken şarj ya da araç adı. */
    fun headline(phase: CarLinkPhase, status: CarStatus?, isCharging: Boolean, model: String): Headline =
        when (phase) {
            CarLinkPhase.Ready -> lock(status)
            CarLinkPhase.Connecting -> Headline("Bağlanıyor", Tone.Connecting)
            CarLinkPhase.Off, CarLinkPhase.Away, is CarLinkPhase.Blocked ->
                if (isCharging) Headline("Şarj oluyor", Tone.Charging) else Headline(model, Tone.Plain)
        }

    /** Anahtar ekranı: kilit, varsa açık kalan kapı veya cam. */
    fun keyHeadline(phase: CarLinkPhase, status: CarStatus?): Headline = when (phase) {
        CarLinkPhase.Ready -> {
            val base = lock(status)
            when {
                status?.hasOpenDoor == true -> base.copy(text = "${base.text} · Kapı açık")
                status?.hasOpenWindow == true -> base.copy(text = "${base.text} · Cam açık")
                else -> base
            }
        }
        CarLinkPhase.Connecting -> Headline("Bağlanıyor", Tone.Connecting)
        CarLinkPhase.Off, CarLinkPhase.Away -> Headline("Araç yakında değil", Tone.Unavailable)
        is CarLinkPhase.Blocked -> Headline("Bağlanılamadı", Tone.Unavailable)
    }

    private fun lock(status: CarStatus?): Headline = when (status?.isLocked) {
        true -> Headline("Kilitli", Tone.Locked)
        false -> Headline("Kilit açık", Tone.Unlocked)
        null -> Headline("Bağlı", Tone.Plain)
    }

    /** Dijital anahtar neden kullanılamıyor? Hazırsa null. */
    fun keyObstacle(s: WatchUiState): String? {
        if (!s.keyReady) {
            return if (s.notice == WatchNotice.KeyUnavailable) "Saat anahtarı oluşturulamadı" else "Hazırlanıyor"
        }
        if (!s.hasSession) return "Telefonda openTO66’yı aç"
        if (!s.hasCarBluetooth) return "Telefonda API dosyasını güncelle"
        return when (s.certificateStatus) {
            WatchCertificateStatus.Available -> null
            WatchCertificateStatus.None, WatchCertificateStatus.Requesting -> "Anahtar telefondan geliyor"
            WatchCertificateStatus.Failed -> when (s.notice) {
                WatchNotice.CertificateRejected -> "Gelen anahtar bu saate ait değil"
                WatchNotice.PhoneNotResponding -> "Telefon yanıt vermedi"
                WatchNotice.SendFailed -> "Telefona ulaşılamadı"
                else -> "Anahtar alınamadı"
            }
        }
    }

    fun commandFailure(error: Throwable): String {
        val rejection = (error as? CommandRejectedException)?.rejection ?: return "Araç onaylamadı"
        return when (rejection) {
            CommandRejection.EngineNotStartable -> "Şu an çalıştırılamıyor"
            CommandRejection.Busy -> "Önceki işlem sürüyor"
            else -> "Araca bağlanılamadı"
        }
    }

    fun commandResult(outcome: CommandOutcome, command: CarCommand): String? {
        if (outcome != CommandOutcome.Accepted) return null
        return if (command == CarCommand.CarStart) "Çalıştırma isteği iletildi" else "Araç onaylamadı"
    }

    fun climate(climate: WatchClimate?, failed: Boolean): String {
        if (failed) return "Gönderilemedi"
        val isOn = climate?.isOn ?: return "Klima"
        if (climate.isPending) return if (isOn) "Açılıyor" else "Kapanıyor"
        return if (isOn) "Açık" else "Kapalı"
    }

    /** Türkçe gösterim: 21,5 · 412 · 24.518 */
    fun number(value: Double?): String? {
        if (value == null || !value.isFinite() || abs(value) >= 1e15) return null
        // Tam sayıya çevrilen onda birler "-0" üretmez.
        val tenths = floor(abs(value) * 10 + 0.5).toLong()
        val sign = if (value < 0 && tenths != 0L) "-" else ""
        val whole = BigDecimal.valueOf(tenths / 10).toPlainString()
            .reversed().chunked(3).joinToString(".").reversed()
        val fraction = if (tenths % 10 == 0L) "" else ",${tenths % 10}"
        return "$sign$whole$fraction"
    }

    fun quantity(q: WatchQuantity?): String? {
        val number = number(q?.value) ?: return null
        return listOfNotNull(number, q?.unit).joinToString(" ")
    }

    /**
     * Araç verisinin zamanı. Telefonun veriyi çektiği an esastır; bağlam uygulama
     * açılışında yeniden okunduğundan saatin alma zamanı veriyi taze gösterebilir.
     */
    fun dataTimeMs(s: WatchUiState): Long? = s.vehicle?.fetchedAt?.let(::epochMs) ?: s.lastUpdatedAtMs

    /** Dart `toIso8601String` 3 veya 6 kesir basamağı yazar; kesir atılır. */
    private fun epochMs(iso8601: String): Long? = try {
        Instant.parse(iso8601).epochSecond * 1_000
    } catch (_: DateTimeParseException) {
        null
    }

    private val MONTHS =
        listOf("Oca", "Şub", "Mar", "Nis", "May", "Haz", "Tem", "Ağu", "Eyl", "Eki", "Kas", "Ara")

    /** "1 Ara 2027" */
    fun day(ms: Long?, zone: ZoneId = ZoneId.systemDefault()): String? {
        if (ms == null) return null
        val date = Instant.ofEpochMilli(ms).atZone(zone)
        return "${date.dayOfMonth} ${MONTHS[date.monthValue - 1]} ${date.year}"
    }

    fun updatedAgo(updatedAtMs: Long?, nowMs: Long): String? {
        if (updatedAtMs == null) return null
        val minutes = maxOf(0, nowMs - updatedAtMs) / 60_000
        if (minutes < 1) return "az önce"
        if (minutes < 60) return "$minutes dk önce"
        val hours = minutes / 60
        return if (hours < 24) "$hours sa önce" else "${hours / 24} gün önce"
    }
}
