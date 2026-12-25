package dev.opento66.wear.face

import android.content.Context
import dev.opento66.wear.core.presentation.FaceStore

/** Kadran kaydı; yalnızca pil, menzil ve zaman içerir, şifrelenmesi gerekmez. */
class FacePrefsSlot(context: Context) : FaceStore.Slot {
    private val prefs = context.applicationContext.getSharedPreferences("face", Context.MODE_PRIVATE)

    override fun read(): String? = prefs.getString(KEY, null)

    override fun write(value: String?) {
        prefs.edit().putString(KEY, value).apply()
    }

    private companion object {
        const val KEY = "snapshot"
    }
}
