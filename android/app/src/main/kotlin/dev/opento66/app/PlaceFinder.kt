package dev.opento66.app

import android.content.Context
import android.location.Address
import android.location.Geocoder
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.concurrent.Executors

/**
 * `dev.opento66/places`: yer adını telefonun adres bulucusuyla konuma çevirir.
 * Aranan metin ve sonuç loglanmaz.
 */
class PlaceFinder(private val context: Context) : MethodChannel.MethodCallHandler {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val query = call.argument<String>("query")?.trim()
        if (call.method != "find" || query.isNullOrEmpty()) {
            result.notImplemented()
            return
        }
        val lat = call.argument<Double>("lat")
        val lng = call.argument<Double>("lng")
        worker.execute {
            val found = try {
                find(query.take(300), lat, lng)
            } catch (_: Exception) {
                emptyList()
            }
            main.post { result.success(found) }
        }
    }

    fun close() = worker.shutdown()

    @Suppress("DEPRECATION") // Eşzamanlı sürüm arka planda çağrılır ve her API'de çalışır.
    private fun find(query: String, lat: Double?, lng: Double?): List<Map<String, Any?>> {
        if (!Geocoder.isPresent()) return emptyList()
        val geocoder = Geocoder(context, Locale("tr", "TR"))
        val near = if (lat != null && lng != null) {
            geocoder.getFromLocationName(
                query, MAX,
                (lat - BOX).coerceAtLeast(-90.0), (lng - BOX).coerceAtLeast(-180.0),
                (lat + BOX).coerceAtMost(90.0), (lng + BOX).coerceAtMost(180.0),
            )
        } else null
        val list = if (near.isNullOrEmpty()) geocoder.getFromLocationName(query, MAX) else near
        return list.orEmpty().filter { it.hasLatitude() && it.hasLongitude() }.map(::toMap)
    }

    private fun toMap(a: Address): Map<String, Any?> = mapOf(
        "lat" to a.latitude,
        "lng" to a.longitude,
        "countryName" to a.countryName,
        "city" to a.adminArea,
        "district" to (a.subAdminArea ?: a.locality),
        "street" to a.thoroughfare,
        "houseNumber" to a.subThoroughfare,
        "postalCode" to a.postalCode,
    )

    private companion object {
        const val MAX = 5
        const val BOX = 0.15 // yaklaşık 15 km
    }
}
