package com.smsync

import android.content.SharedPreferences
import java.io.IOException
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Locale
import java.util.UUID

class AuthManager(private val prefs: SharedPreferences) {
    companion object {
        private const val PREF_TOKEN_HASHES = "paired_token_hashes_v2"
        private const val PREF_MACS = "paired_macs_v1"
        private const val SEEN_INTERVAL_MS = 600_000L
        private const val MAC_NAME_CHARS = 64
        private const val PREF_CURRENT_PIN = "current_pin"
        private const val PREF_PIN_EXPIRY = "pin_expiry"
        private const val PREF_PIN_DEADLINE = "pin_monotonic_deadline"
        private const val PREF_PIN_PROCESS = "pin_process"
        private val processID = UUID.randomUUID().toString()
        private const val PREF_PIN_ATTEMPTS = "pin_attempts"
        private const val PIN_EXPIRY_MS = 120_000L
        private const val MAX_PIN_ATTEMPTS = 5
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

    fun revokeMac(id: String) = synchronized(lock) {
        val hashes = prefs.getStringSet(PREF_TOKEN_HASHES, emptySet())!!.toMutableSet()
        if (!hashes.remove(id)) return@synchronized
        persist(prefs.edit().putStringSet(PREF_TOKEN_HASHES, hashes)
            .putString(PREF_MACS, details().apply { remove(id) }.toString()))
    }

    private val secureRandom = SecureRandom()

    fun generatePin(): String = synchronized(lock) {
        val previous = prefs.getString(PREF_CURRENT_PIN, null)
        var pin: String
        do { pin = String.format(Locale.US, "%06d", secureRandom.nextInt(1_000_000)) } while (pin == previous)
        persist(prefs.edit()
            .putInt("auth_version", 2)
            .remove("paired_token_hashes_v1")
            .putString(PREF_CURRENT_PIN, pin)
            .putLong(PREF_PIN_EXPIRY, System.currentTimeMillis() + PIN_EXPIRY_MS)
            .putLong(PREF_PIN_DEADLINE, System.nanoTime() + PIN_EXPIRY_MS * 1_000_000)
            .putString(PREF_PIN_PROCESS, processID)
            .putInt(PREF_PIN_ATTEMPTS, 0))
        return@synchronized pin
    }

    data class ActivePin(val pin: String, val expiresAtMillis: Long, val expiresAtNanos: Long)

    // Read code and deadline under the same lock used by pairing and regeneration.
    fun getActivePinInfo(): ActivePin? = synchronized(lock) {
        if (prefs.getInt("auth_version", 0) != 2) return@synchronized null
        if (prefs.getString(PREF_PIN_PROCESS, null) != processID) return@synchronized null
        val expires = prefs.getLong(PREF_PIN_EXPIRY, 0)
        val deadline = prefs.getLong(PREF_PIN_DEADLINE, 0)
        if (System.currentTimeMillis() >= expires || deadline - System.nanoTime() <= 0 ||
            prefs.getInt(PREF_PIN_ATTEMPTS, 0) >= MAX_PIN_ATTEMPTS) return@synchronized null
        val pin = prefs.getString(PREF_CURRENT_PIN, null) ?: return@synchronized null
        ActivePin(pin, expires, deadline)
    }

    fun getActivePin(): String? = getActivePinInfo()?.pin

    // Consuming a PIN and registering its credential must be one atomic operation.
    // Only hashes are stored on the phone; legacy unregistered tokens are rejected.
    fun pair(pin: String, macName: String? = null): String? = synchronized(lock) {
        val storedPin = getActivePin() ?: return@synchronized null
        val attempts = prefs.getInt(PREF_PIN_ATTEMPTS, 0) + 1
        if (!MessageDigest.isEqual(storedPin.toByteArray(Charsets.UTF_8), pin.toByteArray(Charsets.UTF_8))) {
            persist(prefs.edit().putInt(PREF_PIN_ATTEMPTS, attempts))
            return@synchronized null
        }

        val bytes = ByteArray(32).also { secureRandom.nextBytes(it) }
        val token = bytes.joinToString("") { "%02x".format(it) }
        val hashes = prefs.getStringSet(PREF_TOKEN_HASHES, emptySet())!!.toMutableSet()
        hashes.add(hash(token))
        val mac = org.json.JSONObject().put("pairedAt", System.currentTimeMillis())
        macName?.filter { !it.isISOControl() }?.trim()?.take(MAC_NAME_CHARS)?.ifBlank { null }?.let { mac.put("name", it) }
        persist(prefs.edit()
            .putString(PREF_MACS, details().put(hash(token), mac).toString())
            .putStringSet(PREF_TOKEN_HASHES, hashes)
            .remove(PREF_CURRENT_PIN)
            .remove(PREF_PIN_EXPIRY)
            .remove(PREF_PIN_DEADLINE)
            .remove(PREF_PIN_PROCESS)
            .remove(PREF_PIN_ATTEMPTS))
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
        persist(prefs.edit().remove(PREF_TOKEN_HASHES).remove(PREF_MACS).remove(PREF_CURRENT_PIN)
            .remove(PREF_PIN_EXPIRY).remove(PREF_PIN_DEADLINE).remove(PREF_PIN_PROCESS).remove(PREF_PIN_ATTEMPTS))
    }

    private fun hash(token: String): String = MessageDigest.getInstance("SHA-256")
        .digest(token.toByteArray(Charsets.UTF_8))
        .joinToString("") { "%02x".format(it) }

    private fun persist(editor: SharedPreferences.Editor) {
        if (!editor.commit()) throw IOException("Could not save pairing credentials")
    }
}
