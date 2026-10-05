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
