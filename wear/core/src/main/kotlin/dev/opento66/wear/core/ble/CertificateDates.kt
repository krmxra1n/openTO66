package dev.opento66.wear.core.ble

import java.time.DateTimeException
import java.time.LocalDateTime
import java.time.ZoneOffset

/**
 * Araç sertifikasının (0x21) geçerlilik tarihleri.
 *
 * Kısa sertifikanın gövdesi: sürüm (1), kullanıcı (16), VIN (17), veriliş (6),
 * bitiş (6), bayraklar (8), açık anahtar (65). Tarih: dakika, saat, gün, ay, yıl
 * (2 bayt, küçük uç önce), UTC. Telefondaki eşi:
 * `lib/src/digitalkey/certificate_dates.dart`.
 */
internal class CertificateDates private constructor(val issuedAtMs: Long, val expiresAtMs: Long) {
    /**
     * Süresinin dörtte biri geçen sertifika yenilenir: bir yıllıkta yaklaşık üç
     * ay. O gün olmazsa kalan dokuz ay boyunca yeniden denenir.
     */
    fun needsRenewal(nowMs: Long): Boolean = nowMs >= issuedAtMs + (expiresAtMs - issuedAtMs) / 4

    fun isExpired(nowMs: Long): Boolean = nowMs >= expiresAtMs

    companion object {
        /** Beklenen biçimde değilse null; o zaman tarihe dayalı karar verilmez. */
        fun of(certificate: ByteArray): CertificateDates? {
            val issued = dateAt(certificate, 34) ?: return null
            val expires = dateAt(certificate, 40) ?: return null
            return if (expires > issued) CertificateDates(issued, expires) else null
        }

        private fun dateAt(bytes: ByteArray, offset: Int): Long? {
            if (bytes.size < offset + 6) return null
            fun at(index: Int) = bytes[offset + index].toInt() and 0xff
            val year = at(4) or (at(5) shl 8)
            if (year !in 2020..2100) return null
            return try {
                // 31 Şubat gibi tarihler kaydırılmaz, reddedilir.
                LocalDateTime.of(year, at(3), at(2), at(1), at(0)).toInstant(ZoneOffset.UTC).toEpochMilli()
            } catch (_: DateTimeException) {
                null
            }
        }
    }
}
