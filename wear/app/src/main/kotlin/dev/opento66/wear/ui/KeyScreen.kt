package dev.opento66.wear.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.PathOperation
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.min
import dev.opento66.wear.core.ble.CarCommand
import dev.opento66.wear.core.controller.CarLinkPhase
import dev.opento66.wear.core.presentation.WatchTexts
import kotlinx.coroutines.withTimeoutOrNull

/** Halkaya dokununca açılan araç anahtarı. */
@Composable
internal fun KeyScreen(state: ScreenState, actions: ScreenActions, active: Boolean) {
    BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
        val side = min(maxWidth, maxHeight)
        Box(Modifier.size(side)) {
            val obstacle = state.keyObstacle
            if (obstacle != null) {
                KeyNotice(obstacle, side / 192, actions::resolve)
            } else {
                KeyPad(state, side / 192, active, actions::send)
            }
        }
    }
}

/**
 * Dört büyük düğme. Renkli düğme aracın şu anki durumudur (yeşil kilitli, turuncu açık,
 * mavi bagaj açık). Yuvarlak ekranda düğmeler dairenin dört dilimidir.
 */
@Composable
private fun KeyPad(state: ScreenState, u: Dp, active: Boolean, onCommand: (CarCommand) -> Unit) {
    val round = LocalConfiguration.current.isScreenRound
    // Bağlantı yokken eski kilit durumu renklendirilmez.
    val status = if (state.phase == CarLinkPhase.Ready) state.carStatus else null
    val locked = when (status?.vehLockState) {
        1 -> true
        2 -> false
        else -> null
    }
    val trunkOpen = status != null && status.ajarTrunkLid != 0
    val message = state.commandMessage
    val headline = if (message != null) {
        WatchTexts.Headline(message, WatchTexts.Tone.Plain)
    } else {
        WatchTexts.keyHeadline(state.phase, state.carStatus)
    }
    val enabled = state.running == null

    Box(Modifier.offset(u * 44, u * 7).size(u * 104, u * 27), contentAlignment = Alignment.Center) {
        HeadlineLabel(headline.text, headline.tone, u * 14, active, maxLines = 2)
    }

    @Composable
    fun tile(command: CarCommand, icon: ImageVector, title: String, tint: Color?, left: Boolean, top: Boolean) {
        val look = TileLook(command, state, icon, tint)
        Tile(
            u = u,
            left = left,
            top = top,
            round = round,
            look = look,
            title = if (top) title else title.replace(' ', '\n'),
            modifier = Modifier
                .pressable(enabled = enabled) { onCommand(command) }
                .semantics { contentDescription = title },
        )
    }

    tile(CarCommand.DoorOpen, Icons.unlocked, "Kilidi aç", Theme.orange.takeIf { locked == false }, true, true)
    tile(CarCommand.DoorClose, Icons.locked, "Kilitle", Theme.green.takeIf { locked == true }, false, true)
    if (trunkOpen) {
        tile(CarCommand.TrunkClose, Icons.trunkClose, "Bagajı kapat", Theme.blue, true, false)
    } else {
        tile(CarCommand.TrunkOpen, Icons.trunkOpen, "Bagajı aç", null, true, false)
    }
    HoldTile(u, round, TileLook(CarCommand.CarStart, state, Icons.power, null), enabled) {
        onCommand(CarCommand.CarStart)
    }
}

/** Düğmenin o anki görünüşü: simge, renk, bekliyor mu. */
private data class TileLook(val icon: ImageVector, val tint: Color?, val running: Boolean) {
    constructor(command: CarCommand, state: ScreenState, icon: ImageVector, tint: Color?) : this(
        icon = if (state.done == command) Icons.done else icon,
        tint = tint,
        running = state.running == command,
    )

    val ink: Color get() = if (tint == null || tint == Theme.blue) Color.White else Theme.ink
}

/**
 * Yuvarlatılmış dikdörtgen; yuvarlak ekranda, kenardan içerideki daireyle kesilir ki
 * hiçbir köşesi ekran dışında kalmasın.
 */
private data class TileShape(val x: Dp, val y: Dp, val u: Dp, val round: Boolean) : Shape {
    fun path(size: Size, density: Density): Path = with(density) {
        val body = Path().apply {
            addRoundRect(RoundRect(Rect(Offset.Zero, size), CornerRadius((u * 24).toPx())))
        }
        if (!round) return body
        val center = Offset((u * 96 - x).toPx(), (u * 96 - y).toPx())
        val circle = Path().apply { addOval(Rect(center, (u * 92).toPx())) }
        Path.combine(PathOperation.Intersect, body, circle)
    }

    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline =
        Outline.Generic(path(size, density))
}

