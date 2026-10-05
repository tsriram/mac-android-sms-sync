package com.smsync

object ProtocolLimits {
    const val RESPONSE_BYTES = 8 * 1024 * 1024
    const val MESSAGE_CHARS = 16_384
    const val ADDRESS_CHARS = 512
    const val CONTACTS = 10_000
    class Exceeded : java.io.IOException("Data exceeds protocol limits")
}
