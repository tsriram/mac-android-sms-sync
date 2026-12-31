package com.smsync

import org.junit.Assert.*
import org.junit.Test
import java.io.IOException

class AuthManagerTest {
    @Test fun legacyPlaintextEraCredentialsAreRejected() {
        val prefs = MemoryPreferences()
        val token = "a".repeat(64)
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(token.toByteArray())
            .joinToString("") { "%02x".format(it) }
        prefs.edit().putStringSet("paired_token_hashes_v1", mutableSetOf(hash)).commit()
        assertFalse(AuthManager(prefs).isAuthorized("Bearer $token"))
    }

    @Test fun revocationPersistsAndCannotAuthorizeLiveDelivery() {
        val prefs = MemoryPreferences()
        val auth = AuthManager(prefs)
        val first = auth.issue()
        val second = auth.issue()
        auth.revoke("Bearer $first")
        val restored = AuthManager(prefs)
        assertFalse(restored.withAuthorization("Bearer $first") { fail("Revoked event delivered") })
        assertTrue(restored.isAuthorized("Bearer $second"))
        auth.revokeAll()
        assertFalse(restored.isAuthorized("Bearer $second"))
    }

    @Test fun macsAreListedAndRemovedOneAtATime() {
        val prefs = MemoryPreferences()
        val auth = AuthManager(prefs)
        val desk = auth.issue("  Desk\u0000 Mac ")
        val other = auth.issue()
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

    @Test fun onlyATokenHashIsSaved() {
        val prefs = MemoryPreferences()
        val token = AuthManager(prefs).issue()
        assertTrue(token.matches(Regex("[0-9a-f]{64}")))
        assertTrue(AuthManager(prefs).isAuthorized("Bearer $token"))
        assertFalse(prefs.all.toString().contains(token))
    }

    @Test fun missingMalformedAndLegacyCredentialsAreRejected() {
        val auth = AuthManager(MemoryPreferences())
        listOf(null, "", "Bearer temp", "Basic abc", "Bearer " + "a".repeat(64), "Bearer a b").forEach {
            assertFalse(auth.isAuthorized(it))
        }
    }

    @Test(expected = IOException::class) fun failedCredentialPersistenceDoesNotReturnToken() {
        val prefs = MemoryPreferences()
        prefs.failWrites = true
        AuthManager(prefs).issue()
    }

    @Test fun aConnectionIsMatchedToItsOwnMac() {
        val auth = AuthManager(MemoryPreferences())
        val air = auth.issue("Air"); val mini = auth.issue("mini")
        assertEquals("Air", auth.pairedMacs().single { it.id == auth.macId("Bearer $air") }.name)
        assertEquals("mini", auth.pairedMacs().single { it.id == auth.macId("Bearer $mini") }.name)
        assertNull(auth.macId("Bearer " + "0".repeat(64)))
        assertNull(auth.macId(null))
    }
}
