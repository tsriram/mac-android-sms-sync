package com.smsync

import fi.iki.elonen.NanoHTTPD
import org.junit.Assert.*
import org.junit.Test
import org.mockito.Mockito.*

class LocalServerAuthTest {
    private val sms = mock(SmsReader::class.java)
    private val contacts = mock(ContactReader::class.java)
    private val auth = AuthManager(MemoryPreferences())
    private val server = LocalServer(sms, contacts, auth, {})

    private fun request(path: String, token: String? = null, method: NanoHTTPD.Method = NanoHTTPD.Method.GET): NanoHTTPD.IHTTPSession {
        val session = mock(NanoHTTPD.IHTTPSession::class.java)
        `when`(session.uri).thenReturn(path)
        `when`(session.method).thenReturn(method)
        `when`(session.parameters).thenReturn(mutableMapOf())
        `when`(session.headers).thenReturn(mutableMapOf<String, String>().apply {
            if (token != null) put("authorization", "Bearer $token")
        })
        return session
    }

    @Test fun allSensitiveRoutesRejectMissingAndUnknownCredentialsBeforeReadingData() {
        for (path in listOf("/api/info", "/api/sms", "/api/contacts", "/api/unpair", "/ws")) {
            for (token in listOf(null, "a".repeat(64))) {
                assertEquals(NanoHTTPD.Response.Status.UNAUTHORIZED, server.serve(request(path, token)).status)
            }
        }
        verifyNoInteractions(sms, contacts)
    }

    @Test fun unpairEndpointRevokesOnlyTheCallingCredential() {
        val first = auth.pair(auth.generatePin())!!
        val second = auth.pair(auth.generatePin())!!
        assertEquals(NanoHTTPD.Response.Status.METHOD_NOT_ALLOWED, server.serve(request("/api/unpair", first)).status)
        assertEquals(NanoHTTPD.Response.Status.OK, server.serve(request("/api/unpair", first, NanoHTTPD.Method.POST)).status)
        assertEquals(NanoHTTPD.Response.Status.UNAUTHORIZED, server.serve(request("/api/info", first)).status)
        assertTrue(auth.isAuthorized("Bearer $second"))
    }

    @Test fun pinCannotBeReadOrGeneratedRemotelyAndGetPairingIsRejected() {
        assertEquals(NanoHTTPD.Response.Status.NOT_FOUND, server.serve(request("/api/pair/init")).status)
        assertNull(auth.getActivePin())
        assertEquals(NanoHTTPD.Response.Status.METHOD_NOT_ALLOWED, server.serve(request("/api/pair")).status)
    }

    @Test fun registeredCredentialCanReadMessagesAndContacts() {
        val token = auth.pair(auth.generatePin())!!
        `when`(sms.getAllSms(0, 200)).thenReturn(emptyList())
        `when`(contacts.getAllContacts()).thenReturn(emptyList())
        assertEquals(NanoHTTPD.Response.Status.OK, server.serve(request("/api/sms", token)).status)
        assertEquals(NanoHTTPD.Response.Status.OK, server.serve(request("/api/contacts", token)).status)
        verify(sms).getAllSms(0, 200)
        verify(contacts).getAllContacts()
    }

    private fun json(response: NanoHTTPD.Response): org.json.JSONObject {
        assertEquals(NanoHTTPD.Response.Status.OK, response.status)
        return org.json.JSONObject(response.data.bufferedReader().readText())
    }

    private fun sync(token: String): org.json.JSONObject {
        val session = request("/api/sync", token)
        `when`(session.parameters).thenReturn(mutableMapOf("after" to mutableListOf("0")))
        return json(server.serve(session))
    }

    @Test fun unusualMessageIsShortenedInsteadOfBlockingSync() {
        val token = auth.pair(auth.generatePin())!!
        val huge = com.smsync.models.SmsMessage(1, "9".repeat(600), "\uD83D\uDE00".repeat(10_000), Long.MAX_VALUE, 1, false)
        val normal = com.smsync.models.SmsMessage(2, "555", "ok", 5, 1, false)
        `when`(sms.syncPage(0, null, 200)).thenReturn(SmsReader.SyncPage(listOf(huge, normal), 2, 2, false))
        val page = sync(token)
        val first = page.getJSONArray("messages").getJSONObject(0)
        val body = first.getString("body")
        assertTrue(body.length <= ProtocolLimits.MESSAGE_CHARS && body.endsWith(ProtocolLimits.SHORTENED))
        assertFalse(body.removeSuffix(ProtocolLimits.SHORTENED).last().isHighSurrogate())
        assertEquals(512, first.getString("address").length)
        assertEquals(253_402_300_799_999L, first.getLong("date"))
        assertEquals("ok", page.getJSONArray("messages").getJSONObject(1).getString("body"))
        assertFalse(page.getBoolean("hasMore"))
    }

