package dev.opento66.wear.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.rotate
import kotlin.math.roundToInt

/**
 * Kapsül çizgilerden oluşan gösterge. Batarya tam daire, klima 270° yaydır.
 * [fraction] çizim sırasında okunur: halka dolarken ekran yeniden kurulmaz.
 */
@Composable
internal fun TickRing(
    fraction: () -> Float,
    modifier: Modifier,
    count: Int = 60,
    /** Derece; 0 tepe noktasıdır ve saat yönünde artar. */
    start: Float = 0f,
    sweep: Float = 360f,
    /** Çizginin yay üzerindeki yerine (0..1) göre rengi. */
    shade: (Float) -> Color,
) {
    Canvas(modifier) {
        val side = size.minDimension
        val length = side * 0.062f
        val width = side * 0.023f
        val steps = if (sweep < 360f) count - 1 else count
        val lit = (fraction() * count).roundToInt()
        for (index in 0 until count) {
            val position = index.toFloat() / steps
            rotate(start + sweep * position) {
                drawRoundRect(
                    color = if (index < lit) shade(position) else Theme.track,
                    topLeft = Offset(center.x - width / 2, center.y - side / 2),
                    size = Size(width, length),
                    cornerRadius = CornerRadius(width / 2),
                )
            }
        }
    }
}

/** Halkanın içindeki, dokunulabilir olduğunu gösteren hafif ışıklı tabak. */
@Composable
internal fun Dish(modifier: Modifier) {
    Box(
        modifier.drawBehind {
            drawCircle(
                Brush.radialGradient(
                    listOf(Color(0xFF192847), Color(0xFF05070C)),
                    center = Offset(size.width * 0.5f, size.height * 0.34f),
                    radius = size.width * 0.62f,
                ),
            )
        },
    )
}
