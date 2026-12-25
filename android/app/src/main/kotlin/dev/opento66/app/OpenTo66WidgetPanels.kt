package dev.opento66.app

import android.content.Context
import android.content.SharedPreferences
import android.view.View
import android.widget.RemoteViews

/**
 * Batarya halkası, şarj, klima, lastik ve kısayol widget'ları. Yalnızca gösterir
 * ve uygulamayı ilgili sayfada açar; araca komut GÖNDERMEZ.
 */
internal object OpenTo66WidgetPanels {
    private enum class Level { GREEN, RED, ORANGE, BLUE }

    fun battery(context: Context, prefs: SharedPreferences): RemoteViews {
        val d = read(prefs)
        val v = RemoteViews(context.packageName, R.layout.tw_widget_battery)
        val charging = isCharging(d)

        v.setTextViewText(R.id.tw_soc, d.soc?.let { "%$it" } ?: "—")
        v.setTextViewText(R.id.tw_range, d.rangeKm?.let { "$it km" } ?: "")

        val filled = OpenTo66WidgetRing.filledTicks(d.soc)
        v.setImageViewBitmap(R.id.tw_ring_track, OpenTo66WidgetRing.draw(filled, OpenTo66WidgetRing.COUNT))
        val active = when (level(d.soc, charging)) {
            Level.GREEN -> R.id.tw_ring_green
            Level.RED -> R.id.tw_ring_red
            Level.ORANGE -> R.id.tw_ring_orange
            Level.BLUE -> R.id.tw_ring_blue
        }
        val fill = OpenTo66WidgetRing.draw(0, filled)
        for (id in intArrayOf(R.id.tw_ring_green, R.id.tw_ring_red, R.id.tw_ring_orange, R.id.tw_ring_blue)) {
            show(v, id, id == active)
        }
        v.setImageViewBitmap(active, fill)

        // Alt satır: şarjda bitiş saati, eski veride son veri saati.
        val status = when {
            !d.hasData -> context.getString(R.string.tw_open_app)
            charging -> d.eta ?: "Şarjda"
            d.stale -> lastData(context, d)
            else -> ""
        }
        show(v, R.id.tw_bolt, charging)
        show(v, R.id.tw_status_row, status.isNotEmpty())
        v.setTextViewText(R.id.tw_status, status)

        fade(v, d.hasData && d.stale)
        val description = describeBattery(d, status)
        v.setContentDescription(R.id.tw_root, description)
        val target = if (charging) {
            OpenTo66WidgetRenderer.TARGET_CHARGING
        } else {
            OpenTo66WidgetRenderer.TARGET_VEHICLE
        }
        tap(context, v, R.id.tw_root, target)
        return v
    }

    fun charge(context: Context, prefs: SharedPreferences): RemoteViews {
        val d = read(prefs)
        val v = RemoteViews(context.packageName, R.layout.tw_widget_charge)
        val charging = isCharging(d)

        val title = when {
            !d.hasData -> context.getString(R.string.tw_open_app)
            charging -> "Şarj oluyor"
            // Eski veriden "şarjda değil" sonucu da çıkmaz.
            d.stale -> "Şarj"
            else -> "Şarjda değil"
        }
        val updated = if (d.hasData && !charging) lastData(context, d) else ""
        val first = if (charging) d.power ?: "—" else d.energy ?: "—"
        val second = if (charging) {
            "Bitiş ${d.eta ?: "—"}"
        } else {
            d.rangeKm?.let { "$it km" } ?: "—"
        }
        val third = if (charging) d.remaining ?: "" else ""

        v.setTextViewText(R.id.tw_charge_title, title)
        show(v, R.id.tw_bolt, charging)
        v.setTextViewText(R.id.tw_charge_updated, updated)
        v.setTextViewText(R.id.tw_soc, d.soc?.let { "%$it" } ?: "—")
        v.setTextViewText(R.id.tw_charge_first, first)
        v.setTextViewText(R.id.tw_charge_second, second)
        v.setTextViewText(R.id.tw_charge_third, third)
        show(v, R.id.tw_charge_third, third.isNotEmpty())

        val active = when (level(d.soc, charging)) {
            Level.GREEN -> R.id.tw_bar_green
            Level.RED -> R.id.tw_bar_red
            Level.ORANGE -> R.id.tw_bar_orange
            Level.BLUE -> R.id.tw_bar_blue
        }
        for (id in intArrayOf(R.id.tw_bar_green, R.id.tw_bar_red, R.id.tw_bar_orange, R.id.tw_bar_blue)) {
            show(v, id, id == active)
        }
        v.setProgressBar(active, 100, d.soc?.coerceIn(0, 100) ?: 0, false)

        fade(v, d.hasData && d.stale)
        val detail = listOf(title, first, second, third, updated)
            .filter { it.isNotEmpty() && it != "—" }
            .joinToString(", ")
        v.setContentDescription(
            R.id.tw_root,
            if (d.hasData) "Batarya yüzde ${d.soc}. $detail" else title,
        )
        tap(context, v, R.id.tw_root, OpenTo66WidgetRenderer.TARGET_CHARGING)
        return v
    }

