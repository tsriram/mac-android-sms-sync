package com.smsync

import android.os.Handler
import android.os.Looper
import fi.iki.elonen.NanoHTTPD
import fi.iki.elonen.NanoWSD
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException

class LocalServer(
    private val smsReader: SmsReader,
    private val contactReader: ContactReader,
    private val authManager: AuthManager,
    private val onClientConnected: () -> Unit,
    private val onClientDisconnected: () -> Unit = {},
    /** Called with how far a long history pass is, or null when nothing is left to send. */
    private val onDataRequested: (CopyProgress?) -> Unit = {},
    hostname: String? = null,
    private val isAvailable: () -> Boolean = { true },
    private val hasContactsAccess: () -> Boolean = { true },
    private val onSmsAccessLost: () -> Unit = {},
    private val codesDelayed: () -> Boolean = { false },
    private val onLastMacUnpaired: () -> Unit = {},
    private val numberRegion: String? = null,
    private val conversationKey: (String) -> String? = { null },
    private val fingerprint: () -> String = TlsIdentity::fingerprint,
    private val approvingCodes: () -> Boolean = { false },
    private val onPaired: () -> Unit = {},
    /** False once the user turned contact names off, whatever Android still allows. */
    private val sharesContacts: () -> Boolean = { true }
) : NanoWSD(hostname, 8484) {

    companion object {
        /** The only request body the phone accepts. */
        internal const val PAIR_BODY = 141
        private val PAIR_FORM = Regex("nonce=([0-9a-f]{64})&proof=([0-9a-f]{64})")
    }

    /** [total] is 0 when the phone could not count its messages. [first] is false when the Mac only checks its copy. */
    data class CopyProgress(val done: Int, val total: Int, val first: Boolean) {
        fun stored() = "$done/$total/$first"
        companion object {
            fun parse(text: String?): CopyProgress? {
                val parts = text?.split('/')?.takeIf { it.size == 3 } ?: return null
                return CopyProgress(parts[0].toIntOrNull() ?: return null, parts[1].toIntOrNull() ?: return null, parts[2].toBoolean())
            }
        }
    }

    /** One Mac's walk through the history: [before] messages precede the page after [after]. */
    private class Pass(val upper: Long, val total: Int, val first: Boolean, val after: Long, val before: Int, val next: Long, val done: Int)
    private val passes = java.util.concurrent.ConcurrentHashMap<String, Pass>()

    /** Never fails a page: progress is only for the screen. */
    private fun progress(mac: String?, after: Long, upper: Long, next: Long, sent: Int, more: Boolean): CopyProgress? {
        if (mac == null) return null
        val last = passes[mac]?.takeIf { it.upper == upper }
        if (!more) {
            passes.remove(mac)
            // A single page above 0 may only recheck recent messages, so it proves nothing about the rest.
            if (after == 0L || last?.next == after) authManager.noteCopied(mac)
            return null
        }
        val before = when {
            after == 0L -> 0
            last?.next == after -> last.done
            last?.after == after -> last.before // The Mac asked for the same page again.
            else -> runCatching { smsReader.countUpTo(after) }.getOrDefault(0) // Resumed after an interruption.
        }
        val total = last?.total ?: runCatching { smsReader.countUpTo(upper) }.getOrDefault(0)
        val pass = Pass(upper, total, last?.first ?: !authManager.hasCopy(mac), after, before, next, before + sent)
        passes[mac] = pass
        return CopyProgress(pass.done, if (total == 0) 0 else maxOf(total, pass.done), pass.first)
    }

    private val historyEpoch = java.util.UUID.randomUUID().toString()
    private val historyGeneration = java.util.concurrent.atomic.AtomicLong(0)
    private val requests = BoundedRequestRunner()
    private val membershipLock = Any()
    private val deadlines = java.util.concurrent.ScheduledThreadPoolExecutor(1) { task ->
        Thread(task, "smsync-write-deadline").apply { isDaemon = true }
    }.apply { removeOnCancelPolicy = true }
    init { setAsyncRunner(requests) }

    // Close the socket before stream cleanup, without waiting for a WebSocket close frame.
    override fun createClientHandler(socket: java.net.Socket, input: java.io.InputStream): ClientHandler =
        OwnedClientHandler(socket, ProtocolInputStream(input))

    private inner class OwnedClientHandler(val socket: java.net.Socket, val input: ProtocolInputStream) : ClientHandler(input, socket) {
        private val deadline = deadlines.schedule({ close() }, 30, java.util.concurrent.TimeUnit.SECONDS)
        override fun close() {
            deadline.cancel(false)
            runCatching { socket.close() }
            super.close()
        }
        fun enableLiveTimeout() {
            socket.soTimeout = 45_000
            input.startFrameDeadline = { deadlines.schedule({ close() }, 5, java.util.concurrent.TimeUnit.SECONDS) }
            input.live = true
            deadline.cancel(false)
        }
    }

    private val wsClients = java.util.concurrent.CopyOnWriteArraySet<SmsWebSocket>()
    private val handler by lazy { Handler(Looper.getMainLooper()) }

    @Volatile private var closed = false
    /** The paired Macs with a live connection. */
    val connectedMacs: Set<String> get() = wsClients.mapNotNull { it.mac }.toSet()
    private val delivery = java.util.concurrent.ThreadPoolExecutor(1, 1, 0L,
        java.util.concurrent.TimeUnit.MILLISECONDS, java.util.concurrent.ArrayBlockingQueue<Runnable>(32),
        java.util.concurrent.ThreadFactory { task -> Thread(task, "smsync-delivery").apply { isDaemon = true } })

    override fun serve(session: IHTTPSession): NanoHTTPD.Response {
        if (closed || !isAvailable()) {
            if (!closed) onSmsAccessLost()
            return jsonResponse(JSONObject().put("error", "Sync paused on phone"), Response.Status.SERVICE_UNAVAILABLE)
        }
        return try {
            serveAvailable(session).also { if (session.uri != "/ws") it.addHeader("Connection", "close") }
        } catch (_: ProtocolLimits.Exceeded) {
            jsonResponse(JSONObject().put("error", "Data exceeds supported size").put("code", "size_limit"), Response.Status.PAYLOAD_TOO_LARGE)
        } catch (error: SecurityException) {
            onSmsAccessLost()
            jsonResponse(JSONObject().put("error", "SMS access unavailable on phone"), Response.Status.FORBIDDEN)
        } catch (_: IOException) {
            jsonResponse(JSONObject().put("error", "Phone data is temporarily unavailable").put("code", "provider_unavailable"), Response.Status.SERVICE_UNAVAILABLE)
        } catch (_: RuntimeException) {
            jsonResponse(JSONObject().put("error", "Could not read phone data").put("code", "provider_failure"), Response.Status.INTERNAL_ERROR)
        }
    }

    private fun serveAvailable(session: IHTTPSession): NanoHTTPD.Response {
        val uri = session.uri
        val allowed = when (uri) {
            "/api/info" -> setOf("light")
            "/api/sync" -> setOf("after", "upper", "limit")
            "/api/sms" -> setOf("offset", "limit")
            else -> emptySet()
        }
        val values = session.parameters
        if (values.any { it.key !in allowed || it.value.size != 1 } ||
            session.headers.containsKey("transfer-encoding") || session.headers.containsKey("content-encoding")) {
            return jsonResponse(JSONObject().put("error", "Unsupported or duplicate parameters"), Response.Status.BAD_REQUEST)
        }
        val params = values.mapValues { it.value.single() }
        val bodyLength = session.headers["content-length"]
        if (uri != "/api/pair" && bodyLength != null && bodyLength != "0") {
            return jsonResponse(JSONObject().put("error", "Request body is not supported"), Response.Status.BAD_REQUEST)
        }

        if (uri == "/api/pair") {
            if (session.method != Method.POST) {
                return jsonResponse(JSONObject().put("error", "Use POST to pair"), Response.Status.METHOD_NOT_ALLOWED)
            }
            // Proofs belong in the request body, never a URL or discovery response.
            if (session.headers["content-type"]?.substringBefore(';')?.trim() != "application/x-www-form-urlencoded") {
                return jsonResponse(JSONObject().put("error", "Expected form data"), Response.Status.BAD_REQUEST)
            }
            if (bodyLength != PAIR_BODY.toString()) return jsonResponse(JSONObject().put("error", "Expected a pairing proof"), Response.Status.BAD_REQUEST)
            val body = ByteArray(PAIR_BODY)
            var read = 0
            while (read < body.size) {
                val count = session.inputStream.read(body, read, body.size - read)
                if (count < 0) throw IOException("Incomplete pairing request")
                read += count
            }
            val form = PAIR_FORM.matchEntire(String(body, Charsets.US_ASCII))
                ?: return jsonResponse(JSONObject().put("error", "Invalid pairing proof"), Response.Status.BAD_REQUEST)
            // Optional and untrusted: shown only in this phone's list of paired Macs.
            val name = session.headers["x-smsync-mac-name"]?.takeIf { it.length <= 768 }
                ?.let { runCatching { java.net.URLDecoder.decode(it, "UTF-8") }.getOrNull() }
            return handlePair(form.groupValues[1], form.groupValues[2], name)
        }

        if (uri !in setOf("/api/info", "/api/recent", "/api/sync", "/api/sms", "/api/contacts", "/api/unpair", "/ws")) {
            return newFixedLengthResponse(Response.Status.NOT_FOUND, "text/plain", "Not found")
        }
        if (!authManager.isAuthorized(session.headers["authorization"])) {
            return jsonResponse(JSONObject().put("error", "Pair this Mac with the phone to continue"), Response.Status.UNAUTHORIZED)
                .also { it.addHeader("WWW-Authenticate", "Bearer") }
        }
        authManager.noteSeen(session.headers["authorization"])
        if (uri == "/api/unpair") {
            if (session.method != Method.POST) {
                return jsonResponse(JSONObject().put("error", "Use POST"), Response.Status.METHOD_NOT_ALLOWED)
            }
            return try {
                authManager.revoke(session.headers["authorization"])
                closeRevokedClients()
                if (!authManager.hasPairedMacs()) onLastMacUnpaired()
                jsonResponse(JSONObject().put("revoked", true))
            } catch (e: IOException) {
                jsonResponse(JSONObject().put("error", "Could not revoke access"), Response.Status.INTERNAL_ERROR)
            }
        }
        if (session.method != Method.GET) {
            return jsonResponse(JSONObject().put("error", "Use GET"), Response.Status.METHOD_NOT_ALLOWED)
        }
        if (params.any { (key, value) -> key != "light" && (value.isEmpty() || !value.all { it in '0'..'9' }) } ||
            (params.containsKey("light") && params["light"] !in setOf("0", "1"))) {
            return jsonResponse(JSONObject().put("error", "Invalid numeric parameter"), Response.Status.BAD_REQUEST)
        }
        return when (uri) {
            "/api/info" -> handleInfo(params["light"] == "1")
            "/api/recent" -> handleRecent()
            "/api/sync" -> handleSync(params, authManager.macId(session.headers["authorization"]))
            "/api/sms" -> handleSms(params)
            "/api/contacts" -> handleContacts()
            else -> super.serve(session) // Authenticate before the WebSocket upgrade.
        }
    }

    override fun openWebSocket(handshake: IHTTPSession): NanoWSD.WebSocket {
        return SmsWebSocket(handshake)
    }

    private fun handleInfo(light: Boolean): NanoHTTPD.Response {
        val delayed = codesDelayed()
        val json = JSONObject().apply {
            put("deviceName", android.os.Build.MODEL)
            if (!light) {
                put("totalSMS", smsReader.getTotalCount())
                put("lastMessageTimestamp", smsReader.getLatestTimestamp())
            }
            put("historyRevision", "$historyEpoch:${historyGeneration.get()}:${if (delayed) 1 else 0}")
            // Visibility changes without a provider change, so it is part of the revision above.
            put("codesDelayed", delayed)
            // The user is approving codes on this phone now, so the Mac should make itself findable.
            if (delayed && approvingCodes()) put("approvingCodes", true)
            put("recentPreview", true)
            // Conversation keys depend on it, so a change makes the Mac check its whole copy.
            numberRegion?.let { put("numberRegion", it) }
            put("version", "2.0")
            put("syncProtocol", 2)
        }
        return jsonResponse(json)
    }

    private fun handleRecent(): NanoHTTPD.Response {
        // Newest messages win the byte budget; the preview is never authoritative.
        val rows = fittingMessages(smsReader.recentMessages()).sortedBy { it.getLong("id") }
        val upper = rows.lastOrNull()?.getLong("id") ?: 0L
        val array = JSONArray(rows)
        return jsonResponse(JSONObject().apply {
            put("protocol", 2); put("after", 0); put("upper", upper); put("next", upper)
            put("hasMore", false); put("messages", array)
        })
    }

    private fun handlePair(nonce: String, proof: String, macName: String?): NanoHTTPD.Response {
        // The same reply for "not waiting" and "wrong code" tells a stranger nothing.
        val answer = PairingOffer.answer(fingerprint(), nonce, proof, issue = { authManager.issue(macName) },
            stillValid = { authManager.isAuthorized("Bearer $it") })
            ?: return jsonResponse(JSONObject().put("paired", false), Response.Status.UNAUTHORIZED)
        onPaired()
        return jsonResponse(JSONObject().put("paired", true).put("deviceToken", answer.token)
            .put("proof", answer.proof).put("deviceName", android.os.Build.MODEL))
    }

    private fun handleSync(params: Map<String, String>, mac: String?): NanoHTTPD.Response {
        val after = params["after"]?.toLongOrNull()
        val upper = params["upper"]?.toLongOrNull()
        val limit = params["limit"]?.toIntOrNull() ?: 200
        if (after == null || after < 0 || (params.containsKey("upper") && upper == null) ||
            (upper != null && upper < after) || (upper == null && after != 0L) ||
            limit !in 1..200 || (params.containsKey("limit") && params["limit"]?.toIntOrNull() == null)) {
            return jsonResponse(JSONObject().put("error", "Invalid sync cursor"), Response.Status.BAD_REQUEST)
        }
        return try {
            val page = smsReader.syncPage(after, upper, limit)
            val rows = fittingMessages(page.messages)
            // A page over the byte budget ends early at its last sent row. The remaining
            // rows are requested next, so nothing is skipped or treated as deleted.
            val cut = rows.size < page.messages.size
            if (cut && rows.isEmpty()) throw ProtocolLimits.Exceeded()
            val next = if (cut) rows.last().getLong("id") else page.next
            jsonResponse(JSONObject().apply {
                put("protocol", 2); put("after", after); put("upper", page.upper)
                put("next", next)
                put("hasMore", cut || page.hasMore); put("messages", JSONArray(rows))
            }).also { onDataRequested(progress(mac, after, page.upper, next, rows.size, cut || page.hasMore)) }
        } catch (error: ProtocolLimits.Exceeded) { throw error
        } catch (_: IOException) {
            jsonResponse(JSONObject().put("error", "SMS provider unavailable; retry sync"), Response.Status.SERVICE_UNAVAILABLE)
        }
    }

    private fun handleSms(params: Map<String, String>): NanoHTTPD.Response {
        val offset = params["offset"]?.toIntOrNull() ?: if (params.containsKey("offset")) -1 else 0
        val limit = params["limit"]?.toIntOrNull() ?: if (params.containsKey("limit")) -1 else 200
        if (offset !in 0..100_000 || limit !in 1..200) return jsonResponse(JSONObject().put("error", "Invalid page bounds"), Response.Status.BAD_REQUEST)
        val messages = smsReader.getAllSms(offset, limit)

        val messagesArray = messageArray(messages)
        val json = JSONObject().apply {
            put("messages", messagesArray)
            put("total", smsReader.getTotalCount())
            put("hasMore", offset + limit < smsReader.getTotalCount())
        }
        onDataRequested(null)
        return jsonResponse(json)
    }

    private fun handleContacts(): NanoHTTPD.Response {
        val contactsArray = JSONArray()
        // An empty list, unlike a refusal, makes the Mac forget the names it has.
        if (!sharesContacts()) return jsonResponse(JSONObject().put("contacts", contactsArray).put("total", 0))
        // Contacts are optional, including revocation between the check and provider query.
        if (!hasContactsAccess()) return jsonResponse(JSONObject().put("error", "Allow Contacts access on your phone").put("code", "contacts_permission"), Response.Status.FORBIDDEN)
        val contacts = try { contactReader.getAllContacts() } catch (_: SecurityException) {
            return jsonResponse(JSONObject().put("error", "Allow Contacts access on your phone").put("code", "contacts_permission"), Response.Status.FORBIDDEN)
        }
        var contactBytes = 512
        for (contact in contacts) {
            val value = JSONObject().apply {
                put("name", contact.name)
                put("number", contact.number)
                put("aliases", JSONArray(contact.aliases))
            }
            contactBytes += value.toString().toByteArray(Charsets.UTF_8).size + 1
            if (contactBytes > ProtocolLimits.RESPONSE_BYTES) break // Keep the names that fit.
            contactsArray.put(value)
        }
        onDataRequested(null)
        return jsonResponse(JSONObject().apply {
            put("contacts", contactsArray)
            put("total", contactsArray.length())
        })
    }

    private fun messageJSON(msg: com.smsync.models.SmsMessage): JSONObject {
        return JSONObject().apply {
            put("id", msg.id); put("address", ProtocolLimits.clip(msg.address, ProtocolLimits.ADDRESS_CHARS))
            put("body", ProtocolLimits.body(msg.body))
            put("date", ProtocolLimits.date(msg.date)); put("type", ProtocolLimits.type(msg.type)); put("read", msg.read)
            keyFor(msg.address)?.let { put("key", it) }
        }
    }

    // A history repeats few addresses, and parsing one is far slower than looking it up.
    private val keys = java.util.concurrent.ConcurrentHashMap<String, String>()
    private fun keyFor(address: String): String? {
        if (address.length > ProtocolLimits.ADDRESS_CHARS) return null
        if (keys.size > 5_000) keys.clear()
        return keys.getOrPut(address) { conversationKey(address) ?: "" }.ifEmpty { null }
    }

    /** The longest prefix whose encoded rows stay within the response limit. */
    private fun fittingMessages(rows: List<com.smsync.models.SmsMessage>): List<JSONObject> {
        val result = mutableListOf<JSONObject>()
        var size = 512
        for (row in rows) {
            val value = messageJSON(row)
            size += value.toString().toByteArray(Charsets.UTF_8).size + 1
            if (size > ProtocolLimits.RESPONSE_BYTES) break
            result.add(value)
        }
        return result
    }

    private fun messageArray(rows: List<com.smsync.models.SmsMessage>): JSONArray {
        val result = JSONArray()
        var size = 512
        rows.forEach {
            val value = messageJSON(it)
            size += value.toString().toByteArray(Charsets.UTF_8).size + 1
            if (size > ProtocolLimits.RESPONSE_BYTES) throw ProtocolLimits.Exceeded()
            result.put(value)
        }
        return result
    }

    private fun jsonResponse(json: JSONObject, status: Response.Status = Response.Status.OK): NanoHTTPD.Response {
        val text = json.toString()
        if (text.toByteArray(Charsets.UTF_8).size > ProtocolLimits.RESPONSE_BYTES) throw ProtocolLimits.Exceeded()
        return newFixedLengthResponse(status, "application/json", text)
            .also { it.addHeader("Cache-Control", "no-store"); it.addHeader("Connection", "close") }
    }

    // Provider changes are invalidations, including edits and deletes. The authenticated
    // paged API is the only source of truth; socket delivery is never a durable checkpoint.
    fun broadcastSyncRequired() {
        historyGeneration.incrementAndGet()
        if (closed || !isAvailable()) return
        try {
            delivery.execute {
                for (client in wsClients) {
                    if (closed || !isAvailable()) return@execute
                    if (authManager.isAuthorized(client.authorization)) {
                        try { client.send("{\"event\":\"sync_required\"}") }
                        catch (_: IOException) { client.abort() }
                    }
                }
            }
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            delivery.queue.clear()
            wsClients.toList().forEach { it.abort() }
        }
    }

    fun closeRevokedClients() {
        wsClients.filter { !authManager.isAuthorized(it.authorization) }.forEach { client ->
            client.abort()
        }
    }

    override fun stop() {
        closed = true
        delivery.shutdownNow()
        deadlines.shutdownNow()
        requests.shutdown()
        // Close raw sockets first; do not wait for a close frame behind a stalled write.
        try { super.stop() } finally { wsClients.clear() }
    }

    @Throws(IOException::class)
    fun startServer() {
        makeSecure(TlsIdentity.socketFactory(), null)
        start(NanoHTTPD.SOCKET_READ_TIMEOUT, false)
    }

    inner class SmsWebSocket(handshake: IHTTPSession) : NanoWSD.WebSocket(handshake) {
        val authorization = handshake.headers["authorization"]
        val mac = authManager.macId(authorization)
        private val owner = requests.current.get()
        fun abort() {
            wsClients.remove(this)
            owner?.close()
            handler.post { onClientDisconnected() }
        }
        override fun sendFrame(frame: NanoWSD.WebSocketFrame) {
            val deadline = try {
                deadlines.schedule({ abort() }, 3, java.util.concurrent.TimeUnit.SECONDS)
            } catch (_: java.util.concurrent.RejectedExecutionException) { throw IOException("Sync stopped") }
            try { super.sendFrame(frame) }
            finally { deadline.cancel(false) }
        }

        override fun onOpen() {
            try { (owner as? OwnedClientHandler)?.enableLiveTimeout() }
            catch (_: IOException) { abort(); return }
            var admitted = false
            val authorized = authManager.withAuthorization(authorization) {
                synchronized(membershipLock) {
                    if (!closed && isAvailable() && wsClients.size < 4) {
                        wsClients.add(this)
                        admitted = true
                    }
                }
            }
            if (!authorized || !admitted || closed || !isAvailable()) { abort(); return }
            handler.post { onClientConnected() }
        }

        override fun onClose(
            code: NanoWSD.WebSocketFrame.CloseCode,
            reason: String?,
            initiatedByRemote: Boolean
        ) {
            wsClients.remove(this)
            handler.post { onClientDisconnected() }
        }

        override fun onPong(frame: NanoWSD.WebSocketFrame?) {}

        override fun onException(exception: IOException) { abort() }

        override fun onMessage(message: NanoWSD.WebSocketFrame?) {
            // Client messages not handled in V1
        }
    }
}
