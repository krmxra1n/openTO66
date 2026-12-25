package dev.opento66.wear.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.rotary.onRotaryScrollEvent
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.wear.compose.foundation.requestFocusOnHierarchyActive
import dev.opento66.wear.core.model.WatchClimate
import dev.opento66.wear.core.presentation.VehicleDetails
import dev.opento66.wear.core.presentation.WatchTexts
import kotlinx.coroutines.delay

/** Ayarlanmakta olan hedef derece; sayfa kaydırılıp gitse de istek kaybolmaz. */
@Stable
internal class ClimateDraft(private val haptic: HapticFeedback) {
    var target by mutableIntStateOf(21)
    var edits by mutableIntStateOf(0)
        private set

    fun edit(value: Int) {
        val bounded = value.coerceIn(WatchClimate.targets)
        if (bounded == target) return
        target = bounded
        edits++
        haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
    }
}

/** Klima açıkken yeni derece, ayar durunca tek istekle gider (telefondaki gibi). */
@Composable
internal fun rememberClimateDraft(climate: WatchClimate?, actions: ScreenActions): ClimateDraft {
    val haptic = LocalHapticFeedback.current
    val draft = remember { ClimateDraft(haptic) }
    LaunchedEffect(climate?.targetC) { climate?.targetC?.let { draft.target = it } }
    val latest by rememberUpdatedState(climate)
    LaunchedEffect(draft.edits) {
        if (draft.edits == 0 || latest?.isOn != true) return@LaunchedEffect
        delay(1_200)
        if (draft.target != latest?.targetC) actions.setClimate(true, draft.target)
    }
    return draft
}

/** 270° yay, büyük hedef derece; düğmeler dairenin alt kısmında. */
@Composable
internal fun ClimatePage(state: ScreenState, actions: ScreenActions, draft: ClimateDraft) {
    val climate = state.watch.climate
    val vehicle = state.watch.vehicle
    val details = remember(vehicle) { vehicle?.let(VehicleDetails::of) }
    val failed = state.watch.climateFailed
    val isOn = climate?.isOn == true
    val step = with(LocalDensity.current) { 48.dp.toPx() }
    val turned = remember { floatArrayOf(0f) }
    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .onRotaryScrollEvent {
                turned[0] += it.verticalScrollPixels
                val steps = (turned[0] / step).toInt()
                if (steps != 0) {
                    turned[0] -= steps * step
                    draft.edit(draft.target + steps)
                }
                true
            }
            .requestFocusOnHierarchyActive()
            .focusable(),
        contentAlignment = Alignment.Center,
    ) {
        val side = min(maxWidth, maxHeight)
        val u = side / 192
        Box(Modifier.size(side)) {
            val fraction = animateFloatAsState(
                (draft.target - WatchClimate.targets.first + 1f) / WatchClimate.targets.count(),
                tween(200),
                label = "derece",
            )
            TickRing(
                fraction = { fraction.value },
                modifier = Modifier.fillMaxSize().padding(u * 3),
                count = WatchClimate.targets.count() * 3,
                start = 225f,
                sweep = 270f,
            ) { Shades.temperature.at(it).copy(alpha = if (isOn) 1f else 0.45f) }

            val stateColor = when {
                failed -> Theme.orange
                isOn -> Theme.climate
                else -> Theme.secondary
            }
            Line(u, 26f, 16f, 100f) { Label(WatchTexts.climate(climate, failed), u * 14, color = stateColor) }
            Line(u, 40f, 58f, 120f) {
                // Derece işareti sayıyı ortadan kaydırmasın.
                Row(Modifier.padding(start = u * 13), verticalAlignment = Alignment.Top) {
                    Label(draft.target.toString(), u * 52, weight = FontWeight.Bold)
                    Label("°", u * 32, color = Theme.secondary)
                }
            }
            val surroundings = listOfNotNull(
                details?.inside?.let { "İç $it" },
                details?.outside?.let { "Dış $it" },
            ).joinToString("  ")
            Line(u, 98f, 15f, 104f) { Label(surroundings, u * 13, color = Theme.secondary, weight = FontWeight.Medium) }

            RoundButton(Icons.less, "Azalt", u, 48f, 132f, 42f, draft.target > WatchClimate.targets.first) {
                draft.edit(draft.target - 1)
            }
            RoundButton(
                Icons.power,
                if (isOn) "Klimayı kapat" else "Klimayı aç",
                u, 96f, 154f, 50f,
                fill = if (isOn) Theme.climate else Theme.tile,
                ink = if (isOn) Theme.ink else Color.White,
            ) { actions.setClimate(!isOn, draft.target) }
            RoundButton(Icons.more, "Artır", u, 144f, 132f, 42f, draft.target < WatchClimate.targets.last) {
                draft.edit(draft.target + 1)
            }
        }
    }
}

/** 192'lik tasarım ızgarasında ortalanmış bir satır. */
@Composable
private fun Line(u: Dp, top: Float, height: Float, width: Float, content: @Composable () -> Unit) {
    Box(
        Modifier.offset(u * ((192 - width) / 2), u * top).size(u * width, u * height),
        contentAlignment = Alignment.Center,
    ) { content() }
}

@Composable
private fun RoundButton(
    icon: ImageVector,
    label: String,
    u: Dp,
    x: Float,
    y: Float,
    diameter: Float,
    enabled: Boolean = true,
    fill: Color = Theme.tile,
    ink: Color = Color.White,
    onClick: () -> Unit,
) {
    Box(
        Modifier
            .offset(u * (x - diameter / 2), u * (y - diameter / 2))
            .size(u * diameter)
            .alpha(if (enabled) 1f else 0.4f)
            .pressable(enabled, onClick)
            .clip(CircleShape)
            .background(fill)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Glyph(icon, u * (diameter * 0.5f), ink)
    }
}
