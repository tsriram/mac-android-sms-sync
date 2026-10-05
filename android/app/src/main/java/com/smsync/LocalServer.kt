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
    private val onDataRequested: () -> Unit = {},
    hostname: String? = null,
    private val isAvailable: () -> Boolean = { true },
    private val hasContactsAccess: () -> Boolean = { true },
    private val onSmsAccessLost: () -> Unit = {}
) : NanoWSD(hostname, 8484) {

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
        OwnedClientHandler(socket, input)

    private inner class OwnedClientHandler(val socket: java.net.Socket, input: java.io.InputStream) : ClientHandler(input, socket) {
        override fun close() {
            runCatching { socket.close() }
            super.close()
        }
        fun enableLiveTimeout() { socket.soTimeout = 45_000 }
    }

    private val wsClients = java.util.concurrent.CopyOnWriteArraySet<SmsWebSocket>()
    private val handler by lazy { Handler(Looper.getMainLooper()) }

    @Volatile private var closed = false
    val hasClients: Boolean get() = wsClients.isNotEmpty()
    private val delivery = java.util.concurrent.ThreadPoolExecutor(1, 1, 0L,
        java.util.concurrent.TimeUnit.MILLISECONDS, java.util.concurrent.ArrayBlockingQueue<Runnable>(32),
        java.util.concurrent.ThreadFactory { task -> Thread(task, "smsync-delivery").apply { isDaemon = true } })

    override fun serve(session: IHTTPSession): NanoHTTPD.Response {
        if (closed || !isAvailable()) {
            if (!closed) onSmsAccessLost()
            return jsonResponse(JSONObject().put("error", "Sync paused on phone"), Response.Status.SERVICE_UNAVAILABLE)
        }
        return try {
            serveAvailable(session)
        } catch (error: SecurityException) {
            onSmsAccessLost()
            jsonResponse(JSONObject().put("error", "SMS access unavailable on phone"), Response.Status.FORBIDDEN)
        }
    }

    private fun serveAvailable(session: IHTTPSession): NanoHTTPD.Response {
        val uri = session.uri
        val params = session.parms

        if (uri == "/api/pair") {
            if (session.method != Method.POST) {
                return jsonResponse(JSONObject().put("error", "Use POST to pair"), Response.Status.METHOD_NOT_ALLOWED)
            }
            // PINs belong in the request body, never a URL or discovery response.
            if (session.headers["content-type"]?.substringBefore(';')?.trim() != "application/x-www-form-urlencoded") {
                return jsonResponse(JSONObject().put("error", "Expected form data"), Response.Status.BAD_REQUEST)
            }
            return try {
                session.parseBody(mutableMapOf())
                handlePair(session.parms)
            } catch (e: IOException) {
                jsonResponse(JSONObject().put("error", "Could not complete pairing"), Response.Status.INTERNAL_ERROR)
            } catch (e: ResponseException) {
                jsonResponse(JSONObject().put("error", "Invalid pairing request"), Response.Status.BAD_REQUEST)
            }
        }

        if (uri !in setOf("/api/info", "/api/recent", "/api/sync", "/api/sms", "/api/contacts", "/api/unpair", "/ws")) {
            return newFixedLengthResponse(Response.Status.NOT_FOUND, "text/plain", "Not found")
        }
        if (!authManager.isAuthorized(session.headers["authorization"])) {
            return jsonResponse(JSONObject().put("error", "Pair this Mac with the phone to continue"), Response.Status.UNAUTHORIZED)
                .also { it.addHeader("WWW-Authenticate", "Bearer") }
        }
        if (uri == "/api/unpair") {
            if (session.method != Method.POST) {
                return jsonResponse(JSONObject().put("error", "Use POST"), Response.Status.METHOD_NOT_ALLOWED)
            }
            return try {
                authManager.revoke(session.headers["authorization"])
                closeRevokedClients()
                jsonResponse(JSONObject().put("revoked", true))
            } catch (e: IOException) {
                jsonResponse(JSONObject().put("error", "Could not revoke access"), Response.Status.INTERNAL_ERROR)
            }
        }
        if (session.method != Method.GET) {
            return jsonResponse(JSONObject().put("error", "Use GET"), Response.Status.METHOD_NOT_ALLOWED)
        }
        return when (uri) {
            "/api/info" -> handleInfo(params["light"] == "1")
            "/api/recent" -> try { handleRecent() } catch (_: IOException) {
                jsonResponse(JSONObject().put("error", "Recent messages unavailable"), Response.Status.SERVICE_UNAVAILABLE)
            }
            "/api/sync" -> handleSync(params)
            "/api/sms" -> handleSms(params)
            "/api/contacts" -> handleContacts()
            else -> super.serve(session) // Authenticate before the WebSocket upgrade.
        }
    }

    override fun openWebSocket(handshake: IHTTPSession): NanoWSD.WebSocket {
        return SmsWebSocket(handshake)
    }

    private fun handleInfo(light: Boolean): NanoHTTPD.Response {
        val json = JSONObject().apply {
            put("deviceName", android.os.Build.MODEL)
            if (!light) {
                put("totalSMS", smsReader.getTotalCount())
                put("lastMessageTimestamp", smsReader.getLatestTimestamp())
            }
            put("historyRevision", "$historyEpoch:${historyGeneration.get()}")
            put("recentPreview", true)
            put("version", "2.0")
            put("syncProtocol", 2)
        }
        return jsonResponse(json)
    }

    private fun handleRecent(): NanoHTTPD.Response {
        val messages = smsReader.recentMessages().sortedBy { it.id }
        val upper = messages.lastOrNull()?.id ?: 0L
        val array = JSONArray()
        messages.forEach { msg -> array.put(JSONObject().apply {
            put("id", msg.id); put("address", msg.address); put("body", msg.body)
            put("date", msg.date); put("type", msg.type); put("read", msg.read)
        }) }
        return jsonResponse(JSONObject().apply {
            put("protocol", 2); put("after", 0); put("upper", upper); put("next", upper)
            put("hasMore", false); put("messages", array)
        })
    }

    private fun handlePair(params: Map<String, String>): NanoHTTPD.Response {
        val pin = params["pin"] ?: return jsonResponse(
            JSONObject().apply { put("paired", false); put("error", "Missing pin") },
            Response.Status.BAD_REQUEST
        )

        val deviceToken = authManager.pair(pin)
        if (deviceToken != null) {
            val json = JSONObject().apply {
                put("paired", true)
                put("deviceToken", deviceToken)
            }
            return jsonResponse(json)
        }

        return jsonResponse(
            JSONObject().apply { put("paired", false); put("error", "Invalid pin") },
            Response.Status.UNAUTHORIZED
        )
    }

    private fun handleSync(params: Map<String, String>): NanoHTTPD.Response {
        val after = params["after"]?.toLongOrNull()
        val upper = params["upper"]?.toLongOrNull()
        val limit = params["limit"]?.toIntOrNull() ?: 200
        if (after == null || after < 0 || (params.containsKey("upper") && upper == null) ||
            (upper != null && upper < after) || (upper == null && after != 0L) ||
            limit !in 1..500 || (params.containsKey("limit") && params["limit"]?.toIntOrNull() == null)) {
            return jsonResponse(JSONObject().put("error", "Invalid sync cursor"), Response.Status.BAD_REQUEST)
        }
        return try {
            val page = smsReader.syncPage(after, upper, limit)
            val messages = JSONArray()
            page.messages.forEach { msg -> messages.put(JSONObject().apply {
                put("id", msg.id); put("address", msg.address); put("body", msg.body)
                put("date", msg.date); put("type", msg.type); put("read", msg.read)
            }) }
            jsonResponse(JSONObject().apply {
                put("protocol", 2); put("after", after); put("upper", page.upper)
                put("next", page.next); put("hasMore", page.hasMore); put("messages", messages)
            }).also { onDataRequested() }
        } catch (_: IOException) {
            jsonResponse(JSONObject().put("error", "SMS provider unavailable; retry sync"), Response.Status.SERVICE_UNAVAILABLE)
        }
    }

    private fun handleSms(params: Map<String, String>): NanoHTTPD.Response {
        val since = params["since"]?.toLongOrNull()
        val offset = params["offset"]?.toIntOrNull() ?: 0
        val limit = params["limit"]?.toIntOrNull() ?: 500

        val messages = if (since != null) {
            smsReader.getSmsSince(since)
        } else {
            smsReader.getAllSms(offset, limit)
        }

        val messagesArray = JSONArray()
        messages.forEach { msg ->
            messagesArray.put(JSONObject().apply {
                put("id", msg.id)
                put("address", msg.address)
                put("body", msg.body)
                put("date", msg.date)
                put("type", msg.type)
                put("read", msg.read)
            })
        }

        val json = JSONObject().apply {
            put("messages", messagesArray)
            put("total", smsReader.getTotalCount())
            put("hasMore", offset + limit < smsReader.getTotalCount())
        }
        onDataRequested()
        return jsonResponse(json)
    }

    private fun handleContacts(): NanoHTTPD.Response {
        val contactsArray = JSONArray()
        // Contacts are optional, including revocation between the check and provider query.
        val contacts = if (hasContactsAccess()) try {
            contactReader.getAllContacts()
        } catch (_: SecurityException) { emptyList() } else emptyList()
        contacts.forEach { contact ->
            contactsArray.put(JSONObject().apply {
                put("name", contact.name)
                put("number", contact.number)
            })
        }
        onDataRequested()
        return jsonResponse(JSONObject().apply {
            put("contacts", contactsArray)
            put("total", contactsArray.length())
        })
    }

    private fun jsonResponse(json: JSONObject, status: Response.Status = Response.Status.OK): NanoHTTPD.Response {
        return newFixedLengthResponse(status, "application/json", json.toString())
            .also { it.addHeader("Cache-Control", "no-store") }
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
