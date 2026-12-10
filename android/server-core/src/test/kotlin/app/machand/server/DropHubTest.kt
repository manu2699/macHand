package app.machand.server

import app.andmac.proto.DropAck
import app.andmac.proto.DropKind
import app.andmac.proto.DropOffer
import app.andmac.proto.DropStatus
import app.andmac.proto.Event
import java.nio.file.Files
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class DropHubTest {
    private val dir = Files.createTempDirectory("drop").toFile()
    private var now = 1_000L
    private val acked = ArrayList<List<DropOffer>>()
    private val expired = ArrayList<List<DropOffer>>()
    private val hub = DropHub(dir, object : DropListener {
        override fun acked(offers: List<DropOffer>, ack: DropAck) { acked.add(offers) }
        override fun expired(offers: List<DropOffer>) { expired.add(offers) }
    }, clock = { now })

    private fun fileOffer(name: String = "a.txt", body: String = "hi"): DropOffer {
        val id = hub.newId()
        hub.stagedFile(id, name).writeText(body)
        return DropOffer(id = id, kind = DropKind.DROP_KIND_FILE, name = name, size = body.length.toLong())
    }

    @Test fun offerWaitsThenReplaysMarkedReplayed() {
        val o = fileOffer()
        assertFalse(hub.offer(o))                     // nobody listening
        val seen = ArrayList<Event>()
        hub.subscribe { seen.add(it) }
        assertEquals(1, seen.single().drops_offered.size)
        assertTrue(seen.single().drops_offered[0].replayed)
    }

    @Test fun liveOfferGoesToOpenStreamAndFileResolvesUntilAck() {
        val seen = ArrayList<Event>()
        hub.subscribe { seen.add(it) }
        val o = fileOffer()
        assertTrue(hub.offer(o))
        assertFalse(seen.single().drops_offered.single().replayed)
        assertNotNull(hub.resolveFile(o.id))
        hub.ack(DropAck(ids = listOf(o.id), status = DropStatus.DROP_STATUS_RECEIVED))
        assertNull(hub.resolveFile(o.id))
        assertEquals(1, acked.size)
        assertTrue(dir.listFiles()!!.isEmpty())       // staged copy is gone
    }

    @Test fun expiresWithoutActivityAndActivityKeepsItAlive() {
        val o = fileOffer()
        hub.offer(o)
        now += DropHub.TTL_MS - 1
        assertNotNull(hub.resolveFile(o.id))          // a pull restarts the clock
        now += DropHub.TTL_MS - 1
        hub.sweep()
        assertEquals(0, expired.size)
        now += 2
        hub.sweep()
        assertEquals(1, expired.size)
        assertNull(hub.resolveFile(o.id))
    }

    @Test fun keepsAtMostTwentyAndRejectsBadNames() {
        repeat(DropHub.MAX_OFFERS + 3) { hub.offer(fileOffer("f$it.txt")) }
        assertEquals(DropHub.MAX_OFFERS, hub.pending.size)
        assertEquals(3, expired.sumOf { it.size })
        assertTrue(runCatching { hub.stagedFile(hub.newId(), "../x") }.isFailure)
        assertTrue(runCatching { hub.stagedFile("drop:../../x", "x") }.isFailure)
    }
}
