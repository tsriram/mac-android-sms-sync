package com.smsync

import android.content.SharedPreferences
import java.io.IOException
import java.security.MessageDigest
import java.security.SecureRandom

class AuthManager(private val prefs: SharedPreferences) {
    companion object {
        private const val PREF_TOKEN_HASHES = "paired_token_hashes_v2"
        private const val PREF_MACS = "paired_macs_v1"
        private const val SEEN_INTERVAL_MS = 600_000L
        private const val MAC_NAME_CHARS = 64
        private val lock = Any()
        private val TOKEN_PATTERN = Regex("[0-9a-f]{64}")
    }

    /** [id] is the stored credential hash; it identifies a pairing but cannot be used to connect. */
    data class PairedMac(val id: String, val name: String?, val pairedAt: Long?, val seenAt: Long?)

    private fun details(): org.json.JSONObject =
        runCatching { org.json.JSONObject(prefs.getString(PREF_MACS, null) ?: "{}") }.getOrElse { org.json.JSONObject() }

    fun pairedMacs(): List<PairedMac> = synchronized(lock) {
        val details = details()
        prefs.getStringSet(PREF_TOKEN_HASHES, emptySet())!!.map { id ->
            val mac = details.optJSONObject(id)
            PairedMac(id, mac?.optString("name")?.ifBlank { null },
                mac?.optLong("pairedAt")?.takeIf { it > 0 }, mac?.optLong("seenAt")?.takeIf { it > 0 })
        }.sortedByDescending { it.seenAt ?: it.pairedAt ?: 0 }
    }

    /** Which paired Mac sent this header, as in [PairedMac.id]. */
    fun macId(header: String?): String? = synchronized(lock) {
        if (isAuthorized(header)) hash(header!!.substringAfter(' ')) else null
    }

    /** For display only, so it is saved rarely and a lost write does not matter. */
    fun noteSeen(header: String?) = synchronized(lock) {
        if (!isAuthorized(header)) return@synchronized
        val id = hash(header!!.substringAfter(' '))
        val details = details()
        val mac = details.optJSONObject(id) ?: org.json.JSONObject()
        val now = System.currentTimeMillis()
        if (now - mac.optLong("seenAt") in 0 until SEEN_INTERVAL_MS) return@synchronized
        prefs.edit().putString(PREF_MACS, details.put(id, mac.put("seenAt", now)).toString()).apply()
    }

    /**
     * Whether this Mac already holds a full copy, so another pass only checks it. Pairings from before
     * this was recorded count as copied after a day. For display only.
     */
    fun hasCopy(id: String): Boolean = synchronized(lock) {
        val mac = details().optJSONObject(id) ?: return@synchronized true
        mac.optBoolean("copied") || System.currentTimeMillis() - mac.optLong("pairedAt") > 86_400_000L
    }

    fun noteCopied(id: String) = synchronized(lock) {
        val details = details()
        val mac = details.optJSONObject(id) ?: return@synchronized
        if (!mac.optBoolean("copied")) prefs.edit().putString(PREF_MACS, details.put(id, mac.put("copied", true)).toString()).apply()
    }

    fun revokeMac(id: String) = synchronized(lock) {
        val hashes = prefs.getStringSet(PREF_TOKEN_HASHES, emptySet())!!.toMutableSet()
        if (!hashes.remove(id)) return@synchronized
        persist(prefs.edit().putStringSet(PREF_TOKEN_HASHES, hashes)
            .putString(PREF_MACS, details().apply { remove(id) }.toString()))
    }

    private val secureRandom = SecureRandom()

    /**
     * Admits one Mac. Call only after it proved it knows the code the user entered; see [PairingOffer].
     * Only a hash is stored on the phone.
     */
    fun issue(macName: String? = null): String = synchronized(lock) {
        val bytes = ByteArray(32).also { secureRandom.nextBytes(it) }
        val token = bytes.joinToString("") { "%02x".format(it) }
        val hashes = prefs.getStringSet(PREF_TOKEN_HASHES, emptySet())!!.toMutableSet()
        hashes.add(hash(token))
        val mac = org.json.JSONObject().put("pairedAt", System.currentTimeMillis())
        macName?.filter { !it.isISOControl() }?.trim()?.take(MAC_NAME_CHARS)?.ifBlank { null }?.let { mac.put("name", it) }
        persist(prefs.edit()
            .putString(PREF_MACS, details().put(hash(token), mac).toString())
            .putStringSet(PREF_TOKEN_HASHES, hashes))
        return@synchronized token
    }

    fun hasPairedMacs(): Boolean = synchronized(lock) {
        prefs.getStringSet(PREF_TOKEN_HASHES, emptySet())!!.isNotEmpty()
    }

    fun isAuthorized(header: String?): Boolean = synchronized(lock) {
        val parts = header?.split(' ') ?: return@synchronized false
        if (parts.size != 2 || !parts[0].equals("Bearer", ignoreCase = true)) return@synchronized false
        val token = parts[1]
        if (!TOKEN_PATTERN.matches(token)) return@synchronized false
        val candidate = hash(token).toByteArray(Charsets.UTF_8)
        return@synchronized prefs.getStringSet(PREF_TOKEN_HASHES, emptySet())!!.any {
            MessageDigest.isEqual(it.toByteArray(Charsets.UTF_8), candidate)
        }
    }

    // Serialize connection admission against revocation. Never do blocking I/O in action.
    fun withAuthorization(header: String?, action: () -> Unit): Boolean = synchronized(lock) {
        if (!isAuthorized(header)) return@synchronized false
        action()
        true
    }

    fun revoke(header: String?) = synchronized(lock) {
        if (!isAuthorized(header)) return@synchronized
        revokeMac(hash(header!!.substringAfter(' ')))
    }

    fun revokeAll() = synchronized(lock) {
        persist(prefs.edit().remove(PREF_TOKEN_HASHES).remove(PREF_MACS))
    }

    private fun hash(token: String): String = MessageDigest.getInstance("SHA-256")
        .digest(token.toByteArray(Charsets.UTF_8))
        .joinToString("") { "%02x".format(it) }

    private fun persist(editor: SharedPreferences.Editor) {
        if (!editor.commit()) throw IOException("Could not save pairing credentials")
    }
}
