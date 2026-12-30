package com.smsync

import java.io.FilterInputStream
import java.io.InputStream
import java.io.IOException

/** One HTTP request per socket; live clients may send only bounded control frames. */
class ProtocolInputStream(input: InputStream) : FilterInputStream(input) {
    private var headerBytes = 0
    private val header = java.io.ByteArrayOutputStream()
    private var tail = 0
    private var headersComplete = false
    private var bodyBytes = 0
    @Volatile var live = false
    var startFrameDeadline: (() -> java.util.concurrent.Future<*>)? = null
    private var frame = ByteArray(0)
    private var position = 0

    private fun nextFrame() {
        if (position < frame.size) return
        val first = `in`.read()
        if (first < 0) throw IOException("Connection ended")
        val deadline = startFrameDeadline?.invoke()
        try {
            val second = `in`.read()
            if (first < 0 || second < 0) throw IOException("Connection ended")
            val opcode = first and 15
            val length = second and 127
            // Reject lengths/fragmentation before NanoWSD allocates any payload.
            if (first and 0xf0 != 0x80 || opcode !in listOf(8, 9, 10) || second and 0x80 == 0 || length > 125)
                throw IOException("Unsupported live frame")
            frame = ByteArray(2 + 4 + length)
            frame[0] = first.toByte(); frame[1] = second.toByte()
            for (index in 2 until frame.size) {
                val value = `in`.read()
                if (value < 0) throw IOException("Incomplete live frame")
                frame[index] = value.toByte()
            }
            position = 0
        } finally { deadline?.cancel(false) }
    }

    override fun read(): Int {
        if (live) { nextFrame(); return frame[position++].toInt() and 255 }
        val value = `in`.read()
        if (value < 0) return value
        if (!headersComplete) {
            if (++headerBytes > 8192) throw IOException("HTTP headers too large")
            header.write(value)
            tail = (tail shl 8) or value
            headersComplete = tail == 0x0d0a0d0a
            if (headersComplete) {
                val seen = mutableSetOf<String>()
                val unique = setOf("content-length", "authorization", "content-type", "transfer-encoding", "host", "sec-websocket-key", "sec-websocket-version")
                header.toString("ISO-8859-1").split("\r\n").drop(1).filter { it.isNotEmpty() }.forEach {
                    if (it.first().isWhitespace() || !it.contains(':')) throw IOException("Invalid HTTP header")
                    val name = it.substringBefore(':').lowercase(java.util.Locale.ROOT)
                    if (name in unique && !seen.add(name)) throw IOException("Duplicate HTTP header")
                }
                header.reset()
            }
        } else if (++bodyBytes > LocalServer.PAIR_BODY) throw IOException("HTTP body too large")
        return value
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (live) {
            nextFrame()
            val count = minOf(length, frame.size - position)
            frame.copyInto(buffer, offset, position, position + count)
            position += count
            return count
        }
        var count = 0
        val readingHeaders = !headersComplete
        while (count < length) {
            val value = read()
            if (value < 0) return if (count == 0) -1 else count
            buffer[offset + count++] = value.toByte()
            // Never prefetch frame bytes with HTTP headers before the upgrade callback.
            if (readingHeaders && headersComplete) break
            if (!readingHeaders) break
        }
        return count
    }
}