private fun tileShape(u: Dp, left: Boolean, top: Boolean, round: Boolean) =
    TileShape(if (left) u * 0 else u * 98.5f, if (top) u * 35 else u * 118, u, round)

@Composable
private fun Tile(
    u: Dp,
    left: Boolean,
    top: Boolean,
    round: Boolean,
    look: TileLook,
    title: String,
    modifier: Modifier,
) {
    val shape = tileShape(u, left, top, round)
    // Yazı ve simge dilimin ekranda geniş kalan, merkeze yakın kısmında durur.
    val outer = when {
        !round -> u * 4
        top -> u * 14
        else -> u * 38
    }
    val inner = u * 2
    val height = if (top) u * 78 else u * 70
    Box(
        Modifier
            .offset(shape.x, shape.y)
            .size(u * 93.5f, height)
            .then(modifier)
            .clip(shape)
            .background(look.tint ?: Theme.tile),
    ) {
        Column(
            Modifier
                .fillMaxSize()
                .padding(PaddingValues(start = if (left) outer else inner, end = if (left) inner else outer))
                .padding(top = if (top) u * 4 else u * 5)
                .clearAndSetSemantics {},
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = if (top) Arrangement.Center else Arrangement.Top,
        ) {
            val icon = if (top) u * 34 else u * 22
            if (look.running) Spinner(icon, look.ink) else Glyph(look.icon, icon, look.ink)
            Spacer(Modifier.height(if (top) u * 4 else u))
            Label(title, if (top) u * 15 else u * 13, color = look.ink, maxLines = if (top) 1 else 2)
        }
    }
}

/** "Çalıştır" 1 saniye basılı tutunca gider; yanlışlıkla dokunmak yetmez. */
@Composable
private fun HoldTile(u: Dp, round: Boolean, look: TileLook, enabled: Boolean, onHeld: () -> Unit) {
    var pressing by remember { mutableStateOf(false) }
    val progress = remember { Animatable(0f) }
    val held by rememberUpdatedState(onHeld)
    val haptic = LocalHapticFeedback.current
    val shape = tileShape(u, left = false, top = false, round = round)
    val density = LocalDensity.current

    LaunchedEffect(pressing) {
        if (pressing) progress.animateTo(1f, tween(1_000, easing = LinearEasing)) else progress.animateTo(0f, tween(200))
    }

    Tile(
        u = u,
        left = false,
        top = false,
        round = round,
        look = look,
        title = if (pressing) "Basılı tut" else "Çalıştır",
        modifier = Modifier
            .drawWithContent {
                drawContent()
                if (progress.value > 0f) {
                    val full = shape.path(size, density)
                    val measure = PathMeasure().apply { setPath(full, false) }
                    val part = Path()
                    measure.getSegment(0f, measure.length * progress.value, part, true)
                    drawPath(part, Theme.green, style = Stroke((u * 6).toPx()))
                }
            }
            .pointerInput(enabled) {
                if (!enabled) return@pointerInput
                detectTapGestures(
                    onPress = {
                        pressing = true
                        try {
                            // Bir saniye dolmadan kalkan ya da kayan parmak komut göndermez.
                            if (withTimeoutOrNull(1_000) { tryAwaitRelease() } == null) {
                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                held()
                            }
                        } finally {
                            pressing = false
                        }
                    },
                )
            }
            .semantics(mergeDescendants = true) {
                contentDescription = "Aracı çalıştır"
                role = Role.Button
                if (enabled) {
                    onClick {
                        held()
                        true
                    }
                } else {
                    disabled()
                }
            },
    )
}

/** Anahtar kullanılamıyorsa düğmelerin yerine tek cümle ve varsa tek eylem. */
@Composable
private fun KeyNotice(obstacle: KeyObstacle, u: Dp, resolve: (KeyObstacle.Action) -> Unit) {
    Column(
        Modifier.fillMaxSize(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        val icon = when (obstacle.icon) {
            KeyObstacle.Icon.Phone -> Icons.phone
            KeyObstacle.Icon.Permission -> Icons.permission
            KeyObstacle.Icon.Warning -> Icons.warning
        }
        Glyph(icon, u * 34, Theme.blue)
        Spacer(Modifier.height(u * 6))
        Label(obstacle.text, u * 16, Modifier.width(u * 156), maxLines = 3)
        obstacle.detail?.let {
            Label(it, u * 12, Modifier.width(u * 150), Theme.secondary, maxLines = 2)
        }
        obstacle.action?.let {
            Spacer(Modifier.height(u * 8))
            Pill(it.title, Theme.blue, u) { resolve(it) }
        }
    }
}
