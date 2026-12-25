package dev.opento66.wear

import dev.opento66.wear.core.ble.BleTransport
import dev.opento66.wear.core.storage.SecureBlobStore

/** Örnek oturumda aracın ve şifreli deponun yerine geçenler; yalnızca debug derlemesinde kurulur. */
class DemoParts(val transport: BleTransport?, val blobs: SecureBlobStore)
