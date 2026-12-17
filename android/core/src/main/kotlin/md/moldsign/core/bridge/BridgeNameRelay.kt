package md.moldsign.core

import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * A way to the bridge that does not ask the network for its name.
 *
 * Portals call the bridge as `https://localhost.cts.md:18443`. Public DNS answers that name with 127.0.0.1,
 * but routers with DNS rebind protection (FRITZ!Box by default) drop answers that point to the device itself:
 * the bridge runs and the page still finds no card. The in-app browser is given this relay as the proxy for
 * that one host: it takes `CONNECT localhost.cts.md:<port>` and nothing else, and joins the connection to
 * the bridge on 127.0.0.1. It passes bytes on unread, so TLS still ends at the bridge.
 *
 * Pure JVM (java.net), like [BridgeServer]. The Swift core has the same relay (`BridgeNameRelay.swift`).
 *
 * @param bridgePort the port pages name, and the one the bridge listens on.
 * @param targetPort where the bridge really listens on 127.0.0.1, when it differs (tests).
 */
class BridgeNameRelay(
    bridgePort: Int = BridgeServer.DEFAULT_TLS_PORT,
    private val targetPort: Int = bridgePort,
    private val headTimeoutMs: Int = HEAD_TIMEOUT_MS,
) : Closeable {
    private val authority = "$HOST:$bridgePort"
    private val loopback = InetAddress.getByName("127.0.0.1")
    @Volatile private var server: ServerSocket? = null
    private var workers: ExecutorService? = null
    private val open = ConcurrentHashMap.newKeySet<Socket>()

    /** The port the relay listens on, or -1 when it does not. */
    val localPort: Int get() = server?.takeUnless { it.isClosed }?.localPort ?: -1

    /** Listens on a free port of 127.0.0.1 and returns it. Calling again returns the same port. */
    @Synchronized
    fun start(): Int {
        server?.takeUnless { it.isClosed }?.let { return it.localPort }
        val socket = ServerSocket(0, 16, loopback)
        val pool = Executors.newCachedThreadPool { task -> Thread(task, "bridge-name-relay").apply { isDaemon = true } }
        server = socket
        workers = pool
        pool.execute { accept(socket, pool) }
        return socket.localPort
    }

    @Synchronized
    override fun close() {
        runCatching { server?.close() }
        server = null
        workers?.shutdownNow()
        workers = null
        // A blocked read does not notice the interrupt; closing its socket ends it.
        open.toList().forEach { runCatching { it.close() } }
        open.clear()
    }

    private fun accept(socket: ServerSocket, pool: ExecutorService) {
        while (!socket.isClosed) {
            val client = try { socket.accept() } catch (_: IOException) { break }
            try { pool.execute { serve(client, pool) } } catch (_: RejectedExecutionException) { runCatching { client.close() } }
        }
    }

    private fun serve(client: Socket, pool: ExecutorService) {
        open += client
        try { tunnel(client, pool) } finally { open -= client }
    }

    private fun tunnel(client: Socket, pool: ExecutorService) {
        client.use {
            val fromClient = client.getInputStream()
            val toClient = client.getOutputStream()
            val head = try {
                client.soTimeout = headTimeoutMs
                readHead(fromClient)
            } catch (_: SocketTimeoutException) { null } catch (_: IOException) { return }
            if (head == null) { refuse(toClient, "400 Bad Request"); return }
            if (!asksForTheBridge(head)) { refuse(toClient, "403 Forbidden"); return }
            val bridge = Socket()
            try {
                bridge.connect(InetSocketAddress(loopback, targetPort), CONNECT_TIMEOUT_MS)
            } catch (_: IOException) {
                // Nothing listens there: the bridge is off or its port belongs to another app.
                runCatching { bridge.close() }
                refuse(toClient, "502 Bad Gateway")
                return
            }
            open += bridge
            bridge.use {
                try {
                    client.soTimeout = 0 // a signature poll waits as long as the person does
                    toClient.write("HTTP/1.1 200 Connection established\r\n\r\n".toByteArray(Charsets.US_ASCII))
                    toClient.flush()
                    val back = pool.submit { pass(bridge.getInputStream(), toClient, client) }
                    pass(fromClient, bridge.getOutputStream(), bridge)
                    runCatching { back.get() }
                } catch (_: IOException) {
                } catch (_: RejectedExecutionException) {
                } finally { open -= bridge }
            }
        }
    }

    /** The request head without its final blank line, or null when it is longer than a request for the bridge can be. */
    private fun readHead(input: InputStream): String? {
        // Byte by byte: nothing after the blank line may be taken from the stream, it belongs to the bridge.
        val head = StringBuilder()
        while (head.length <= MAX_HEAD) {
            val byte = input.read()
            if (byte < 0) throw IOException("closed before the request ended")
            head.append(byte.toChar())
            if (head.endsWith("\r\n\r\n")) return head.substring(0, head.length - 4)
        }
        return null
    }

    /** `CONNECT localhost.cts.md:<port> HTTP/1.x` and nothing else: this is not a proxy to anywhere. */
    private fun asksForTheBridge(head: String): Boolean {
        val parts = head.substringBefore("\r\n").split(' ').filter { it.isNotEmpty() }
        return parts.size == 3 && parts[0] == "CONNECT" && parts[1].lowercase() == authority &&
            parts[2].startsWith("HTTP/1.")
    }

    /** Copies until the source ends, then tells the other side that no more will come. */
    private fun pass(source: InputStream, destination: OutputStream, destinationSocket: Socket) {
        val buffer = ByteArray(64 * 1024)
        try {
            while (true) {
                val count = source.read(buffer)
                if (count < 0) break
                destination.write(buffer, 0, count)
                destination.flush()
            }
            runCatching { destinationSocket.shutdownOutput() }
        } catch (_: IOException) {
            runCatching { destinationSocket.close() }
        }
    }

    private fun refuse(output: OutputStream, status: String) {
        runCatching {
            output.write("HTTP/1.1 $status\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray(Charsets.US_ASCII))
            output.flush()
        }
    }

    companion object {
        const val HOST = "localhost.cts.md"
        private const val MAX_HEAD = 8 * 1024
        private const val HEAD_TIMEOUT_MS = 10_000
        private const val CONNECT_TIMEOUT_MS = 5_000
    }
}
