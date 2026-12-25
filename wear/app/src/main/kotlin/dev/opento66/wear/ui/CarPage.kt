package dev.opento66.wear.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.TransformingLazyColumn
import androidx.wear.compose.foundation.lazy.TransformingLazyColumnItemScope
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.foundation.lazy.rememberTransformingLazyColumnState
import androidx.wear.compose.material3.Dialog
import androidx.wear.compose.material3.lazy.TransformationSpec
import androidx.wear.compose.material3.lazy.rememberTransformationSpec
import androidx.wear.compose.material3.lazy.transformedHeight
import dev.opento66.wear.core.controller.WatchCertificateStatus
import dev.opento66.wear.core.controller.WatchLinkStatus
import dev.opento66.wear.core.presentation.CarArt
import dev.opento66.wear.core.presentation.VehicleDetails
import dev.opento66.wear.core.presentation.WatchTexts
import kotlinx.coroutines.delay

/** Listenin açılışta duracağı satır; yalnız önizleme galerisi değiştirir. */
internal val LocalInitialItem = compositionLocalOf { 0 }

/** İlk ekran kadran, aşağısında ayrıntılar. */
@Composable
internal fun CarPage(state: ScreenState, actions: ScreenActions, fill: () -> Float, active: Boolean) {
    val watch = state.watch
    val vehicle = watch.vehicle
    val rows = remember(vehicle) { vehicle?.let { VehicleDetails.of(it).rows }.orEmpty() }
    val isCharging = vehicle?.isCharging == true
    val headline = WatchTexts.headline(state.phase, state.carStatus, isCharging, CarArt.model(vehicle?.look))
    val phoneNear = watch.link == WatchLinkStatus.Connected
    val hasKey = watch.certificateStatus == WatchCertificateStatus.Available
    val keyEnd = WatchTexts.day(watch.certificateExpiresAtMs)
    var confirmsDeletion by rememberSaveable { mutableStateOf(false) }

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val screen = maxHeight
        val side = min(maxWidth, maxHeight)
        val list = rememberTransformingLazyColumnState(initialAnchorItemIndex = LocalInitialItem.current)
        val spec = rememberTransformationSpec()
        TransformingLazyColumn(
            state = list,
            contentPadding = PaddingValues(bottom = side * 0.22f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            item(key = "dial") {
                Box(Modifier.fillMaxWidth().height(screen), contentAlignment = Alignment.TopCenter) {
                    CarDial(
                        battery = vehicle?.batteryPercent,
                        range = WatchTexts.quantity(vehicle?.range),
                        isCharging = isCharging,
                        headline = headline.text,
                        tone = headline.tone,
                        look = vehicle?.look,
                        fill = fill,
                        active = active,
                        onClick = actions::openKeys,
                    )
                    UpdatedLine(state, actions, active, side / 192, (screen - side) / 2)
                }
            }
            val inset = side * 0.08f
            items(rows, key = { it.title }) { row ->
                InfoRow(row.title, edge(spec).padding(horizontal = inset)) { Value(row.value) }
            }
            item(key = "phone") {
                InfoRow("Telefon", edge(spec).padding(horizontal = inset)) {
                    Value(if (phoneNear) "Bağlı" else "Uzakta", if (phoneNear) Theme.green else Theme.secondary)
                }
            }
            item(key = "key") {
                InfoRow("Anahtar", edge(spec).padding(horizontal = inset)) {
                    Value(if (hasKey) "Hazır" else "Bekleniyor", if (hasKey) Theme.green else Theme.orange)
                }
            }
            keyEnd?.let { end ->
                item(key = "keyEnd") {
                    InfoRow("Anahtar bitişi", edge(spec).padding(horizontal = inset)) { Value(end) }
                }
            }
            item(key = "stays") {
                InfoRow(
                    "Yakınken bağlan",
                    edge(spec).padding(horizontal = inset),
                    Modifier.toggleable(
                        value = state.staysConnected,
                        role = Role.Switch,
                        onValueChange = actions::setStaysConnected,
                    ),
                ) { Switch(state.staysConnected) }
            }
            item(key = "delete") {
                InfoRow(
                    "Verileri sil",
                    edge(spec).padding(horizontal = inset),
                    Modifier.pressable { confirmsDeletion = true },
                    Theme.red,
                )
            }
        }
    }

    Dialog(visible = confirmsDeletion, onDismissRequest = { confirmsDeletion = false }) {
        BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
            val u = min(maxWidth, maxHeight) / 192
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Label("Saatteki veriler silinsin mi?", u * 17, Modifier.width(u * 144), maxLines = 3)
                Spacer(Modifier.height(u * 12))
                Pill("Sil", Theme.red, u) {
                    confirmsDeletion = false
                    actions.deleteWatchData()
                }
            }
        }
    }
}

