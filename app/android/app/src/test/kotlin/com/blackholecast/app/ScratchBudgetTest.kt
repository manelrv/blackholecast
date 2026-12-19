package com.blackholecast.app

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class ScratchBudgetTest {
    private fun budget(file: Long = 100, staged: Long = 250, settled: Long = 0, chunk: Long = 10) =
        ScratchBudget(file, staged, chunk) { settled }

    @Test
    fun aDeclaredSizeOverTheFileLimitIsPermanentlyTooLarge() {
        try {
            budget().reserve("a", 101)
            fail()
        } catch (e: ScratchBudget.TooLarge) {
            assertFalse(e.transient)
        }
    }

    @Test
    fun aRefusalCausedOnlyByTheSharedLimitIsTransient() {
        val b = budget()
        b.reserve("a", 100)
        b.reserve("b", 100)
        try {
            b.reserve("c", 100) // 300 > 250, each one alone is fine
            fail()
        } catch (e: ScratchBudget.TooLarge) {
            assertTrue(e.transient)
        }
    }

    @Test
    fun settledFilesWaitingForTheImportCount() {
        try {
            budget(settled = 200).reserve("a", 60)
            fail()
        } catch (e: ScratchBudget.TooLarge) {
            assertTrue(e.transient)
        }
        budget(settled = 200).reserve("a", 50)
    }

    @Test
    fun releasingFreesTheReservation() {
        val b = budget()
        b.reserve("a", 100)
        b.reserve("b", 100)
        b.release("a")
        b.reserve("c", 100)
    }

    @Test
    fun anUnknownSizeReservesOneChunkAndGrowsWhileCounting() {
        val b = budget()
        b.reserve("a", null)
        b.grow("a", 10)
        b.grow("a", 25) // moves the reservation past what was counted
        assertEquals(35L, b.reservedFor("a"))
        try {
            b.grow("a", 101)
            fail()
        } catch (e: ScratchBudget.TooLarge) {
            assertFalse(e.transient)
        }
    }

    @Test
    fun growingPastTheSharedLimitIsTransient() {
        val b = budget(staged = 120)
        b.reserve("a", 100)
        b.reserve("b", null)
        try {
            b.grow("b", 30)
            fail()
        } catch (e: ScratchBudget.TooLarge) {
            assertTrue(e.transient)
        }
    }

    @Test
    fun concurrentCopiesCanNeverReserveMoreThanTheSharedLimit() {
        val b = budget(file = 100, staged = 250)
        val pool = Executors.newFixedThreadPool(16)
        val start = CountDownLatch(1)
        val granted = AtomicInteger()
        repeat(16) { i ->
            pool.execute {
                start.await()
                try {
                    b.reserve("k$i", 100)
                    granted.incrementAndGet()
                } catch (e: ScratchBudget.TooLarge) {
                }
            }
        }
        start.countDown()
        pool.shutdown()
        pool.awaitTermination(10, java.util.concurrent.TimeUnit.SECONDS)
        assertEquals(2, granted.get())
        assertTrue(b.totalReserved() <= 250)
    }

    @Test
    fun anInvalidDeclaredSizeIsUnknownNeverCredit() {
        val b = budget()
        b.reserve("neg", -500)
        assertEquals(10L, b.reservedFor("neg")) // one chunk, as for an unknown size
        b.reserve("a", 100)
        b.reserve("b", 100)
        // The negative one did not make room: 10 + 200 + 100 > 250.
        try {
            b.reserve("c", 100)
            fail()
        } catch (e: ScratchBudget.TooLarge) {
            assertTrue(e.transient)
        }
        assertEquals(210L, b.totalReserved())
    }

    @Test
    fun zeroIsAValidSize() {
        val b = budget()
        b.reserve("z", 0)
        assertEquals(0L, b.reservedFor("z"))
    }
}
