package com.smsync

import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.util.concurrent.Callable
import java.util.concurrent.Executors

class AuthManagerTest {
    @Test fun pairingPersistsOnlyTokenHashAndConsumesPin() {
        val prefs = MemoryPreferences()
        val auth = AuthManager(prefs)
        val pin = auth.generatePin()
        val token = auth.pair(pin)!!
        assertTrue(token.matches(Regex("[0-9a-f]{64}")))
        assertTrue(AuthManager(prefs).isAuthorized("Bearer $token"))
        assertFalse(prefs.all.toString().contains(token))
        assertNull(auth.getActivePin())
        assertNull(auth.pair(pin))
    }

    @Test fun missingMalformedAndLegacyCredentialsAreRejected() {
        val auth = AuthManager(MemoryPreferences())
        listOf(null, "", "Bearer temp", "Basic abc", "Bearer " + "a".repeat(64), "Bearer a b").forEach {
            assertFalse(auth.isAuthorized(it))
        }
    }

    @Test fun expiredPinIsRejected() {
        val prefs = MemoryPreferences()
        val auth = AuthManager(prefs)
        val pin = auth.generatePin()
        prefs.edit().putLong("pin_expiry", 0).commit()
        assertNull(auth.pair(pin))
    }

    @Test fun fiveFailedAttemptsRequireNewPinFromPhone() {
        val prefs = MemoryPreferences()
        val auth = AuthManager(prefs)
        val pin = auth.generatePin()
        repeat(5) { assertNull(AuthManager(prefs).pair("invalid")) }
        assertNull(auth.pair(pin))
        val replacement = auth.generatePin()
        assertNotNull(auth.pair(replacement))
    }

    @Test fun concurrentPairingCanConsumePinOnlyOnce() {
        val prefs = MemoryPreferences()
        val pin = AuthManager(prefs).generatePin()
        val executor = Executors.newFixedThreadPool(4)
        try {
            val results = executor.invokeAll((1..8).map { Callable { AuthManager(prefs).pair(pin) } })
            assertEquals(1, results.count { it.get() != null })
        } finally { executor.shutdownNow() }
    }

    @Test(expected = IOException::class) fun failedCredentialPersistenceDoesNotReturnToken() {
        val prefs = MemoryPreferences()
        val auth = AuthManager(prefs)
        val pin = auth.generatePin()
        prefs.failWrites = true
        auth.pair(pin)
    }
}
