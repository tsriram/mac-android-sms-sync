package com.smsync

import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.util.concurrent.Callable
import java.util.concurrent.Executors

class AuthManagerTest {
    @Test fun legacyPlaintextEraCredentialsAreRejected() {
        val prefs = MemoryPreferences()
        val token = "a".repeat(64)
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(token.toByteArray())
            .joinToString("") { "%02x".format(it) }
        prefs.edit().putStringSet("paired_token_hashes_v1", mutableSetOf(hash)).commit()
        assertFalse(AuthManager(prefs).isAuthorized("Bearer $token"))
        prefs.edit().putString("current_pin", "123456").putLong("pin_expiry", Long.MAX_VALUE).commit()
        assertNull(AuthManager(prefs).pair("123456"))
    }

    @Test fun revocationPersistsAndCannotAuthorizeLiveDelivery() {
        val prefs = MemoryPreferences()
        val auth = AuthManager(prefs)
        val first = auth.pair(auth.generatePin())!!
        val second = auth.pair(auth.generatePin())!!
        auth.revoke("Bearer $first")
        val restored = AuthManager(prefs)
        assertFalse(restored.withAuthorization("Bearer $first") { fail("Revoked event delivered") })
        assertTrue(restored.isAuthorized("Bearer $second"))
        val unusedPin = auth.generatePin()
        auth.revokeAll()
        assertFalse(restored.isAuthorized("Bearer $second"))
        assertNull(restored.pair(unusedPin))
    }

    @Test fun macsAreListedAndRemovedOneAtATime() {
        val prefs = MemoryPreferences()
        val auth = AuthManager(prefs)
        val desk = auth.pair(auth.generatePin(), "  Desk\u0000 Mac ")!!
        val other = auth.pair(auth.generatePin())!!
        auth.noteSeen("Bearer $desk")
        val macs = AuthManager(prefs).pairedMacs()
        assertEquals(listOf("Desk Mac", null), macs.map { it.name })
        assertNotNull(macs[0].seenAt); assertNull(macs[1].seenAt)
        auth.revokeMac(macs[0].id)
        assertFalse(auth.isAuthorized("Bearer $desk"))
        assertTrue(auth.isAuthorized("Bearer $other"))
        assertEquals(1, auth.pairedMacs().size)
        auth.revoke("Bearer $other")
        assertTrue(auth.pairedMacs().isEmpty())
    }

    @Test fun oneNumberHasOneConversationKey() {
        val spellings = listOf("(650) 253-0000", "6502530000", "+1 650-253-0000", "+16502530000")
        assertEquals(setOf("+16502530000"), spellings.map { ContactNumberAliases.conversationKey(it, "US") }.toSet())
        for (sender in listOf("AX-HDFCBK", "72645", "Google", "")) assertNull(ContactNumberAliases.conversationKey(sender, "US"))
        assertNull(ContactNumberAliases.conversationKey("6502530000", null))
    }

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
