package dev.opento66.wear.transport

import android.content.Context
import com.google.android.gms.tasks.Task
import com.google.android.gms.wearable.DataClient
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.MessageClient
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.Wearable
import dev.opento66.wear.core.controller.WatchLinkStatus
import dev.opento66.wear.core.protocol.JavaWireCodec
import dev.opento66.wear.core.protocol.WireMessage
import dev.opento66.wear.core.transport.WatchLink
import dev.opento66.wear.core.transport.WatchLinkException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * Telefon tarafı `watch_connectivity` Android eklentisinin native Wear OS
 * karşılığı.
 *
 * Eklenti mesaj kanalını `"watch_connectivity"` yolu ve Java
 * `ObjectOutputStream` gövdesiyle kullanır; application context de
 * `"/watch_connectivity"` data item'ına aynı gövdeyle yazılır. Bu sınıf
 * aynı yolu, düğüm filtresini ve gövdeyi kullanır.
 *
 * Telefon uygulamasıyla aynı applicationId + aynı imza şarttır. Uygulamanın
 * kendisi doğrudan Wear mesajı üretmez; yalnızca [WatchLink] arayüzü
 * üzerinden çekirdeğe hizmet eder.
 */
class WearDataLayerLink(context: Context) : WatchLink {
    private val appContext = context.applicationContext
    private val messageClient: MessageClient = Wearable.getMessageClient(appContext)
    private val dataClient: DataClient = Wearable.getDataClient(appContext)
    private val nodeClient = Wearable.getNodeClient(appContext)
    // Tek sıra: mesajlar geldiği sırayla işlensin.
    private val linkScope = CoroutineScope(SupervisorJob() + Dispatchers.IO.limitedParallelism(1))
    private val seenRequests = ArrayDeque<String>()

    private val _messages = MutableSharedFlow<WireMessage>(extraBufferCapacity = 32)
    override val messages: Flow<WireMessage> = _messages.asSharedFlow()

    private val _applicationContext = MutableStateFlow<WireMessage?>(null)
    override val applicationContext: StateFlow<WireMessage?> =
        _applicationContext.asStateFlow()

    private val _connection = MutableStateFlow(WatchLinkStatus.Starting)
    override val connection: StateFlow<WatchLinkStatus> = _connection.asStateFlow()

    @Volatile
    private var started = false

    @Volatile
    private var localNodeId: String? = null

    private val messageListener = MessageClient.OnMessageReceivedListener(::receive)

    /**
     * Canlı dinleyici ve süreci uyandıran [PhoneListenerService] aynı mesajı
     * ayrı ayrı alabilir; istek kimliğiyle bir kez işlenir. Uyandıran mesaj,
     * çekirdek dinlemeye başlayana kadar bekler.
     */
    fun receive(event: MessageEvent) {
        if (event.path != MESSAGE_PATH) return
        val id = "${event.sourceNodeId}:${event.requestId}"
        synchronized(seenRequests) {
            if (id in seenRequests) return
            seenRequests.addLast(id)
            if (seenRequests.size > 16) seenRequests.removeFirst()
        }
        val bytes = event.data.copyOf()
        linkScope.launch {
            val message = JavaWireCodec.decodeMessage(bytes) ?: return@launch
            _messages.subscriptionCount.first { it > 0 }
            _messages.emit(message)
        }
    }

    private val dataListener = DataClient.OnDataChangedListener { events: DataEventBuffer ->
        val incoming = ArrayList<ByteArray>()
        try {
            val local = localNodeId
            for (event in events) {
                if (event.type != DataEvent.TYPE_CHANGED) continue
                val item = event.dataItem
                if (item.uri.path != CONTEXT_PATH) continue
                if (local != null && item.uri.host == local) continue
                item.data?.let { incoming += it.copyOf() }
            }
        } catch (_: Throwable) {
            // Bozuk/yarım data event'i sessizce yok sayılır; kanal ölmez.
        } finally {
            try {
                events.release()
            } catch (_: Throwable) {
                // yok say
            }
        }
        if (incoming.isEmpty()) return@OnDataChangedListener
        linkScope.launch {
            for (bytes in incoming) {
                val message = JavaWireCodec.decodeMessage(bytes) ?: continue
                _applicationContext.value = message
            }
        }
    }

    override suspend fun start() {
        if (started) return
        started = true
        try {
            localNodeId = nodeClient.localNode.awaitLink().id
            messageClient.addListener(messageListener).awaitLink()
            dataClient.addListener(dataListener).awaitLink()
            refreshConnection()
            loadCurrentContext()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            started = false
            throw WatchLinkException("wear_start_failed")
        }
    }

    override suspend fun stop() {
        if (!started) return
        started = false
        try {
            messageClient.removeListener(messageListener).awaitLink()
        } catch (_: Throwable) {
            // en iyi çaba
        }
        try {
            dataClient.removeListener(dataListener).awaitLink()
        } catch (_: Throwable) {
            // en iyi çaba
        }
        _connection.value = WatchLinkStatus.Disconnected
        linkScope.cancel()
    }

    override suspend fun refreshConnection() {
        try {
            val nodes = nodeClient.connectedNodes.awaitLink()
            _connection.value = if (nodes.isNotEmpty()) {
                WatchLinkStatus.Connected
            } else {
                WatchLinkStatus.Disconnected
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            _connection.value = WatchLinkStatus.Disconnected
            throw WatchLinkException("wear_unavailable")
        }
    }

    override suspend fun send(message: WireMessage) {
        val bytes = try {
            JavaWireCodec.encodeMessage(message)
        } catch (_: Throwable) {
            throw WatchLinkException("wear_encode_failed")
        }
        val nodes = try {
            nodeClient.connectedNodes.awaitLink()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            _connection.value = WatchLinkStatus.Disconnected
            throw WatchLinkException("wear_unavailable")
        }
        if (nodes.isEmpty()) {
            _connection.value = WatchLinkStatus.Disconnected
            throw WatchLinkException("wear_unavailable")
        }
        var delivered = false
        for (node in nodes) {
            try {
                messageClient.sendMessage(node.id, MESSAGE_PATH, bytes).awaitLink()
                delivered = true
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                // Başka bir bağlı düğüm üzerinden denemeye devam et.
            }
        }
        if (!delivered) throw WatchLinkException("wear_send_failed")
        _connection.value = WatchLinkStatus.Connected
    }

    private suspend fun loadCurrentContext() {
        val buffer = try {
            dataClient.dataItems.awaitLink()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            throw WatchLinkException("wear_unavailable")
        }
        val incoming = ArrayList<ByteArray>()
        try {
            val local = localNodeId
            for (item in buffer) {
                if (item.uri.path != CONTEXT_PATH) continue
                if (local != null && item.uri.host == local) continue
                item.data?.let { incoming += it.copyOf() }
            }
        } finally {
            try {
                buffer.release()
            } catch (_: Throwable) {
                // yok say
            }
        }
        for (bytes in incoming) {
            val message = JavaWireCodec.decodeMessage(bytes) ?: continue
            _applicationContext.value = message
        }
    }

    private suspend fun <T> Task<T>.awaitLink(): T = suspendCancellableCoroutine { cont ->
        addOnSuccessListener { value ->
            if (cont.isActive) cont.resume(value)
        }
        addOnFailureListener {
            if (cont.isActive) cont.resumeWithException(WatchLinkException("wear_unavailable"))
        }
        addOnCanceledListener {
            if (cont.isActive) cont.cancel()
        }
    }

    private companion object {
        const val MESSAGE_PATH = "watch_connectivity"
        const val CONTEXT_PATH = "/watch_connectivity"
    }
}
