package dev.opento66.wear.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.min
import dev.opento66.wear.core.model.WatchVehicleData
import dev.opento66.wear.core.presentation.VehicleDetails

/** Dört lastik, araca üstten bakıldığındaki yerlerinde. Değerler yorumlanmaz. */
@Composable
internal fun TiresPage(vehicle: WatchVehicleData?) {
    val details = remember(vehicle) { vehicle?.let(VehicleDetails::of) }
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val side = min(maxWidth, maxHeight)
        val u = side / 192
        if (details == null || !details.hasTires) {
            Label("Lastik verisi yok", u * 16, Modifier.size(u * 160, u * 24), Theme.secondary)
            return@BoxWithConstraints
        }
        Box(Modifier.size(side)) {
            Label("Lastikler", u * 15, Modifier.offset(u * 48, u * 15).size(u * 96, u * 20), Theme.blue)
            CarOutline(Modifier.offset(u * 66, u * 40).size(u * 60, u * 116))
            details.tires.forEachIndexed { index, tire ->
                Column(
                    Modifier
                        .offset(u * if (index % 2 == 0) 8f else 128f, u * if (index < 2) 50f else 104f)
                        .size(u * 56, u * 48),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Label(tire.pressure ?: "—", u * 27, weight = FontWeight.Bold)
                    Label(tire.temperature ?: " ", u * 13, color = Theme.secondary, weight = FontWeight.Medium)
                }
            }
            details.pressureUnit?.let {
                Label(it, u * 13, Modifier.offset(u * 56, u * 160).size(u * 80, u * 18), Theme.secondary)
            }
        }
    }
}

/** 60x116 birimlik çizim: tekerlekler, gövde, tavan. */
@Composable
private fun CarOutline(modifier: Modifier) {
    Canvas(modifier) {
        val u = size.width / 60
        fun box(x: Float, y: Float, width: Float, height: Float, radius: Float, color: Color, line: Float? = null) {
            drawRoundRect(
                color = color,
                topLeft = Offset(x * u, y * u),
                size = Size(width * u, height * u),
                cornerRadius = CornerRadius(radius * u),
                style = if (line == null) Fill else Stroke(line * u),
            )
        }
        val wheel = Color.White.copy(alpha = 0.55f)
        for (x in listOf(0f, 52f)) for (y in listOf(18f, 76f)) box(x, y, 8f, 24f, 4f, wheel)
        box(7f, 1f, 46f, 114f, 20f, Color.Black)
        box(7f, 1f, 46f, 114f, 20f, Color.White.copy(alpha = 0.3f), line = 2f)
        box(14f, 34f, 32f, 48f, 9f, Theme.track)
    }
}
