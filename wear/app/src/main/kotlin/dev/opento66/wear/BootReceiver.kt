package dev.opento66.wear

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Saat yeniden başlayınca ya da uygulama güncellenince araç bekleyişini geri kurar. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val runtime = context.runtime
        if (!runtime.keepAliveWanted) return
        runtime.start()
        CarLinkService.start(context)
    }
}
