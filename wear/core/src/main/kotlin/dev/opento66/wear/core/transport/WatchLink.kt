package dev.opento66.wear.core.transport

import dev.opento66.wear.core.controller.WatchLinkStatus
import dev.opento66.wear.core.protocol.WireMessage
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.StateFlow

/** Taşıma katmanı hataları yalnızca sabit, içeriksiz mesaj taşır. */
class WatchLinkException(message: String) : Exception(message)

/**
 * Telefonla Wear Data Layer üzerinden konuşan taşıma sınırı.
 *
 * `messages`: anlık mesaj kanalı (`watch_connectivity`).
 * `applicationContext`: telefonun son yazdığı bağlam (`initialContext` /
 * `signOutContext`); StateFlow son değeri yeniden oynatır.
 */
interface WatchLink {
    val messages: Flow<WireMessage>
    val applicationContext: StateFlow<WireMessage?>
    val connection: StateFlow<WatchLinkStatus>

    suspend fun start()
    suspend fun stop()
    suspend fun refreshConnection()
    suspend fun send(message: WireMessage)
}
