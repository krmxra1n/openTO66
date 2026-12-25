package dev.opento66.wear.ui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.em
import dev.opento66.wear.core.presentation.WatchTexts

/** Telefon uygulamasının koyu teması: yeşil kilitli/şarj, turuncu açık, mavi vurgu. */
internal object Theme {
    val green = Color(0xFF30D158)
    val orange = Color(0xFFFF9F0A)
    val blue = Color(0xFF0A84FF)
    val climate = Color(0xFF32ADE6)
    val red = Color(0xFFFF453A)
    val tile = Color(0xFF222630)
    val row = Color(0xFF1A1D25)
    val track = Color(0xFF2B2E36)
    val secondary = Color.White.copy(alpha = 0.62f)

    /** Parlak zemin üstündeki yazı; güneşte beyazdan okunaklıdır. */
    val ink = Color.Black.copy(alpha = 0.88f)
}

/** Göstergelerin renk geçişi. */
internal class Shades(private val stops: List<Color>) {
    fun at(position: Float): Color {
        val scaled = position.coerceIn(0f, 1f) * (stops.size - 1)
        val index = minOf(stops.size - 2, scaled.toInt())
        return lerp(stops[index], stops[index + 1], scaled - index)
    }

    companion object {
        val battery = Shades(listOf(Theme.blue, Color(0xFF4BD6F5)))
        val charging = Shades(listOf(Color(0xFF1FA745), Color(0xFF5BE584)))
        val low = Shades(listOf(Theme.orange, Theme.red))
        val temperature = Shades(listOf(Color(0xFF5AC8FA), Theme.green, Theme.orange))
    }
}

/**
 * Tek satırlık (gerekirse küçülen) yazı. Boyut dp verilir: kadran ve düğme içindeki yazı
 * geometriye uyar, sistemin yazı ölçeğiyle taşmaz.
 */
@Composable
internal fun Label(
    text: String,
    size: Dp,
    modifier: Modifier = Modifier,
    color: Color = Color.White,
    weight: FontWeight = FontWeight.SemiBold,
    maxLines: Int = 1,
) {
    val max = with(LocalDensity.current) { size.toSp() }
    val min = with(LocalDensity.current) { (size * 0.65f).toSp() }
    BasicText(
        text = text,
        modifier = modifier,
        style = TextStyle(
            color = color,
            fontSize = max,
            fontWeight = weight,
            textAlign = TextAlign.Center,
            lineHeight = 1.15.em,
            fontFeatureSettings = "tnum",
        ),
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
        autoSize = TextAutoSize.StepBased(minFontSize = min, maxFontSize = max),
    )
}

/** Basınca hafifçe küçülür; dokunuşun algılandığı hemen görülür. */
@Composable
internal fun Modifier.pressable(enabled: Boolean = true, onClick: () -> Unit): Modifier {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    return graphicsLayer {
        val scale = if (pressed) 0.95f else 1f
        scaleX = scale
        scaleY = scale
        alpha = if (pressed) 0.8f else 1f
    }.clickable(source, indication = null, enabled = enabled, role = Role.Button, onClick = onClick)
}

/** Aracın tek satırlık durumu: renk ve simge anlamı taşır, ayrıntı yazılmaz. */
@Composable
internal fun HeadlineLabel(
    text: String,
    tone: WatchTexts.Tone,
    size: Dp,
    active: Boolean,
    modifier: Modifier = Modifier,
    maxLines: Int = 1,
) {
    val color = when (tone) {
        WatchTexts.Tone.Locked, WatchTexts.Tone.Charging -> Theme.green
        WatchTexts.Tone.Unlocked -> Theme.orange
        WatchTexts.Tone.Plain -> Color.White
        WatchTexts.Tone.Connecting, WatchTexts.Tone.Unavailable -> Theme.secondary
    }
    val icon = when (tone) {
        WatchTexts.Tone.Locked -> Icons.locked
        WatchTexts.Tone.Unlocked -> Icons.unlocked
        else -> null
    }
    // Nabız yalnız ekranda görünürken döner.
    val pulse = if (tone == WatchTexts.Tone.Connecting && active) {
        rememberInfiniteTransition(label = "bekleme").animateFloat(
            initialValue = 1f,
            targetValue = 0.4f,
            animationSpec = infiniteRepeatable(tween(700), RepeatMode.Reverse),
            label = "nabız",
        )
    } else {
        null
    }
    Row(
        modifier.graphicsLayer { alpha = pulse?.value ?: 1f },
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Glyph(icon, size * 0.95f, color)
            Spacer(Modifier.width(size * 0.25f))
        }
        Label(text, size, Modifier.weight(1f, fill = false), color, maxLines = maxLines)
    }
}

/** Dönen kısa yay: sonuç bekleniyor. */
@Composable
internal fun Spinner(size: Dp, color: Color) {
    val angle = rememberInfiniteTransition(label = "dönme").animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(900, easing = LinearEasing)),
        label = "açı",
    )
    Canvas(Modifier.size(size).graphicsLayer { rotationZ = angle.value }) {
        val width = this.size.width * 0.12f
        drawArc(
            color = color,
            startAngle = -90f,
            sweepAngle = 270f,
            useCenter = false,
            topLeft = Offset(width, width),
            size = Size(this.size.width - 2 * width, this.size.height - 2 * width),
            style = Stroke(width, cap = StrokeCap.Round),
        )
    }
}

