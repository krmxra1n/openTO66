package dev.opento66.wear

import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.WearableListenerService

/**
 * Telefon, saat uygulaması kapalıyken veri ya da mesaj yollayınca süreci uyandırır.
 * Veriyi kendisi işlemez: çalışma zamanının dinleyicileri ve açılışta okunan
 * DataItem yapar; yalnızca süreci uyandıran mesaj elden verilir.
 */
class PhoneListenerService : WearableListenerService() {
    override fun onDataChanged(events: DataEventBuffer) = stayAwake()

    override fun onMessageReceived(event: MessageEvent) {
        runtime.receive(event)
        stayAwake()
    }

    /** Geri çağrı arka plan iş parçacığındadır; dönene kadar servis ayakta kalır. */
    private fun stayAwake() {
        runtime.start()
        // Depo okunsun, veri işlensin, kadran yazılsın.
        Thread.sleep(3_000)
    }
}
