package com.smsync

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayOutputStream
import java.net.Socket
import java.security.KeyStore
import java.security.MessageDigest
import java.security.cert.X509Certificate
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509TrustManager

@RunWith(AndroidJUnit4::class)
class TlsIdentityTest {
    @Test fun keystoreIdentitySupportsTlsPairingAndLiveRevocation() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val prefs = context.getSharedPreferences("tls-instrumentation", 0)
        prefs.edit().clear().commit()
        val auth = AuthManager(prefs)
        val connected = CountDownLatch(1)
        val server = LocalServer(SmsReader(context.contentResolver), ContactReader(context.contentResolver), auth, { connected.countDown() })
        val fingerprint = TlsIdentity.fingerprint()
        assertEquals(fingerprint, TlsIdentity.fingerprint())
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        assertNull(keyStore.getKey("smsync-tls-ec-v1", null).encoded)
        val tls = SSLContext.getInstance("TLS")
        tls.init(null, arrayOf(object : X509TrustManager {
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
            override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) { error("Not a server") }
            override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
                chain[0].checkValidity()
                chain[0].verify(chain[0].publicKey)
                val actual = MessageDigest.getInstance("SHA-256").digest(chain[0].encoded).joinToString("") { "%02x".format(it) }
                require(actual == fingerprint)
            }
        }), null)
        fun socket(tls12: Boolean = false): SSLSocket = (tls.socketFactory.createSocket("127.0.0.1", 8484) as SSLSocket).apply {
            soTimeout = 5_000
            if (tls12) enabledProtocols = arrayOf("TLSv1.2")
            startHandshake()
            assertTrue(session.protocol in listOf("TLSv1.2", "TLSv1.3"))
        }
        server.startServer()
        try {
            val code = "K7QF2M9XR4TB8WNC"
            PairingOffer.expect(code)
            val token = socket(tls12 = true).use {
                val nonce = "1".repeat(64)
                val body = "nonce=$nonce&proof=" + PairingOffer.sign(code, "mac", fingerprint, nonce)
                it.getOutputStream().write(("POST /api/pair HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: ${body.length}\r\n\r\n$body").toByteArray())
                val (headers, response) = response(it)
                assertTrue(headers.startsWith("HTTP/1.1 200"))
                JSONObject(response).getString("deviceToken")
            }
            val live = socket()
            live.use {
                it.getOutputStream().write(("GET /ws HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer $token\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n").toByteArray())
                assertTrue(response(it).first.startsWith("HTTP/1.1 101"))
                assertTrue(connected.await(5, TimeUnit.SECONDS))
                auth.revokeAll()
                server.closeRevokedClients()
                // Revocation closes the transport directly; no close frame is promised.
                val next = runCatching { it.getInputStream().read() }
                assertFalse("Revoked connection stayed open", next.exceptionOrNull() is java.net.SocketTimeoutException)
                assertEquals(-1, next.getOrDefault(-1))
            }
            socket().use {
                it.getOutputStream().write("GET /api/info HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer $token\r\n\r\n".toByteArray())
                assertTrue(response(it).first.startsWith("HTTP/1.1 401"))
            }
            Socket("127.0.0.1", 8484).use {
                it.soTimeout = 3_000
                it.getOutputStream().write("GET /api/info HTTP/1.1\r\nHost: localhost\r\n\r\n".toByteArray())
                val first = runCatching { it.getInputStream().read() }.getOrDefault(-1)
                assertNotEquals('H'.code, first) // No plaintext HTTP listener.
            }
        } finally {
            server.stop()
            prefs.edit().clear().commit()
        }
    }

    private fun response(socket: Socket): Pair<String, String> {
        val stream = socket.getInputStream()
        val output = ByteArrayOutputStream()
        while (true) {
            val byte = stream.read()
            check(byte >= 0) { "Unexpected EOF" }
            output.write(byte)
            if (output.toString("UTF-8").endsWith("\r\n\r\n")) break
            check(output.size() < 16_384)
        }
        val headers = output.toString("UTF-8")
        val length = Regex("content-length: (\\d+)", RegexOption.IGNORE_CASE).find(headers)?.groupValues?.get(1)?.toInt() ?: 0
        val body = ByteArray(length)
        var offset = 0
        while (offset < length) {
            val read = stream.read(body, offset, length - offset)
            check(read > 0)
            offset += read
        }
        return headers to String(body, Charsets.UTF_8)
    }
}
