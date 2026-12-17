package md.moldsign.core

import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class BridgeNameRelayTest {
    private val loopback = InetAddress.getByName("127.0.0.1")
    private val echo = Echo()
    private val relays = mutableListOf<BridgeNameRelay>()

    @After fun stop() {
        relays.forEach { it.close() }
        echo.close()
    }

    private fun relay(target: Int = echo.port, headTimeoutMs: Int = 10_000) =
        BridgeNameRelay(bridgePort = 18443, targetPort = target, headTimeoutMs = headTimeoutMs).also { relays += it }

    @Test fun joinsTheBridgeNameToTheBridgeAndPassesBytesBothWays() {
        val port = relay().start()
        Socket(loopback, port).use { client ->
            client.soTimeout = 10_000
            client.getOutputStream().write("CONNECT localhost.cts.md:18443 HTTP/1.1\r\nHost: localhost.cts.md:18443\r\n\r\n".toByteArray())
            assertEquals("HTTP/1.1 200 Connection established", readHead(client.getInputStream()).substringBefore("\r\n"))
            val sent = ByteArray(300 * 1024) { (it * 31 % 251).toByte() }
            val writer = thread { client.getOutputStream().write(sent); client.getOutputStream().flush() }
            val received = readExactly(client.getInputStream(), 5 + sent.size)
            writer.join()
            assertEquals("echo:", String(received, 0, 5))
            assertArrayEquals(sent, received.copyOfRange(5, received.size))
        }
        assertEquals(1, echo.connections.get())
    }

    @Test fun theNameIsNotCaseSensitiveAndBytesSentWithTheRequestArrive() {
        val port = relay().start()
        Socket(loopback, port).use { client ->
            client.soTimeout = 10_000
            client.getOutputStream().write("CONNECT LocalHost.CTS.md:18443 HTTP/1.1\r\n\r\nearly".toByteArray())
            assertTrue(readHead(client.getInputStream()).startsWith("HTTP/1.1 200 "))
            assertEquals("echo:early", String(readExactly(client.getInputStream(), 10)))
        }
    }

    @Test fun itIsNotAProxyToAnywhereElse() {
        val port = relay().start()
        for (request in listOf(
            "CONNECT example.org:443 HTTP/1.1", "CONNECT localhost.cts.md:443 HTTP/1.1",
            "CONNECT 127.0.0.1:18443 HTTP/1.1", "CONNECT localhost.cts.md.example.org:18443 HTTP/1.1",
            "GET https://localhost.cts.md:18443/certificates HTTP/1.1", "CONNECT localhost.cts.md:18443 HTTP/2",
            "CONNECT localhost.cts.md:18443",
        )) {
            Socket(loopback, port).use { client ->
                client.soTimeout = 10_000
                client.getOutputStream().write("$request\r\n\r\n".toByteArray())
                assertEquals(request, "HTTP/1.1 403 Forbidden", readHead(client.getInputStream()).substringBefore("\r\n"))
            }
        }
        assertEquals(0, echo.connections.get())
    }

    @Test fun aRequestThatNeverEndsIsRefused() {
        val port = relay(headTimeoutMs = 300).start()
        Socket(loopback, port).use { client ->
            client.soTimeout = 10_000
            client.getOutputStream().write(ByteArray(9 * 1024) { 'a'.code.toByte() })
            assertEquals("HTTP/1.1 400 Bad Request", readHead(client.getInputStream()).substringBefore("\r\n"))
        }
        Socket(loopback, port).use { silent ->
            silent.soTimeout = 10_000
            silent.getOutputStream().write("CONNECT localhost.cts.md:18443".toByteArray())
            assertEquals("HTTP/1.1 400 Bad Request", readHead(silent.getInputStream()).substringBefore("\r\n"))
        }
        assertEquals(0, echo.connections.get())
    }

    @Test fun aBridgeThatIsOffIsReportedAsSuch() {
        val closed = ServerSocket(0, 1, loopback).use { it.localPort }
        val port = relay(target = closed).start()
        Socket(loopback, port).use { client ->
            client.soTimeout = 10_000
            client.getOutputStream().write("CONNECT localhost.cts.md:18443 HTTP/1.1\r\n\r\n".toByteArray())
            assertEquals("HTTP/1.1 502 Bad Gateway", readHead(client.getInputStream()).substringBefore("\r\n"))
        }
    }

    @Test fun startingTwiceKeepsThePortAndClosingFreesIt() {
        val relay = relay()
        assertEquals(-1, relay.localPort)
        val port = relay.start()
        assertEquals(port, relay.start())
        assertEquals(port, relay.localPort)
        relay.close()
        assertEquals(-1, relay.localPort)
        assertTrue(relay.start() > 0)
    }

    private fun readHead(input: InputStream): String {
        val head = StringBuilder()
        while (!head.endsWith("\r\n\r\n")) {
            val byte = input.read()
            if (byte < 0) break
            head.append(byte.toChar())
        }
        return head.toString()
    }

    private fun readExactly(input: InputStream, count: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(16 * 1024)
        while (out.size() < count) {
            val read = input.read(buffer, 0, minOf(buffer.size, count - out.size()))
            if (read < 0) break
            out.write(buffer, 0, read)
        }
        return out.toByteArray()
    }

    /** Stands in for the bridge: says "echo:" once, then returns every byte. */
    private class Echo : AutoCloseable {
        private val server = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        val port: Int get() = server.localPort
        val connections = AtomicInteger()

        init {
            thread(isDaemon = true) {
                while (!server.isClosed) {
                    val socket = runCatching { server.accept() }.getOrNull() ?: break
                    connections.incrementAndGet()
                    thread(isDaemon = true) {
                        socket.use {
                            runCatching {
                                val output = it.getOutputStream()
                                output.write("echo:".toByteArray()); output.flush()
                                val buffer = ByteArray(16 * 1024)
                                while (true) {
                                    val read = it.getInputStream().read(buffer)
                                    if (read < 0) break
                                    output.write(buffer, 0, read); output.flush()
                                }
                            }
                        }
                    }
                }
            }
        }

        override fun close() { runCatching { server.close() } }
    }
}
