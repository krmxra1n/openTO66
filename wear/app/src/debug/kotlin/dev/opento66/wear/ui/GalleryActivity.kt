package dev.opento66.wear.ui

import android.content.res.Configuration
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.unit.dp

/**
 * Tek bir ekran durumunu gösterir (yalnızca test derlemesi):
 * `am start -n .../dev.opento66.wear.ui.GalleryActivity --es ekran anahtar-kilitli --ei dp 192`
 * `dp` verilirse o çapta yuvarlak ekran çizilir; saat olmayan emülatörde de denenir.
 */
class GalleryActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val name = intent.getStringExtra("ekran") ?: galleryNames.first()
        val dp = intent.getIntExtra("dp", 0)
        setContent {
            if (dp == 0) {
                Gallery(name)
            } else {
                val round = Configuration(LocalConfiguration.current).apply {
                    screenWidthDp = dp
                    screenHeightDp = dp
                    screenLayout = (screenLayout and Configuration.SCREENLAYOUT_ROUND_MASK.inv()) or
                        Configuration.SCREENLAYOUT_ROUND_YES
                }
                CompositionLocalProvider(LocalConfiguration provides round) {
                    Box(Modifier.fillMaxSize().background(Color.DarkGray), contentAlignment = Alignment.Center) {
                        Box(Modifier.size(dp.dp).clip(CircleShape)) { Gallery(name) }
                    }
                }
            }
        }
    }
}