    @Test fun oversizedPageEndsEarlyWithoutLosingRows() {
        val token = auth.pair(auth.generatePin())!!
        val rows = (1L..200L).map { com.smsync.models.SmsMessage(it, "555", "\u0001".repeat(16_000), it, 1, false) }
        `when`(sms.syncPage(0, null, 200)).thenReturn(SmsReader.SyncPage(rows, 200, 200, false))
        `when`(sms.recentMessages()).thenReturn(rows.reversed())
        val page = sync(token)
        val messages = page.getJSONArray("messages")
        assertTrue(messages.length() in 1..199)
        assertTrue(page.getBoolean("hasMore"))
        assertEquals(messages.getJSONObject(messages.length() - 1).getLong("id"), page.getLong("next"))
        val recent = json(server.serve(request("/api/recent", token))).getJSONArray("messages")
        assertEquals(200L, recent.getJSONObject(recent.length() - 1).getLong("id"))
    }

    @Test fun codeDelayIsReportedAndChangesTheHistoryRevision() {
        val token = auth.pair(auth.generatePin())!!
        var delayed = true
        val server = LocalServer(sms, contacts, auth, {}, codesDelayed = { delayed })
        val before = json(server.serve(request("/api/info", token)))
        delayed = false
        val after = json(server.serve(request("/api/info", token)))
        assertTrue(before.getBoolean("codesDelayed"))
        assertFalse(after.getBoolean("codesDelayed"))
        assertNotEquals(before.getString("historyRevision"), after.getString("historyRevision"))
        assertEquals(after.getString("historyRevision"), json(server.serve(request("/api/info", token))).getString("historyRevision"))
    }

    @Test fun companionAccessEndsOnlyWithTheLastPairedMac() {
        val first = auth.pair(auth.generatePin())!!
        val second = auth.pair(auth.generatePin())!!
        var ended = 0
        val server = LocalServer(sms, contacts, auth, {}, onLastMacUnpaired = { ended++ })
        server.serve(request("/api/unpair", first, NanoHTTPD.Method.POST))
        assertEquals(0, ended)
        server.serve(request("/api/unpair", second, NanoHTTPD.Method.POST))
        assertEquals(1, ended)
        assertFalse(auth.hasPairedMacs())
    }

    @Test fun messagesCarryAConversationKeyOnlyForRealNumbers() {
        val token = auth.pair(auth.generatePin())!!
        val server = LocalServer(sms, contacts, auth, {}, conversationKey = { if (it.startsWith("650")) "+1$it" else null })
        `when`(sms.recentMessages()).thenReturn(listOf(
            com.smsync.models.SmsMessage(1, "6502530000", "a", 1, 1, false),
            com.smsync.models.SmsMessage(2, "AX-BANK", "b", 1, 1, false)))
        val rows = json(server.serve(request("/api/recent", token))).getJSONArray("messages")
        assertEquals("+16502530000", rows.getJSONObject(0).getString("key"))
        assertFalse(rows.getJSONObject(1).has("key"))
    }

    @Test fun authorizedWebSocketReachesUpgrade() {
        val token = auth.pair(auth.generatePin())!!
        val session = request("/ws", token)
        session.headers.putAll(mapOf("upgrade" to "websocket", "connection" to "Upgrade",
            "sec-websocket-version" to "13", "sec-websocket-key" to "dGhlIHNhbXBsZSBub25jZQ=="))
        assertEquals(NanoHTTPD.Response.Status.SWITCH_PROTOCOL, server.serve(session).status)
    }

    @Test fun pairingRequiresValidPinAndReturnedTokenAuthorizesRequests() {
        val pin = auth.generatePin()
        val session = request("/api/pair", method = NanoHTTPD.Method.POST)
        session.headers["content-type"] = "application/x-www-form-urlencoded"
        session.headers["content-length"] = "10"
        `when`(session.inputStream).thenAnswer { "pin=$pin".byteInputStream() }
        val response = server.serve(session)
        assertEquals(NanoHTTPD.Response.Status.OK, response.status)
        val json = org.json.JSONObject(response.data.bufferedReader().readText())
        assertTrue(auth.isAuthorized("Bearer " + json.getString("deviceToken")))
        assertEquals(NanoHTTPD.Response.Status.UNAUTHORIZED, server.serve(session).status)
    }
}
