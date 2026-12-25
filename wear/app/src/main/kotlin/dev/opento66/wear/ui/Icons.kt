package dev.opento66.wear.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** Ekranlardaki simgeler; ayrı simge kütüphanesi taşımamak için burada çizilir. */
internal object Icons {
    val locked = icon(
        fill = "M6,10H18A1.5,1.5 0,0 1,19.5 11.5V19.5A1.5,1.5 0,0 1,18 21H6A1.5,1.5 0,0 1,4.5 19.5V11.5A1.5,1.5 0,0 1,6 10Z",
        stroke = "M8,10V7.5A4,4 0,0 1,16 7.5V10",
    )
    val unlocked = icon(
        fill = "M4,10H14A1.5,1.5 0,0 1,15.5 11.5V19.5A1.5,1.5 0,0 1,14 21H4A1.5,1.5 0,0 1,2.5 19.5V11.5A1.5,1.5 0,0 1,4 10Z",
        stroke = "M13,10V7.5A4,4 0,0 1,21 7.5V10",
    )
    val trunkOpen = icon(stroke = "M5,3.5H19M12,21V8.5M6,14L12,8L18,14")
    val trunkClose = icon(stroke = "M5,20.5H19M12,3V15.5M6,10L12,16L18,10")
    val power = icon(stroke = "M12,3V11.5M7.4,6.1A8,8 0,1 0,16.6 6.1")
    val done = icon(stroke = "M4.5,12.5L10,18L19.5,6.5", width = 2.8f)
    val charging = icon(fill = "M13.5,2L5,14H11L10,22L19,10H13Z")
    val less = icon(stroke = "M5,12H19", width = 2.6f)
    val more = icon(stroke = "M5,12H19M12,5V19", width = 2.6f)
    val refresh = icon(
        stroke = "M5,10.5A7.2,7.2 0,0 1,18 8M18.5,3.5V8.5H13.5M19,13.5A7.2,7.2 0,0 1,6 16M5.5,20.5V15.5H10.5",
    )
    val permission = icon(
        fill = "M6.5,11H18.8V15C18.8,19 16,21.8 12.5,21.8C9.5,21.8 8,20 6,17L3.2,13C3,11.5 5,11 6.5,13Z",
        stroke = "M7.7,12V6M11.1,11V3.5M14.5,11V4.5M17.7,12V7",
    )
    val warning = icon(fill = "M12,2.5L23,21.5H1ZM11,9V15H13V9ZM11,16.8V19H13V16.8Z")
    val phone = icon(
        stroke = "M8,2.5H16A2,2 0,0 1,18 4.5V19.5A2,2 0,0 1,16 21.5H8A2,2 0,0 1,6 19.5V4.5A2,2 0,0 1,8 2.5ZM10.5,18.5H13.5",
        width = 1.9f,
    )

    private fun icon(fill: String? = null, stroke: String? = null, width: Float = 2.3f): ImageVector =
        ImageVector.Builder(defaultWidth = 24.dp, defaultHeight = 24.dp, viewportWidth = 24f, viewportHeight = 24f)
            .apply {
                if (fill != null) {
                    addPath(addPathNodes(fill), pathFillType = PathFillType.EvenOdd, fill = SolidColor(Color.White))
                }
                if (stroke != null) {
                    addPath(
                        addPathNodes(stroke),
                        stroke = SolidColor(Color.White),
                        strokeLineWidth = width,
                        strokeLineCap = StrokeCap.Round,
                        strokeLineJoin = StrokeJoin.Round,
                    )
                }
            }
            .build()
}

/** Süs simgesi; anlamı yanındaki yazı ya da düğmenin açıklaması taşır. */
@Composable
internal fun Glyph(icon: ImageVector, size: Dp, color: Color) {
    Image(icon, contentDescription = null, modifier = Modifier.size(size), colorFilter = ColorFilter.tint(color))
}
