package md.moldsign.app.application

import md.moldsign.core.BridgeNameCheck

/** How the app asks whether the phone's browser can find the bridge by its name (AND-17); tests replace it. */
object BridgeNameProbe {
    @Volatile var resolver: BridgeNameCheck.Resolver = BridgeNameCheck.systemResolver
}
