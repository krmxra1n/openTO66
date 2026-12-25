package dev.opento66.app

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.google.android.gms.wearable.PutDataRequest
import com.google.android.gms.wearable.Wearable
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InvalidClassException
import java.io.ObjectInputStream
import java.io.ObjectOutputStream
import java.io.ObjectStreamClass

/**
 * Saatten gelen mesajların gelen kutusu (iPhone karşılığı: `ios/Runner/WatchInbox.swift`).
 *
 * `watch_connectivity` eklentisi Dart dinlemiyorken gelen mesajı atar. Mesaj
 * burada saklanır ve Dart "dinliyorum" deyince verilir
 * (lib/src/watch/watch_inbox.dart). Uygulama kapalıysa yalnızca saat isteğini
 * işleyen küçük bir motor açılır (`watchWakeMain`); ekran açılınca kapanır.
 *
 * Android'de Dart saat mesajını YALNIZCA buradan alır; eklentinin akışı da
 * dinlenseydi aynı klima komutu araca iki kez gidebilirdi.
 *
 * Mesaj içeriği loglanmaz. Bütün durum ana iş parçacığında değişir.
 */
object WatchInbox {
    /** Saat ekranı 30 sn yanıt bekler; daha eski istek uygulanmaz. */
    private const val MESSAGE_LIFETIME_MS = 25_000L

    /** Ekranın ve motorunun kendiliğinden açılması için tanınan süre. */
    private const val SCENE_GRACE_MS = 2_000L

    /** Aracın komutu uyguladığı da saate bildirilebilsin diye uyanık kalınan süre. */
    private const val WORK_TIME_MS = 26_000L

    private const val MAX_BODY_BYTES = 96 * 1024
    private const val TAG = "saat"

    private class Message(val body: Map<*, *>, val receivedAt: Long)

    private val main = Handler(Looper.getMainLooper())
    private val waiting = mutableListOf<Message>()
    private var messenger: BinaryMessenger? = null
    private var channel: MethodChannel? = null
    private var isListening = false
    private var engine: FlutterEngine? = null
    private val sleep = Runnable { closeOwnEngine() }

    /** [WatchWorker] başka iş parçacığından okur. */
    @Volatile
    private var busyUntil = 0L

    fun remainingWorkMs(): Long = busyUntil - SystemClock.elapsedRealtime()

    /** Uygulamanın kendi (ekranlı) motoru hazır. */
    fun attach(context: Context, messenger: BinaryMessenger) {
        closeOwnEngine()
        connect(context.applicationContext, messenger)
    }

    fun detach(messenger: BinaryMessenger) {
        // Yerine yeni bir ekran bağlandıysa onunki kalır.
        if (this.messenger === messenger) disconnect()
    }

    /** Dinleyici servisinden, herhangi bir iş parçacığında çağrılır. */
    fun onMessage(context: Context, data: ByteArray) {
        val body = decode(data) ?: return
        val appContext = context.applicationContext
        main.post { receive(appContext, body) }
    }

