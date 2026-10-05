package com.smsync

import fi.iki.elonen.NanoHTTPD
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.RejectedExecutionException

/** No queued sockets or unbounded thread creation. One instance belongs to one server. */
class BoundedRequestRunner : NanoHTTPD.AsyncRunner {
    companion object {
        // A provider call may ignore interruption. Old server generations keep their
        // slot until returning, so repeated restarts cannot create unlimited workers.
        private val slots = java.util.concurrent.Semaphore(8)
    }
    private val lock = Any()
    private val clients = mutableSetOf<NanoHTTPD.ClientHandler>()
    private var stopped = false
    val current = ThreadLocal<NanoHTTPD.ClientHandler>()
    private val executor = ThreadPoolExecutor(0, 8, 30L, TimeUnit.SECONDS,
        SynchronousQueue<Runnable>(), { task -> Thread(task, "smsync-request").apply { isDaemon = true } })

    override fun exec(client: NanoHTTPD.ClientHandler) {
        if (!slots.tryAcquire()) { client.close(); return }
        val accepted = synchronized(lock) {
            if (stopped) false else { clients.add(client); true }
        }
        if (!accepted) { slots.release(); client.close(); return }
        try {
            executor.execute {
                current.set(client)
                try { client.run() }
                finally { current.remove(); client.close(); finished(client) }
            }
        } catch (_: RejectedExecutionException) { client.close(); finished(client) }
    }

    // NanoHTTPD invokes this before ClientHandler.run returns. The wrapper releases
    // ownership only after all handler cleanup has finished.
    override fun closed(client: NanoHTTPD.ClientHandler) {}

    private fun finished(client: NanoHTTPD.ClientHandler) {
        if (synchronized(lock) { clients.remove(client) }) slots.release()
    }

    override fun closeAll() {
        val snapshot = synchronized(lock) { clients.toList() }
        snapshot.forEach { it.close() }
    }

    fun shutdown() {
        synchronized(lock) { stopped = true }
        closeAll()
        executor.shutdownNow()
    }
}
