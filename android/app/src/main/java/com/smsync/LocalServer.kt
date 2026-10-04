package com.smsync

import android.os.Handler
import android.os.Looper
import fi.iki.elonen.NanoHTTPD
import fi.iki.elonen.NanoWSD
import org.json.JSONArray
import org.json.JSONObject
import com.smsync.models.SmsMessage
import java.io.IOException

class LocalServer(
    private val smsReader: SmsReader,
    private val contactReader: ContactReader,
    private val authManager: AuthManager,
    private val onClientConnected: () -> Unit,
    private val onClientDisconnected: () -> Unit = {},
    private val onSyncPerformed: () -> Unit = {}
) : NanoWSD(8484) {

    private val wsClients = java.util.concurrent.CopyOnWriteArraySet<SmsWebSocket>()
    private val handler by lazy { Handler(Looper.getMainLooper()) }

    override fun serve(session: IHTTPSession): NanoHTTPD.Response {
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

        if (uri !in setOf("/api/info", "/api/sms", "/api/contacts", "/api/unpair", "/ws")) {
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
            "/api/info" -> handleInfo()
            "/api/sms" -> handleSms(params)
            "/api/contacts" -> handleContacts()
            else -> super.serve(session) // Authenticate before the WebSocket upgrade.
        }
    }

    override fun openWebSocket(handshake: IHTTPSession): NanoWSD.WebSocket {
        return SmsWebSocket(handshake)
    }

    private fun handleInfo(): NanoHTTPD.Response {
        val json = JSONObject().apply {
            put("deviceName", android.os.Build.MODEL)
            put("totalSMS", smsReader.getTotalCount())
            put("lastMessageTimestamp", smsReader.getLatestTimestamp())
            put("version", "1.0")
        }
        return jsonResponse(json)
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
        onSyncPerformed()
        return jsonResponse(json)
    }

    private fun handleContacts(): NanoHTTPD.Response {
        val contactsArray = JSONArray()
        contactReader.getAllContacts().forEach { contact ->
            contactsArray.put(JSONObject().apply {
                put("name", contact.name)
                put("number", contact.number)
            })
        }
        onSyncPerformed()
        return jsonResponse(JSONObject().apply {
            put("contacts", contactsArray)
            put("total", contactsArray.length())
        })
    }

    private fun jsonResponse(json: JSONObject, status: Response.Status = Response.Status.OK): NanoHTTPD.Response {
        return newFixedLengthResponse(status, "application/json", json.toString())
            .also { it.addHeader("Cache-Control", "no-store") }
    }

    fun broadcastMessage(message: SmsMessage) {
        val json = JSONObject().apply {
            put("event", "new_sms")
            put("data", JSONObject().apply {
                put("id", message.id)
                put("address", message.address)
                put("body", message.body)
                put("date", message.date)
                put("type", message.type)
                put("read", message.read)
            })
        }
        val messageStr = json.toString()
        for (client in wsClients) {
            try {
                if (!authManager.isAuthorized(client.authorization)) {
                    client.close(NanoWSD.WebSocketFrame.CloseCode.PolicyViolation, "Pairing revoked", false)
                    wsClients.remove(client)
                } else {
                    // Bytes admitted before revocation may already be in flight.
                    client.send(messageStr)
                }
            } catch (e: Exception) {
                wsClients.remove(client)
                runCatching { client.close(NanoWSD.WebSocketFrame.CloseCode.InternalServerError, "Connection closed", false) }
            }
        }
    }

    fun closeRevokedClients() {
        wsClients.filter { !authManager.isAuthorized(it.authorization) }.forEach { client ->
            wsClients.remove(client)
            runCatching { client.close(NanoWSD.WebSocketFrame.CloseCode.PolicyViolation, "Pairing revoked", false) }
        }
    }

    @Throws(IOException::class)
    fun startServer() {
        makeSecure(TlsIdentity.socketFactory(), null)
        start(NanoHTTPD.SOCKET_READ_TIMEOUT, false)
    }

    inner class SmsWebSocket(handshake: IHTTPSession) : NanoWSD.WebSocket(handshake) {
        val authorization = handshake.headers["authorization"]
        override fun onOpen() {
            if (!authManager.withAuthorization(authorization) { wsClients.add(this) }) {
                close(NanoWSD.WebSocketFrame.CloseCode.PolicyViolation, "Pairing revoked", false)
                return
            }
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

        override fun onException(exception: IOException) {
            wsClients.remove(this)
            handler.post { onClientDisconnected() }
        }

        override fun onMessage(message: NanoWSD.WebSocketFrame?) {
            // Client messages not handled in V1
        }
    }
}
