package dev.opento66.wear.face

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.net.Uri
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationText
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.MonochromaticImage
import androidx.wear.watchface.complications.data.MonochromaticImageComplicationData
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.RangedValueComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.data.SmallImage
import androidx.wear.watchface.complications.data.SmallImageComplicationData
import androidx.wear.watchface.complications.data.SmallImageType
import androidx.wear.watchface.complications.datasource.ComplicationDataTimeline
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.SuspendingComplicationDataSourceService
import androidx.wear.watchface.complications.datasource.SuspendingTimelineComplicationDataSourceService
import androidx.wear.watchface.complications.datasource.TimeInterval
import androidx.wear.watchface.complications.datasource.TimelineEntry
import dev.opento66.wear.MainActivity
import dev.opento66.wear.R
import dev.opento66.wear.core.presentation.FaceLink
import dev.opento66.wear.core.presentation.FaceSnapshot
import dev.opento66.wear.core.presentation.FaceStore
import java.text.SimpleDateFormat
import java.time.Instant
import java.util.Date
import java.util.Locale

/**
 * "Batarya" kadran kısayolu: pil yüzdesi ve menzil. Veri eskiyince uygulama
 * çalışmadan zaman çizelgesi "Son veri" görünümüne geçer ve "şarjda" demez.
 */
class BatteryComplicationService : SuspendingTimelineComplicationDataSourceService() {
    override fun getPreviewData(type: ComplicationType): ComplicationData? {
        val now = System.currentTimeMillis()
        return data(type, FaceSnapshot(batteryPercent = 72, range = "294 km", updatedAtMs = now), stale = false)
    }

    override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationDataTimeline? {
        val type = request.complicationType
        val snapshot = FaceStore(FacePrefsSlot(this)).load()
        val staleNow = snapshot?.isStale(System.currentTimeMillis()) == true
        val current = data(type, snapshot, staleNow) ?: return null
        if (snapshot == null || staleNow) return ComplicationDataTimeline(current, emptyList())
        val later = data(type, snapshot, stale = true) ?: return null
        // `isStale` sürenin aşılmasını ister; bu yüzden bir saniye sonrası.
        val from = Instant.ofEpochMilli(snapshot.updatedAtMs + FaceSnapshot.STALE_AFTER_MS + 1_000)
        return ComplicationDataTimeline(current, listOf(TimelineEntry(TimeInterval(from, Instant.MAX), later)))
    }

    private fun data(type: ComplicationType, snapshot: FaceSnapshot?, stale: Boolean): ComplicationData? {
        val percent = snapshot?.batteryPercent
        val charging = snapshot?.isCharging == true && !stale
        val icon = image(this, if (charging) R.drawable.ic_face_bolt else R.drawable.ic_face_car)
        val lastData = snapshot?.let { "Son veri ${SimpleDateFormat("HH:mm", Locale.US).format(Date(it.updatedAtMs))}" }
        val summary = snapshot?.let { "%$percent · ${if (stale) lastData else it.range ?: "—"}" }
        val spoken = text(
            if (snapshot == null) {
                "openTO66. Uygulamayı aç"
            } else {
                listOfNotNull(
                    "Batarya yüzde $percent",
                    snapshot.range?.let { "menzil $it" },
                    "şarjda".takeIf { charging },
                    lastData.takeIf { stale },
                ).joinToString(", ")
            },
        )
        val tap = openApp(this, FaceLink.Home)
        return when (type) {
            ComplicationType.RANGED_VALUE ->
                RangedValueComplicationData.Builder((percent ?: 0).toFloat().coerceIn(0f, 100f), 0f, 100f, spoken)
                    .setText(text(percent?.toString() ?: "Aç"))
                    .setMonochromaticImage(icon)
                    .setTapAction(tap)
                    .build()
            ComplicationType.SHORT_TEXT ->
                ShortTextComplicationData.Builder(text(percent?.let { "%$it" } ?: "Aç"), spoken)
                    .setMonochromaticImage(icon)
                    .setTapAction(tap)
                    .build()
            ComplicationType.LONG_TEXT ->
                LongTextComplicationData.Builder(text(summary ?: "Uygulamayı aç"), spoken)
                    .setMonochromaticImage(icon)
                    .setTapAction(tap)
                    .build()
            else -> null
        }
    }
}

/** "Araç anahtarı" kadran kısayolu. Veri göstermez, yalnızca düğmeleri açar. */
class KeyComplicationService : SuspendingComplicationDataSourceService() {
    override fun getPreviewData(type: ComplicationType): ComplicationData? = data(type)

    override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationData? =
        data(request.complicationType)

    private fun data(type: ComplicationType): ComplicationData? {
        val spoken = text("Araç anahtarı")
        val tap = openApp(this, FaceLink.Key)
        val icon = image(this, R.drawable.ic_face_key)
        return when (type) {
            ComplicationType.MONOCHROMATIC_IMAGE ->
                MonochromaticImageComplicationData.Builder(icon, spoken).setTapAction(tap).build()
            ComplicationType.SMALL_IMAGE -> {
                val small = SmallImage.Builder(Icon.createWithResource(this, R.drawable.ic_face_key), SmallImageType.ICON)
                SmallImageComplicationData.Builder(small.build(), spoken).setTapAction(tap).build()
            }
            ComplicationType.SHORT_TEXT ->
                ShortTextComplicationData.Builder(text("Anahtar"), spoken)
                    .setMonochromaticImage(icon)
                    .setTapAction(tap)
                    .build()
            else -> null
        }
    }
}

private fun text(value: String): ComplicationText = PlainComplicationText.Builder(value).build()

private fun image(context: Context, resource: Int): MonochromaticImage =
    MonochromaticImage.Builder(Icon.createWithResource(context, resource)).build()

private fun openApp(context: Context, link: FaceLink): PendingIntent = PendingIntent.getActivity(
    context,
    link.ordinal,
    Intent(context, MainActivity::class.java)
        .setAction(Intent.ACTION_VIEW)
        .setData(Uri.parse(link.uri))
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
)