/** Verinin yaşı; dokununca yenilenir. Halkanın içinde, menzilin altında durur. */
@Composable
private fun BoxScope.UpdatedLine(
    state: ScreenState,
    actions: ScreenActions,
    active: Boolean,
    u: Dp,
    top: Dp,
) {
    val time = WatchTexts.dataTimeMs(state.watch)
    val now by produceState(System.currentTimeMillis(), time, active) {
        while (active) {
            value = System.currentTimeMillis()
            delay(30_000)
        }
    }
    val text = state.refreshFailure ?: WatchTexts.updatedAgo(time, now).orEmpty()
    Row(
        Modifier
            .align(Alignment.TopCenter)
            .offset(y = top + u * 147)
            .size(u * 92, u * 27)
            .pressable(enabled = !state.watch.refreshing, onClick = actions::refresh)
            .semantics(mergeDescendants = true) { contentDescription = "Yenile" },
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val color = if (state.refreshFailure == null) Theme.secondary else Theme.orange
        if (state.watch.refreshing && active) Spinner(u * 14, Color.White) else Glyph(Icons.refresh, u * 14, color)
        if (text.isNotEmpty()) {
            Spacer(Modifier.width(u * 4))
            Label(text, u * 12, Modifier.weight(1f, fill = false), color)
        }
    }
}

/** Yuvarlak kenarda satırlar küçülür; yazılar kesilmez. */
private fun TransformingLazyColumnItemScope.edge(spec: TransformationSpec): Modifier =
    Modifier
        .transformedHeight(this, spec)
        .graphicsLayer { with(spec) { applyContainerTransformation(scrollProgress) } }

@Composable
private fun InfoRow(
    title: String,
    modifier: Modifier,
    action: Modifier = Modifier,
    titleColor: Color = Color.White.copy(alpha = 0.75f),
    trailing: (@Composable () -> Unit)? = null,
) {
    Row(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(Theme.row)
            .then(action)
            .heightIn(min = 48.dp)
            .padding(horizontal = 13.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        BasicText(
            title,
            Modifier.weight(1f),
            style = TextStyle(color = titleColor, fontSize = 14.sp, fontWeight = FontWeight.Medium),
            maxLines = 2,
        )
        if (trailing != null) {
            Spacer(Modifier.width(4.dp))
            trailing()
        }
    }
}

@Composable
private fun Value(text: String, color: Color = Color.White) {
    BasicText(
        text,
        style = TextStyle(color = color, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End),
        maxLines = 1,
    )
}

@Composable
private fun Switch(on: Boolean) {
    Box(
        Modifier.size(36.dp, 22.dp).clip(CircleShape).background(if (on) Theme.green else Theme.track).padding(2.dp),
        contentAlignment = if (on) Alignment.CenterEnd else Alignment.CenterStart,
    ) {
        Box(Modifier.size(18.dp).clip(CircleShape).background(Color.White))
    }
}

/** Tek eylemli ekranların geniş düğmesi. */
@Composable
internal fun Pill(title: String, color: Color, u: Dp, onClick: () -> Unit) {
    Box(
        Modifier.size(u * 112, u * 42).pressable(onClick = onClick).clip(CircleShape).background(color),
        contentAlignment = Alignment.Center,
    ) {
        Label(title, u * 16, Modifier.padding(horizontal = u * 8))
    }
}
