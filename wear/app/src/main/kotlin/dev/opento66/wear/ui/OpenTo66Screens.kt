package dev.opento66.wear.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.EaseOut
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import androidx.wear.compose.foundation.pager.HorizontalPager
import androidx.wear.compose.foundation.pager.rememberPagerState
import androidx.wear.compose.material3.Dialog
import androidx.wear.compose.material3.MaterialTheme

private const val CLIMATE_PAGE = 0
private const val CAR_PAGE = 1

/**
 * Bütün ekranlar: ortada araç, sağa kaydırınca klima, sola kaydırınca lastikler.
 * [startPage] 0 klima, 1 araç, 2 lastikler.
 */
@Composable
fun OpenTo66Screens(state: ScreenState, actions: ScreenActions, startPage: Int = CAR_PAGE) {
    MaterialTheme {
        Box(Modifier.fillMaxSize().background(Color.Black)) {
            if (state.watch.hasSession) Pages(state, actions, startPage) else SetupDial()
        }
    }
}

@Composable
private fun Pages(state: ScreenState, actions: ScreenActions, startPage: Int) {
    val pager = rememberPagerState(initialPage = startPage) { 3 }
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateAsState()
    val resumed = lifecycle.isAtLeast(Lifecycle.State.RESUMED)

    // Halka açılışta sıfırdan dolar; sayfa değiştirip dönünce yeniden boşalmaz.
    val fill = remember { Animatable(0f) }
    val battery = (state.watch.vehicle?.batteryPercent ?: 0) / 100f
    LaunchedEffect(battery) { fill.animateTo(battery, tween(900, easing = EaseOut)) }

    val draft = rememberClimateDraft(state.watch.climate, actions)
    val climateShown = pager.currentPage == CLIMATE_PAGE
    LaunchedEffect(climateShown) { if (climateShown) actions.climateShown() }
    LaunchedEffect(state.showsKeys) { if (state.showsKeys) pager.scrollToPage(CAR_PAGE) }

    HorizontalPager(state = pager, modifier = Modifier.fillMaxSize()) { page ->
        when (page) {
            CLIMATE_PAGE -> ClimatePage(state, actions, draft)
            CAR_PAGE -> CarPage(
                state,
                actions,
                fill = { fill.value },
                active = resumed && pager.currentPage == CAR_PAGE && !state.showsKeys,
            )
            else -> TiresPage(state.watch.vehicle)
        }
    }

    Dialog(visible = state.showsKeys, onDismissRequest = actions::closeKeys) {
        KeyScreen(state, actions, active = resumed)
    }
}
