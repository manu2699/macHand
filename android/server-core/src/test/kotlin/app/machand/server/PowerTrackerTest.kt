package app.machand.server

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertEquals

class PowerTrackerTest {
    @Test
    fun hammeringOpenAndCloseFromManyThreadsEndsIdle() {
        repeat(20) {
            val first = AtomicInteger()
            val tracker = PowerTracker { first.incrementAndGet() }
            val pool = Executors.newFixedThreadPool(16)
            val start = CountDownLatch(1)
            repeat(16) { n ->
                pool.execute {
                    start.await()
                    repeat(2_000) {
                        tracker.activeStream(+1)
                        if (n % 4 == 0) tracker.transfers(it % 2 == 0)
                        tracker.activeStream(-1)
                    }
                    if (n % 4 == 0) tracker.transfers(false)
                }
            }
            start.countDown()
            pool.shutdown()
            check(pool.awaitTermination(60, java.util.concurrent.TimeUnit.SECONDS))
            assertEquals(Power.IDLE, tracker.power.value)
            assertEquals(1, first.get())      // told once, however many threads got there
        }
    }

    @Test
    fun streamsAndTransfersEachKeepItActive() {
        val t = PowerTracker()
        assertEquals(Power.IDLE, t.power.value)
        t.activeStream(+1); assertEquals(Power.ACTIVE, t.power.value)
        t.transfers(true); t.activeStream(-1); assertEquals(Power.ACTIVE, t.power.value)
        t.transfers(false); assertEquals(Power.IDLE, t.power.value)
    }
}
