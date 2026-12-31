package com.smsync

import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import java.util.concurrent.Callable
import java.util.concurrent.Executors

class PairingOfferTest {
    private val code = "K7QF2M9XR4TB8WNC"
    private val identity = "f".repeat(64)
    private var now = 0L

    @Before fun fixedTime() { PairingOffer.clock = { now }; PairingOffer.cancel() }
    @After fun realTime() { PairingOffer.cancel(); PairingOffer.clock = { System.nanoTime() / 1_000_000 } }

    private fun ask(nonce: String = "1".repeat(64), issue: () -> String = { "token" }) = PairingOffer.answer(
        identity, nonce, PairingOffer.sign(code, "mac", identity, nonce), issue) { true }

    @Test fun typedCodesAreShownInFoursLikeOnTheMac() {
        assertEquals("K7QF 2M9X R", PairingOffer.grouped(PairingOffer.normalize("k7qf2m9xr")))
        assertEquals("K7QF", PairingOffer.grouped("K7QF"))
        assertEquals("", PairingOffer.grouped(""))
        val whole = PairingOffer.grouped("K7QF2M9XR4TB8WNC")
        assertEquals("K7QF2M9XR4TB8WNC", PairingOffer.normalize(whole))
    }

    @Test fun typedCodesForgiveSpacingCaseAndLookAlikes() {
        assertEquals(code, PairingOffer.normalize(" k7qf-2m9x r4tb 8wnc"))
        assertEquals("0110", PairingOffer.normalize("oIl0"))
        assertEquals(6, PairingOffer.charactersMissing("K7QF 2M9X R4"))
        assertEquals(0, PairingOffer.charactersMissing(code + "EXTRA"))
    }

    @Test fun otherQrCodesAreIgnored() {
        assertEquals(code, PairingOffer.fromQr("SMSYNC2:$code"))
        for (text in listOf("", code, "https://example.com", "SMSYNC1:$code", "SMSYNC2:${code}0", "SMSYNC2:" + "U".repeat(16)))
            assertNull(PairingOffer.fromQr(text))
    }

    /** The Mac app's tests check the same values, so the two cannot drift apart. */
    @Test fun proofsMatchTheMacApp() {
        val nonce = "1".repeat(64)
        assertEquals("2f74ba955015d51a71bb88b72440f2ec1876cbe257893594c67a7f989a74ad71", PairingOffer.sign(code, "mac", identity, nonce))
        assertEquals("f5189978e3e9853a46176c7bcfc5f04878ce08b9acac652bce4d756a2aea27dd", PairingOffer.sign(code, "phone", identity, nonce, "a".repeat(64)))
    }

    @Test fun codeStopsWorkingAfterItsTimeOrWhenTheUserGoesBack() {
        PairingOffer.expect(code)
        assertEquals(PairingOffer.State.WAITING, PairingOffer.state())
        now = PairingOffer.VALID_MS
        assertEquals(PairingOffer.State.NONE, PairingOffer.state()); assertNull(ask())
        PairingOffer.expect(code); PairingOffer.cancel()
        assertNull(ask())
    }

    @Test fun oneCodeAdmitsOneMac() {
        PairingOffer.expect(code)
        val executor = Executors.newFixedThreadPool(4)
        try {
            val answers = executor.invokeAll((0..7).map { Callable { ask(it.toString().repeat(64)) } })
            assertEquals(1, answers.count { it.get() != null })
        } finally { executor.shutdownNow() }
        assertEquals(PairingOffer.State.ADMITTED, PairingOffer.state())
    }

    @Test fun failureToSaveDoesNotUseUpTheCode() {
        PairingOffer.expect(code)
        assertTrue(runCatching { ask { throw java.io.IOException() } }.isFailure)
        assertNotNull(ask())
    }
}
