package com.smsync

import java.security.MessageDigest
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * The code the user scanned or typed from their Mac. Held in memory only, for a few minutes.
 *
 * The Mac proves it knows the code with an HMAC over this phone's certificate fingerprint. Someone
 * in the middle presents a different certificate, so a proof made for them is useless here, and
 * they cannot make the phone's answering proof. Keep in step with the Mac app's PairingOffer.
 */
object PairingOffer {
    const val VALID_MS = 180_000L
    private const val PREFIX = "SMSYNC2:"
    private const val LENGTH = 16
    /** No I, L, O or U, so the code survives being read aloud or typed. */
    private const val ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
    private val HEX = Regex("[0-9a-f]{64}")

    private class Expected(val code: String, val deadline: Long) {
        var nonce: String? = null
        var token: String? = null
    }
    private val lock = Any()
    private var expected: Expected? = null
    internal var clock: () -> Long = { System.nanoTime() / 1_000_000 }

    /** What the user has typed so far, without separators and with look-alikes corrected. */
    fun normalize(typed: String): String = typed.uppercase(java.util.Locale.ROOT)
        .replace('O', '0').replace('I', '1').replace('L', '1').filter { it in ALPHABET }.take(LENGTH)

    /** In fours, as the Mac shows it. */
    fun grouped(code: String): String = code.chunked(4).joinToString(" ")

    fun charactersMissing(typed: String): Int = LENGTH - normalize(typed).length

    /** Only an SMSync code from a Mac; any other QR code is ignored. */
    fun fromQr(text: String): String? {
        if (!text.startsWith(PREFIX)) return null
        val code = text.substring(PREFIX.length)
        return code.takeIf { it.length == LENGTH && it.all { char -> char in ALPHABET } }
    }

    fun expect(code: String) = synchronized(lock) {
        require(code.length == LENGTH && code.all { it in ALPHABET })
        expected = Expected(code, clock() + VALID_MS)
    }

    fun cancel() = synchronized(lock) { expected = null }

    private fun active(): Expected? = expected?.takeIf { clock() < it.deadline } ?: run { expected = null; null }

    enum class State { NONE, WAITING, ADMITTED }

    /** NONE once the time ran out or the user went back. */
    fun state(): State = synchronized(lock) {
        val offer = active() ?: return State.NONE
        if (offer.token == null) State.WAITING else State.ADMITTED
    }

    class Answer(val token: String, val proof: String)

    /**
     * Null unless the caller proved it knows the code. One code admits one Mac; that Mac may ask
     * again with the same nonce, so a lost reply does not leave it half paired. Wrong proofs are
     * not counted: the code cannot be guessed, and counting would let a stranger block pairing.
     */
    fun answer(fingerprint: String, nonce: String, proof: String, issue: () -> String,
               stillValid: (String) -> Boolean): Answer? = synchronized(lock) {
        val offer = active() ?: return null
        if (!HEX.matches(nonce) || !HEX.matches(proof)) return null
        val wanted = sign(offer.code, "mac", fingerprint, nonce)
        if (!MessageDigest.isEqual(wanted.toByteArray(Charsets.US_ASCII), proof.toByteArray(Charsets.US_ASCII))) return null
        val token = when {
            offer.token == null -> issue().also { offer.token = it; offer.nonce = nonce }
            offer.nonce == nonce && stillValid(offer.token!!) -> offer.token!!
            else -> return null
        }
        Answer(token, sign(offer.code, "phone", fingerprint, nonce, token))
    }

    internal fun sign(code: String, vararg parts: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(code.toByteArray(Charsets.US_ASCII), "HmacSHA256"))
        return mac.doFinal(("SMSync pairing 2\n" + parts.joinToString("\n")).toByteArray(Charsets.US_ASCII))
            .joinToString("") { "%02x".format(it) }
    }
}
