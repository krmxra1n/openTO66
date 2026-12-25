package dev.opento66.wear

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import dev.opento66.wear.transport.AndroidBleTransport
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Uygulama ekranda değilken araç bağlantısını yaşatan ön plan servisi. Yalnızca
 * `needsKeepAlive` doğruyken çalışır ve kendini kendisi durdurur (dışarıdan
 * stopService, startForeground ile yarışır).
 */
class CarLinkService : Service() {
    private val scope = MainScope()
    private var watcher: Job? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!enterForeground()) {
            stopSelf()
            return START_NOT_STICKY
        }
        val runtime = runtime
        runtime.start()
        watcher?.cancel()
        watcher = scope.launch {
            val needed = runtime.needsKeepAlive
            // Açılışta oturum ve bilinen araç okunana kadar değer henüz yanlıştır.
            if (withTimeoutOrNull(STARTUP_MS) { needed.first { it } } != null) needed.first { !it }
            stopSelf(startId)
        }
        return START_STICKY
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private fun enterForeground(): Boolean {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.channel_car), NotificationManager.IMPORTANCE_LOW),
        )
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_face_key)
            .setContentTitle(getString(R.string.app_name))
            .setContentText("Araç yakınında kendiliğinden bağlanır")
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        return try {
            ServiceCompat.startForeground(
                this,
                1,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
            )
            true
        } catch (_: IllegalStateException) {
            // ForegroundServiceStartNotAllowedException (API 31+) bunun alt sınıfıdır.
            false
        } catch (_: SecurityException) {
            false
        }
    }

    companion object {
        private const val CHANNEL = "car-link"
        private const val STARTUP_MS = 15_000L

        fun start(context: Context) {
            // İzin yoksa servis ön plana çıkamaz; hiç başlatılmaz.
            if (!AndroidBleTransport.hasPermissions(context)) return
            try {
                ContextCompat.startForegroundService(context, Intent(context, CarLinkService::class.java))
            } catch (_: IllegalStateException) {
                // Arka plandan başlatma reddedildi; uygulama açılınca yeniden denenir.
            }
        }
    }
}
