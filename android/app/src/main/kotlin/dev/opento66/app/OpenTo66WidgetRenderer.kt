package dev.opento66.app

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.view.View
import android.widget.RemoteViews
import java.io.File

/**
 * RemoteViews üretici (küçük 2x2 ve orta 4x2). Yalnızca gösterir; dokununca
 * uygulamayı açar (şarjdaysa Şarj ekranı). Araca komut GÖNDERMEZ.
 */
internal object OpenTo66WidgetRenderer {
    const val ACTION_OPEN = "dev.opento66.app.action.OPEN_FROM_WIDGET"
    const val EXTRA_TARGET = "target"
    const val TARGET_CHARGING = "charging"
    const val TARGET_VEHICLE = "vehicle"
    const val TARGET_CLIMATE = "climate"
    const val TARGET_KEY = "key"
    const val TARGET_ROUTE = "route"

    /** MainActivity'nin kabul ettiği dokunma hedefleri (docs/WIDGETLAR.md). */
    val TARGETS = setOf(
        TARGET_VEHICLE, TARGET_CHARGING, TARGET_CLIMATE, TARGET_KEY, TARGET_ROUTE,
    )

    private const val SEGMENTS = 24

    private val SEG_IDS = intArrayOf(
        R.id.tw_seg_0, R.id.tw_seg_1, R.id.tw_seg_2, R.id.tw_seg_3,
        R.id.tw_seg_4, R.id.tw_seg_5, R.id.tw_seg_6, R.id.tw_seg_7,
        R.id.tw_seg_8, R.id.tw_seg_9, R.id.tw_seg_10, R.id.tw_seg_11,
        R.id.tw_seg_12, R.id.tw_seg_13, R.id.tw_seg_14, R.id.tw_seg_15,
        R.id.tw_seg_16, R.id.tw_seg_17, R.id.tw_seg_18, R.id.tw_seg_19,
        R.id.tw_seg_20, R.id.tw_seg_21, R.id.tw_seg_22, R.id.tw_seg_23,
    )

    fun render(context: Context, prefs: SharedPreferences, medium: Boolean): RemoteViews {
        val d = OpenTo66WidgetData.read(prefs, System.currentTimeMillis())
        val v = RemoteViews(
            context.packageName,
            if (medium) R.layout.tw_widget_medium else R.layout.tw_widget_small,
        )

        // Batarya % ve menzil.
        v.setTextViewText(R.id.tw_soc, d.soc?.toString() ?: "—")
        v.setViewVisibility(R.id.tw_soc_unit, if (d.soc != null) View.VISIBLE else View.GONE)
        v.setTextViewText(R.id.tw_range, d.rangeKm?.let { "$it km" } ?: "")

        // Şarj / son veri satırı. Eski veride şarj iddiası yapılmaz.
        val showCharging = d.hasData && d.charging && !d.stale
        val statusText: String = when {
            !d.hasData -> context.getString(R.string.tw_open_app)
            showCharging -> chargingText(d, medium)
            d.updatedText != null -> "Son veri ${d.updatedText}"
            else -> context.getString(R.string.tw_open_app)
        }
        v.setViewVisibility(R.id.tw_bolt, if (showCharging) View.VISIBLE else View.GONE)
        v.setViewVisibility(R.id.tw_status_charge, if (showCharging) View.VISIBLE else View.GONE)
        v.setViewVisibility(R.id.tw_status, if (showCharging) View.GONE else View.VISIBLE)
        v.setTextViewText(if (showCharging) R.id.tw_status_charge else R.id.tw_status, statusText)

        // Batarya çubuğu (yalnızca orta).
        if (medium) bindBar(v, d.soc)

        // Araç görseli.
        val bmp = loadCar(context, d.carPath, if (medium) 380 else 340)
        if (bmp != null) {
            v.setImageViewBitmap(R.id.tw_car, bmp)
            v.setViewVisibility(R.id.tw_car, View.VISIBLE)
        } else {
            v.setViewVisibility(R.id.tw_car, View.INVISIBLE)
        }

        // Tazelik: eski veri soluk.
        v.setFloat(R.id.tw_content, "setAlpha", if (d.hasData && d.stale) 0.5f else 1f)

        // Erişilebilirlik.
        v.setContentDescription(R.id.tw_root, describe(d, statusText))

        // Dokununca uygulamayı aç (şarjdaysa Şarj ekranı).
        val target = if (showCharging) TARGET_CHARGING else TARGET_VEHICLE
        v.setOnClickPendingIntent(R.id.tw_root, openApp(context, target))
        return v
    }

    private fun chargingText(d: OpenTo66WidgetData, medium: Boolean): String {
        if (!medium) return d.eta ?: "Şarjda"
        val parts = listOfNotNull(d.power, d.remaining)
        return if (parts.isNotEmpty()) parts.joinToString(" · ") else (d.eta ?: "Şarjda")
    }

    private fun describe(d: OpenTo66WidgetData, status: String): String {
        val soc = d.soc ?: return status
        val range = d.rangeKm?.let { ", menzil $it kilometre" } ?: ""
        return "Batarya yüzde $soc$range. $status"
    }

    private fun bindBar(v: RemoteViews, soc: Int?) {
        val level = soc?.coerceIn(0, 100)
        var filled = if (level == null) 0 else (level * SEGMENTS + 50) / 100
        if (level != null && level > 0 && filled == 0) filled = 1
        val on = when {
            level == null -> R.drawable.tw_seg_off
            level <= 10 -> R.drawable.tw_seg_red
            level <= 20 -> R.drawable.tw_seg_orange
            else -> R.drawable.tw_seg_green
        }
        for (i in 0 until SEGMENTS) {
            v.setImageViewResource(SEG_IDS[i], if (i < filled) on else R.drawable.tw_seg_off)
        }
    }

    /** Uygulamanın kendi dosya alanındaki küçük PNG; ağdan indirme yok. */
    private fun loadCar(context: Context, path: String?, maxWidth: Int): Bitmap? {
        if (path.isNullOrEmpty()) return null
        return try {
            val f = File(path)
            if (!f.isFile || !f.canonicalPath.startsWith(context.filesDir.canonicalPath)) return null
            val bmp = BitmapFactory.decodeFile(f.path) ?: return null
            if (bmp.width <= maxWidth) {
                bmp
            } else {
                val h = (bmp.height * maxWidth.toFloat() / bmp.width).toInt().coerceAtLeast(1)
                Bitmap.createScaledBitmap(bmp, maxWidth, h, true)
            }
        } catch (e: Exception) {
            null
        } catch (e: OutOfMemoryError) {
            null
        }
    }

    /** Veri URI'si YOK: Flutter'ın otomatik derin bağlantı işleyişi devreye girmez. */
    internal fun openApp(context: Context, target: String): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = ACTION_OPEN
            putExtra(EXTRA_TARGET, target)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        // Her hedefe ayrı istek kodu; yoksa ilk hedef hepsine verilir.
        val requestCode = when (target) {
            TARGET_CHARGING -> 1
            TARGET_VEHICLE -> 2
            TARGET_CLIMATE -> 3
            TARGET_KEY -> 4
            TARGET_ROUTE -> 5
            else -> 2
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
