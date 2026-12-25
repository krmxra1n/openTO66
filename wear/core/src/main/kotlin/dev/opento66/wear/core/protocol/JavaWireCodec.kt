package dev.opento66.wear.core.protocol

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InvalidClassException
import java.io.ObjectInputStream
import java.io.ObjectOutputStream
import java.io.ObjectStreamClass

/**
 * Telefon tarafı `watch_connectivity` Android eklentisiyle bayt uyumlu taşıma.
 *
 * Eklenti mesaj gövdesini `ObjectOutputStream` ile serileştiriyor. Native
 * Wear uygulamasının da aynı biçimi kullanması gerekir. Bu biçim bir güvenlik
 * sözleşmesi değil, mevcut telefon uygulamasıyla uyumluluk detayıdır.
 *
 * Çözme işlemi küçük bir boyut sınırı ve kesin sınıf allowlist'i kullanır:
 * yalnızca JSON benzeri map/list/primitive değerleri kabul edilir, proxy ve
 * keyfi sınıf yükleme reddedilir. Hata içeriği çağırana/loga taşınmaz.
 */
object JavaWireCodec {
    const val MAX_FRAME_BYTES: Int = 96 * 1024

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
        "java.lang.Character",
        "java.lang.Number",
        "[B",
        "[Ljava.lang.Object;",
    )

    fun encode(value: Any?): ByteArray {
        val out = ByteArrayOutputStream()
        ObjectOutputStream(out).use { it.writeObject(value) }
        val bytes = out.toByteArray()
        check(bytes.size <= MAX_FRAME_BYTES) { "frame_too_large" }
        return bytes
    }

    fun encodeMessage(message: WireMessage): ByteArray = encode(message.toWireMap())

    fun decodeMessage(bytes: ByteArray): WireMessage? {
        if (bytes.isEmpty() || bytes.size > MAX_FRAME_BYTES) return null
        return try {
            val raw = RestrictedObjectInputStream(ByteArrayInputStream(bytes)).use { it.readObject() }
            validateTree(raw)
            WireMessage.tryParse(raw)
        } catch (_: Exception) {
            null
        } catch (_: StackOverflowError) {
            null
        } catch (_: OutOfMemoryError) {
            null
        }
    }

    private class RestrictedObjectInputStream(input: ByteArrayInputStream) :
        ObjectInputStream(input) {
        override fun resolveClass(desc: ObjectStreamClass): Class<*> {
            if (desc.name !in allowedClasses) throw InvalidClassException("class_not_allowed")
            return Class.forName(desc.name, false, javaClass.classLoader)
        }

        override fun resolveProxyClass(interfaces: Array<out String>): Class<*> {
            throw InvalidClassException("proxy_not_allowed")
        }
    }

    /** OID akışından sonra ikinci bir yapısal sınır: derinlik, düğüm ve metin boyutu. */
    private fun validateTree(root: Any?) {
        var nodes = 0
        var chars = 0
        fun visit(value: Any?, depth: Int) {
            if (depth > 12) throw IllegalArgumentException("too_deep")
            if (++nodes > 4096) throw IllegalArgumentException("too_many_nodes")
            when (value) {
                is String -> {
                    chars += value.length
                    if (chars > 64 * 1024) throw IllegalArgumentException("text_too_large")
                }
                is Map<*, *> -> {
                    if (value.size > 512) throw IllegalArgumentException("map_too_large")
                    for ((k, v) in value) {
                        if (k !is String) throw IllegalArgumentException("non_text_key")
                        visit(k, depth + 1)
                        visit(v, depth + 1)
                    }
                }
                is List<*> -> {
                    if (value.size > 512) throw IllegalArgumentException("list_too_large")
                    for (v in value) visit(v, depth + 1)
                }
                is Number, is Boolean, null -> Unit
                is ByteArray -> {
                    chars += value.size * 2
                    if (chars > 64 * 1024) throw IllegalArgumentException("binary_too_large")
                }
                else -> throw IllegalArgumentException("value_not_allowed")
            }
        }
        visit(root, 0)
    }
}
