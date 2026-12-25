package dev.opento66.wear.core.presentation

import dev.opento66.wear.core.model.WatchQuantity
import dev.opento66.wear.core.model.WatchVehicleData
import kotlin.math.truncate
import kotlin.math.withSign

/**
 * Telefonun gönderdiği araç özetinin sayfalara bölünmüş hâli. Değeri olmayan
 * alan gösterilmez; konum ve kimlik bilgisi yoktur.
 */
data class VehicleDetails(
    val rows: List<Row>,
    /** Ön sol, ön sağ, arka sol, arka sağ. */
    val tires: List<Tire>,
    val pressureUnit: String?,
    /** Tam derece; klima kadranının altına sığar. */
    val inside: String?,
    val outside: String?,
) {
    data class Row(val title: String, val value: String)
    data class Tire(val pressure: String?, val temperature: String?)

    val hasTires: Boolean get() = tires.any { it.pressure != null || it.temperature != null }

    companion object {
        fun of(v: WatchVehicleData): VehicleDetails {
            val tires = listOf("frontLeft", "frontRight", "rearLeft", "rearRight").map { v.tires[it] }
            return VehicleDetails(
                rows = listOfNotNull(
                    row("Kilometre", WatchTexts.quantity(v.odometer)),
                    row("Batarya", WatchTexts.quantity(WatchQuantity(v.batteryEnergyKwh, "kWh"))),
                    row("Şarj", v.chargeMode.takeIf { v.isCharging == true }),
                    row("Sürüş", v.driveMode),
                    row("12 V akü", v.lowVoltagePercent?.let { "%$it" }),
                ),
                tires = tires.map { tire ->
                    Tire(WatchTexts.number(tire?.pressure?.value), degrees(tire?.temperature?.value))
                },
                pressureUnit = tires.firstNotNullOfOrNull { it?.pressure?.unit },
                inside = degrees(v.insideTemp?.value?.let(::wholeDegree)),
                outside = degrees(v.outsideTemp?.value?.let(::wholeDegree)),
            )
        }

        private fun row(title: String, value: String?): Row? = value?.let { Row(title, it) }

        /** Yarımlar sıfırdan uzağa yuvarlanır (Saat uygulamasıyla aynı). */
        private fun wholeDegree(value: Double): Double = truncate(value + 0.5.withSign(value))

        private fun degrees(value: Double?): String? = WatchTexts.number(value)?.let { "$it°" }
    }
}