    private fun connect(context: Context, messenger: BinaryMessenger) {
        disconnect()
        val channel = MethodChannel(messenger, "dev.opento66/watch_inbox")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasMessages" -> {
                    dropExpired()
                    result.success(waiting.isNotEmpty())
                }
                "setListening" -> {
                    isListening = call.arguments as? Boolean ?: false
                    deliver()
                    result.success(null)
                }
                "updateContext" -> updateContext(context, call.arguments, result)
                else -> result.notImplemented()
            }
        }
        this.messenger = messenger
        this.channel = channel
    }

    private fun disconnect() {
        channel?.setMethodCallHandler(null)
        channel = null
        messenger = null
        isListening = false
    }

    /**
     * Eklentinin data item'ı, aynı yol ve gövdeyle; fark yalnızca `setUrgent()`:
     * onsuz Google teslimi 30 dakikaya kadar geciktirebiliyor.
     */
    private fun updateContext(context: Context, map: Any?, result: MethodChannel.Result) {
        if (map !is Map<*, *>) return result.error("watch", "bad_context", null)
        val bytes = ByteArrayOutputStream()
        ObjectOutputStream(bytes).use { it.writeObject(map) }
        val request = PutDataRequest.create("/watch_connectivity").setUrgent()
        request.data = bytes.toByteArray()
        Wearable.getDataClient(context).putDataItem(request)
            .addOnSuccessListener { result.success(null) }
            .addOnFailureListener { result.error("watch", "put_failed", null) }
    }

    private fun receive(context: Context, body: Map<*, *>) {
        stayAwake(context)
        waiting.add(Message(body, SystemClock.elapsedRealtime()))
        val channel = channel
        if (isListening) {
            deliver()
        } else if (channel != null) {
            Log.i(TAG, "Saat mesajı bekletiliyor; uygulama henüz dinlemiyor.")
            channel.invokeMethod("waiting", null)
        } else {
            Log.i(TAG, "Saat mesajı bekletiliyor; uygulama ekransız.")
            main.postDelayed({ openOwnEngineIfNeeded(context) }, SCENE_GRACE_MS)
        }
    }

    private fun deliver() {
        val channel = channel ?: return
        if (!isListening) return
        dropExpired()
        val messages = waiting.toList()
        waiting.clear()
        if (messages.isNotEmpty()) Log.i(TAG, "Saat mesajı teslim edildi: ${messages.size}")
        for (message in messages) channel.invokeMethod("message", message.body)
    }

    private fun dropExpired() {
        val limit = SystemClock.elapsedRealtime() - MESSAGE_LIFETIME_MS
        waiting.removeAll { it.receivedAt < limit }
    }

    private fun openOwnEngineIfNeeded(context: Context) {
        dropExpired()
        if (channel != null || waiting.isEmpty()) return
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(context)
            loader.ensureInitializationComplete(context, null)
            // Eklentiler motorla birlikte kendiliğinden kaydedilir.
            val engine = FlutterEngine(context)
            engine.plugins.add(SmartAccessKeyPlugin())
            connect(context, engine.dartExecutor.binaryMessenger)
            engine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "watchWakeMain"),
            )
            this.engine = engine
            Log.i(TAG, "Saat isteği için ekransız motor açıldı.")
        } catch (e: Exception) {
            disconnect()
            Log.e(TAG, "Saat isteği için motor açılamadı: ${e.javaClass.simpleName}")
        }
    }

    private fun closeOwnEngine() {
        val engine = engine ?: return
        disconnect()
        this.engine = null
        engine.destroy()
    }

    /** Yeni mesaj süreyi uzatır: süreç işçiyle ayakta tutulur, motor süre sonunda kapanır. */
    private fun stayAwake(context: Context) {
        busyUntil = SystemClock.elapsedRealtime() + WORK_TIME_MS
        main.removeCallbacks(sleep)
        main.postDelayed(sleep, WORK_TIME_MS)
        WatchWorker.enqueue(context)
    }

    // Eklentinin gövdesi Java serileştirmesidir; yalnızca düz veri sınıfları açılır.
    private val allowedClasses = setOf(
        "java.util.HashMap",
        "java.util.ArrayList",
        "java.lang.String",
        "java.lang.Boolean",
        "java.lang.Byte",
        "java.lang.Short",
        "java.lang.Integer",
        "java.lang.Long",
        "java.lang.Float",
        "java.lang.Double",
        "java.lang.Number",
        "[B",
        "[Ljava.lang.Object;",
    )

    private class RestrictedObjectInputStream(input: ByteArrayInputStream) : ObjectInputStream(input) {
        override fun resolveClass(desc: ObjectStreamClass): Class<*> {
            if (desc.name !in allowedClasses) throw InvalidClassException("class_not_allowed")
            return Class.forName(desc.name, false, javaClass.classLoader)
        }

        override fun resolveProxyClass(interfaces: Array<out String>): Class<*> =
            throw InvalidClassException("proxy_not_allowed")
    }

    private fun decode(data: ByteArray): Map<*, *>? {
        if (data.isEmpty() || data.size > MAX_BODY_BYTES) return null
        return try {
            val raw = RestrictedObjectInputStream(ByteArrayInputStream(data)).use { it.readObject() }
            var nodes = 0
            // Kanal kodlayıcısı döngüde ya da tanımadığı türde ana iş parçacığını çökertir.
            fun clean(value: Any?, depth: Int): Any? {
                require(depth <= 12 && ++nodes <= 4096)
                return when (value) {
                    is Map<*, *> -> value.entries.associate { (k, v) -> (k as String) to clean(v, depth + 1) }
                    is List<*> -> value.map { clean(it, depth + 1) }
                    is Array<*> -> value.map { clean(it, depth + 1) }
                    null, is String, is Boolean, is Number, is ByteArray -> value
                    else -> throw IllegalArgumentException()
                }
            }
            clean(raw, 0) as? Map<*, *>
        } catch (_: Exception) {
            null
        } catch (_: StackOverflowError) {
            null
        } catch (_: OutOfMemoryError) {
            null
        }
    }
}
