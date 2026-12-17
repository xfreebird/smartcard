package md.moldsign.core

import java.net.InetAddress
import md.moldsign.core.BridgeNameCheck.Status
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class BridgeNameCheckTest {
    private fun addresses(vararg values: String) = values.map { InetAddress.getByName(it) }

    @Test fun aNameThatLeadsHereIsReachableAndTheControlIsNotAsked() {
        var asked = false
        assertEquals(Status.REACHABLE, BridgeNameCheck.evaluate(addresses("127.0.0.1")) { asked = true; null })
        assertFalse(asked)
        assertEquals(Status.REACHABLE, BridgeNameCheck.evaluate(addresses("127.0.0.1", "::1")) { null })
    }

    @Test fun aNameTheNetworkDropsIsBlockedOnlyWhenOtherNamesResolve() {
        assertEquals(Status.BLOCKED, BridgeNameCheck.evaluate(null) { addresses("185.108.181.18") })
        assertEquals(Status.BLOCKED, BridgeNameCheck.evaluate(emptyList()) { addresses("185.108.181.18") })
        assertEquals(Status.UNKNOWN, BridgeNameCheck.evaluate(null) { null })
        assertEquals(Status.UNKNOWN, BridgeNameCheck.evaluate(null) { emptyList() })
    }

    @Test fun aNameAnsweredWithAnotherDeviceIsBlocked() {
        assertEquals(Status.BLOCKED, BridgeNameCheck.evaluate(addresses("192.168.178.1")) { null })
        assertEquals(Status.BLOCKED, BridgeNameCheck.evaluate(addresses("127.0.0.1", "10.0.0.7")) { null })
    }

    @Test fun theRunAsksForTheBridgeNameThenTheControl() {
        val asked = mutableListOf<String>()
        val dropped = BridgeNameCheck.Resolver { name ->
            asked += name
            if (name == BridgeNameCheck.CONTROL_HOST) addresses("185.108.181.18") else null
        }
        assertEquals(Status.BLOCKED, BridgeNameCheck.run(dropped))
        assertEquals(listOf("localhost.cts.md", "msign.gov.md"), asked)
        asked.clear()
        assertEquals(Status.REACHABLE, BridgeNameCheck.run { name -> asked += name; addresses("127.0.0.1") })
        assertEquals(listOf("localhost.cts.md"), asked)
        assertEquals(Status.UNKNOWN, BridgeNameCheck.run { null })
    }

    @Test fun theSystemResolverKnowsThisDevicesOwnName() {
        assertEquals(Status.REACHABLE, BridgeNameCheck.evaluate(BridgeNameCheck.systemResolver.resolve("localhost")) { null })
    }
}