    fun climate(context: Context, prefs: SharedPreferences): RemoteViews {
        val d = read(prefs)
        val v = RemoteViews(context.packageName, R.layout.tw_widget_climate)
        val known = d.updatedMs != null

        val inside = d.inside?.takeIf { known }?.let { "$it°" } ?: "—"
        val outside = "Dışarıda " + (d.outside?.takeIf { known }?.let { "$it°" } ?: "—")
        val status = when {
            !known -> context.getString(R.string.tw_open_app)
            d.stale -> lastData(context, d)
            else -> ""
        }
        v.setTextViewText(R.id.tw_inside, inside)
        v.setTextViewText(R.id.tw_outside, outside)
        // Veri güncelse "Ayarla" hapı, değilse durum yazısı.
        show(v, R.id.tw_pill, status.isEmpty())
        show(v, R.id.tw_status, status.isNotEmpty())
        v.setTextViewText(R.id.tw_status, status)

        fade(v, known && d.stale)
        v.setContentDescription(
            R.id.tw_root,
            if (known) {
                "Klima. İç sıcaklık ${d.inside?.let { "$it derece" } ?: "bilinmiyor"}. $outside. $status"
            } else {
                "Klima. $status"
            },
        )
        tap(context, v, R.id.tw_root, OpenTo66WidgetRenderer.TARGET_CLIMATE)
        return v
    }

    fun tires(context: Context, prefs: SharedPreferences): RemoteViews {
        val d = read(prefs)
        val v = RemoteViews(context.packageName, R.layout.tw_widget_tires)
        val known = d.updatedMs != null

        val fl = d.tireFl?.takeIf { known } ?: "—"
        val fr = d.tireFr?.takeIf { known } ?: "—"
        val rl = d.tireRl?.takeIf { known } ?: "—"
        val rr = d.tireRr?.takeIf { known } ?: "—"
        val unit = d.tireUnit ?: ""
        val status = when {
            !known -> context.getString(R.string.tw_open_app)
            d.stale -> lastData(context, d)
            else -> unit
        }
        v.setTextViewText(R.id.tw_tire_fl, fl)
        v.setTextViewText(R.id.tw_tire_fr, fr)
        v.setTextViewText(R.id.tw_tire_rl, rl)
        v.setTextViewText(R.id.tw_tire_rr, rr)
        v.setTextViewText(R.id.tw_status, status)

        fade(v, known && d.stale)
        v.setContentDescription(
            R.id.tw_root,
            if (known) {
                "Lastik basıncı. Sol ön $fl, sağ ön $fr, sol arka $rl, sağ arka $rr $unit. " +
                    if (d.stale) status else ""
            } else {
                "Lastik basıncı. $status"
            },
        )
        tap(context, v, R.id.tw_root, OpenTo66WidgetRenderer.TARGET_VEHICLE)
        return v
    }

    /** Veri göstermez; her düğme kendi sayfasını açar. */
    fun shortcuts(context: Context): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.tw_widget_shortcuts)
        tap(context, v, R.id.tw_btn_key, OpenTo66WidgetRenderer.TARGET_KEY)
        tap(context, v, R.id.tw_btn_climate, OpenTo66WidgetRenderer.TARGET_CLIMATE)
        tap(context, v, R.id.tw_btn_charging, OpenTo66WidgetRenderer.TARGET_CHARGING)
        tap(context, v, R.id.tw_btn_route, OpenTo66WidgetRenderer.TARGET_ROUTE)
        return v
    }

    private fun read(prefs: SharedPreferences) =
        OpenTo66WidgetData.read(prefs, System.currentTimeMillis())

    /** Eski veride şarj iddiası yapılmaz. */
    private fun isCharging(d: OpenTo66WidgetData) = d.hasData && d.charging && !d.stale

    private fun level(soc: Int?, charging: Boolean) = when {
        charging -> Level.GREEN
        soc != null && soc <= 10 -> Level.RED
        soc != null && soc <= 20 -> Level.ORANGE
        else -> Level.BLUE
    }

    private fun lastData(context: Context, d: OpenTo66WidgetData): String =
        d.updatedText?.let { "Son veri $it" } ?: context.getString(R.string.tw_open_app)

    private fun describeBattery(d: OpenTo66WidgetData, status: String): String {
        if (!d.hasData) return status
        val range = d.rangeKm?.let { ", menzil $it kilometre" } ?: ""
        return "Batarya yüzde ${d.soc}$range. $status"
    }

    private fun show(v: RemoteViews, id: Int, visible: Boolean) {
        v.setViewVisibility(id, if (visible) View.VISIBLE else View.GONE)
    }

    private fun fade(v: RemoteViews, faded: Boolean) {
        v.setFloat(R.id.tw_content, "setAlpha", if (faded) 0.5f else 1f)
    }

    private fun tap(context: Context, v: RemoteViews, id: Int, target: String) {
        v.setOnClickPendingIntent(id, OpenTo66WidgetRenderer.openApp(context, target))
    }
}
