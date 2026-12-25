package dev.opento66.app

import android.content.Context
import android.os.Build
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService
import kotlinx.coroutines.delay

/** Saat mesajı kapalı uygulamayı da uyandırır; mesaj [WatchInbox]'a verilir. */
class WatchListenerService : WearableListenerService() {
    override fun onMessageReceived(event: MessageEvent) {
        // Eklentinin yolu başında eğik çizgi olmadan "watch_connectivity"dir.
        if (event.path.trimStart('/') != "watch_connectivity") return
        WatchInbox.onMessage(this, event.data)
    }
}

/**
 * Süreci, saat isteği işlenirken ayakta tutar. İşi kendisi yapmaz: mesaj
 * beklemeden [WatchInbox]'ta işlenir.
 */
class WatchWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        while (true) {
            val left = WatchInbox.remainingWorkMs()
            if (left <= 0) return Result.success()
            delay(left)
        }
    }

    companion object {
        fun enqueue(context: Context) {
            val request = OneTimeWorkRequestBuilder<WatchWorker>()
            // Android 12 öncesinde hızlandırılmış iş, bildirimli ön plan servisi ister.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                request.setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
            }
            // REPLACE: ikinci mesaj süreyi yeni bir işle uzatır; biten işe takılıp kaybolmaz.
            WorkManager.getInstance(context)
                .enqueueUniqueWork("opento66.saat", ExistingWorkPolicy.REPLACE, request.build())
        }
    }
}
