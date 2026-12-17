package md.moldsign.core

import java.net.InetAddress
import java.net.UnknownHostException

/**
 * Tells whether a browser on this device can find the bridge by its name.
 *
 * Portals call the bridge as `https://localhost.cts.md:18443`. Public DNS answers that name with 127.0.0.1,
 * but a router with DNS rebind protection (FRITZ!Box by default) drops answers that point to the device
 * itself. The bridge then runs, and a site opened in Chrome still lists no card. The in-app browser does not
 * depend on this ([BridgeNameRelay]). The Swift core has the same check (`BridgeNameCheck.swift`).
 */
object BridgeNameCheck {
    enum class Status {
        /** The name leads to this device: browsers reach the bridge. */
        REACHABLE,
        /** The network answers other names but not this one, or answers it with another device's address. */
        BLOCKED,
        /** No name resolves now (offline): nothing can be said about this network. */
        UNKNOWN,
    }

    /** A name every network that reaches the portals answers: tells "this name is dropped" from "offline". */
    const val CONTROL_HOST = "msign.gov.md"

    /** Addresses of a name, or null when the lookup fails. */
    fun interface Resolver { fun resolve(name: String): List<InetAddress>? }

    /** The system's resolver, as browsers without their own DNS see it. */
    val systemResolver = Resolver { name ->
        try { InetAddress.getAllByName(name).toList() } catch (_: UnknownHostException) { null } catch (_: SecurityException) { null }
    }

    /** Blocks for as long as the lookups take (seconds on a slow network): not for the main thread. */
    fun run(resolver: Resolver = systemResolver): Status =
        evaluate(resolver.resolve(BridgeNameRelay.HOST)) { resolver.resolve(CONTROL_HOST) }

    /** [control] is asked only when the bridge's name has no answer. */
    fun evaluate(bridge: List<InetAddress>?, control: () -> List<InetAddress>?): Status {
        if (!bridge.isNullOrEmpty()) return if (bridge.all { it.isLoopbackAddress }) Status.REACHABLE else Status.BLOCKED
        return if (control().isNullOrEmpty()) Status.UNKNOWN else Status.BLOCKED
    }
}
