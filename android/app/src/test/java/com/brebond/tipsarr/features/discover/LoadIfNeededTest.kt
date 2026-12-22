package com.brebond.tipsarr.features.discover

import com.brebond.tipsarr.core.api.TipsarrApi
import com.sun.net.httpserver.HttpServer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetSocketAddress
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * A load cancelled before its answer must not wedge the model: nothing catches the cancellation, so the phase
 * stays at [Phase.Loading] and the next loadIfNeeded has to load again. The unfolded fold switches the layout
 * a frame after launch, cancelling the first Discover load; the replacement root used to wait for a phase that
 * never arrived and showed skeletons forever. Reproduced against a local server that holds the first answer
 * back until the load has been cancelled.
 */
class LoadIfNeededTest {

    private val received = CountDownLatch(1)
    private val answerFirst = CountDownLatch(1)
    private val requests = AtomicInteger()
    private lateinit var server: HttpServer

    @Test
    fun mediaListLoadsAgainAfterACancelledLoad() {
        runBlocking {
            startServer()
            try {
                val model = MediaListModel(MediaListModel.Source.Trending, api())
                val first = launch { model.loadIfNeeded() }
                // The latch wait runs off the event loop: runBlocking has one thread, and blocking it would
                // stop the launched load from ever reaching the server.
                assertTrue("the server never saw the request", withContext(Dispatchers.IO) { received.await(5, TimeUnit.SECONDS) })
                assertEquals(Phase.Loading, model.phase)

                // Cancelled before the answer: nothing completed, so the phase stays at Loading.
                first.cancelAndJoin()
                answerFirst.countDown()
                assertEquals(Phase.Loading, model.phase)

                // The replacement root calls loadIfNeeded again: it must load, not wait for a phase that
                // never arrives.
                model.loadIfNeeded()
                assertEquals(Phase.Loaded, model.phase)
            } finally {
                answerFirst.countDown()
                server.stop(0)
            }
        }
    }

    @Test
    fun homeLoadsAgainAfterACancelledLoad() {
        runBlocking {
            startServer()
            try {
                val model = DiscoverHomeModel(api())
                val first = launch { model.loadIfNeeded() }
                assertTrue("the server never saw the request", withContext(Dispatchers.IO) { received.await(5, TimeUnit.SECONDS) })
                assertEquals(Phase.Loading, model.phase)

                first.cancelAndJoin()
                answerFirst.countDown()
                assertEquals(Phase.Loading, model.phase)

                model.loadIfNeeded()
                assertEquals(Phase.Loaded, model.phase)
            } finally {
                answerFirst.countDown()
                server.stop(0)
            }
        }
    }

    @Test
    fun twoConcurrentLoadsMakeOneRequest() {
        runBlocking {
            startServer()
            try {
                val model = MediaListModel(MediaListModel.Source.Trending, api())
                // The first caller holds the lock while its answer is held back; the second waits on it
                // instead of loading over the first.
                val first = launch { model.loadIfNeeded() }
                assertTrue("the server never saw the request", withContext(Dispatchers.IO) { received.await(5, TimeUnit.SECONDS) })
                val second = launch { model.loadIfNeeded() }

                // Let the first answer through: it completes and frees the lock, the second then sees Loaded.
                answerFirst.countDown()
                first.join()
                second.join()
                assertEquals(1, requests.get())
                assertEquals(Phase.Loaded, model.phase)
            } finally {
                answerFirst.countDown()
                server.stop(0)
            }
        }
    }

    private fun api() = TipsarrApi("http://127.0.0.1:${server.address.port}")

    /** Answers the first request only once [answerFirst] is released (the test cancels the load by then) and
     * the later ones at once: /suggestions gets the suggestion shape, anything else an empty media page. */
    private fun startServer() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.executor = Executors.newCachedThreadPool { runnable -> Thread(runnable).apply { isDaemon = true } }
        server.createContext("/") { exchange ->
            try {
                if (requests.getAndIncrement() == 0) {
                    received.countDown()
                    answerFirst.await(10, TimeUnit.SECONDS)
                }
                val body =
                    if (exchange.requestURI.path.endsWith("/suggestions")) """{"rows":[],"generating":false}"""
                    else """{"items":[],"page":1,"totalPages":1}"""
                val bytes = body.toByteArray()
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, bytes.size.toLong())
                exchange.responseBody.use { it.write(bytes) }
            } catch (_: Exception) {
                // The cancelled client closed the connection; there is nothing to answer.
            } finally {
                exchange.close()
            }
        }
        server.start()
    }
}
