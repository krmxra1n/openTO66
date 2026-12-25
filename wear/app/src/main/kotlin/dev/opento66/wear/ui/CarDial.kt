package dev.opento66.wear.ui

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.min
import dev.opento66.wear.R
import dev.opento66.wear.core.presentation.CarArt
import dev.opento66.wear.core.presentation.WatchTexts

/** Ana ekranın halkası: batarya çevrede, araç ve menzil içeride. */
@Composable
internal fun CarDial(
    battery: Int?,
    range: String?,
    isCharging: Boolean,
    headline: String,
    tone: WatchTexts.Tone,
    look: String?,
    fill: () -> Float,
    active: Boolean,
    onClick: () -> Unit,
) {
    val shades = when {
        isCharging -> Shades.charging
        (battery ?: 100) <= 20 -> Shades.low
        else -> Shades.battery
    }
    val spoken = listOfNotNull(
        headline,
        battery?.let { "Batarya yüzde $it" } ?: "Batarya bilinmiyor",
        range,
    ).joinToString(", ")
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val side = min(maxWidth, maxHeight)
        val u = side / 192
        Box(
            Modifier
                .size(side)
                .clip(CircleShape)
                .pressable(onClick = onClick)
                .testTag("car-dial")
                .semantics(mergeDescendants = true) { contentDescription = spoken },
            contentAlignment = Alignment.TopCenter,
        ) {
            // Üstten alta geçiş: renk iki yanda simetriktir.
            TickRing(fill, Modifier.fillMaxSize().padding(u * 3)) {
                shades.at((1 - kotlin.math.cos(it * 2 * Math.PI.toFloat())) / 2)
            }
            Dish(Modifier.fillMaxSize().padding(u * 17))
            Column(
                Modifier.offset(y = u * 27).clearAndSetSemantics {},
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(Modifier.size(u * 106, u * 18), contentAlignment = Alignment.Center) {
                    HeadlineLabel(headline, tone, u * 14, active)
                }
                Image(
                    painterResource(carDrawable(look)),
                    contentDescription = null,
                    modifier = Modifier.size(u * 116, u * 52),
                    contentScale = ContentScale.Fit,
                )
                Row(Modifier.height(u * 34), horizontalArrangement = Arrangement.Center) {
                    if (isCharging) {
                        Box(Modifier.align(Alignment.CenterVertically)) { Glyph(Icons.charging, u * 18, Theme.green) }
                    }
                    Label(battery?.toString() ?: "—", u * 30, Modifier.alignByBaseline(), weight = FontWeight.Bold)
                    Spacer(Modifier.width(u))
                    Label("%", u * 15, Modifier.alignByBaseline(), Theme.secondary)
                }
                Label(range ?: " ", u * 14, Modifier.size(u * 100, u * 17), Theme.secondary.copy(alpha = 0.88f))
            }
        }
    }
}

/** Oturum gelmeden önceki halka. */
@Composable
internal fun SetupDial() {
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val side = min(maxWidth, maxHeight)
        val u = side / 192
        Box(Modifier.size(side), contentAlignment = Alignment.Center) {
            TickRing({ 0f }, Modifier.fillMaxSize().padding(u * 3)) { Theme.track }
            Dish(Modifier.fillMaxSize().padding(u * 17))
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Glyph(Icons.phone, u * 52, Theme.blue)
                Spacer(Modifier.height(u * 6))
                Label("Telefonda\nopenTO66’yı aç", u * 16, Modifier.width(u * 130), maxLines = 2)
            }
        }
    }
}

private fun carDrawable(look: String?): Int = when (CarArt.name(look)) {
    "sedan_yesil" -> R.drawable.car_sedan_yesil
    "sedan_lacivert" -> R.drawable.car_sedan_lacivert
    "sedan_gri" -> R.drawable.car_sedan_gri
    "sedan_mavi" -> R.drawable.car_sedan_mavi
    "sedan_siyah" -> R.drawable.car_sedan_siyah
    "sedan_beyaz" -> R.drawable.car_sedan_beyaz
    "sedan_adacayi" -> R.drawable.car_sedan_adacayi
    "suv_kirmizi" -> R.drawable.car_suv_kirmizi
    "suv_yesil" -> R.drawable.car_suv_yesil
    "suv_lacivert" -> R.drawable.car_suv_lacivert
    "suv_bej" -> R.drawable.car_suv_bej
    "suv_siyah" -> R.drawable.car_suv_siyah
    "suv_beyaz" -> R.drawable.car_suv_beyaz
    else -> R.drawable.car_suv_gri
}
