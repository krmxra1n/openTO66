package dev.opento66.wear

import android.content.Intent

/** Yayın derlemesinde örnek oturum yoktur. */
internal object DebugHooks {
    val demo: DemoParts? = null

    fun readIntent(intent: Intent) = Unit
}
