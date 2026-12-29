package com.smsync

object ProtocolLimits {
    const val RESPONSE_BYTES = 8 * 1024 * 1024
    const val MESSAGE_CHARS = 16_384
    const val ADDRESS_CHARS = 512
    const val CONTACT_CHARS = 512
    const val CONTACTS = 10_000
    // Representable dates accepted by the Mac: years 1 through 9999.
    private val DATES = -62_135_596_800_000L..253_402_300_799_999L
    const val SHORTENED = "\n… [Shortened by SMSync. Read the full message on your phone.]"
    class Exceeded : java.io.IOException("Data exceeds protocol limits")

    /** One unusual row must never stop every other message from syncing. */
    fun body(value: String): String =
        if (value.length <= MESSAGE_CHARS) value else clip(value, MESSAGE_CHARS - SHORTENED.length) + SHORTENED

    /** Never split a surrogate pair: the result must remain valid UTF-8 on the wire. */
    fun clip(value: String, limit: Int): String {
        if (value.length <= limit) return value
        val end = if (value[limit - 1].isHighSurrogate()) limit - 1 else limit
        return value.substring(0, end)
    }

    fun date(value: Long): Long = value.coerceIn(DATES)
    fun type(value: Int): Int = if (value in Short.MIN_VALUE..Short.MAX_VALUE) value else 0
}
