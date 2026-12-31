package md.moldsign.app.infrastructure

import java.net.URI
import java.util.Locale

/**
 * When the in-app browser asks for a desktop page (AND-18). Pure rules; the web view side is [DesktopBrowserMode].
 *
 * MPass builds its list of sign-in methods on the server and leaves the identity card and the electronic signature
 * out for a phone's browser. A portal arrives there with a form POST, which the web view sends before the app can
 * say anything. So the list is shown as it came, then asked for once more as a desktop page: MPass keeps the
 * sign-in in its session and answers the same address to a plain GET (its own language links do that). After that
 * page the web view is itself again: MPass serves the card page to a phone's browser too, and the portal that is
 * returned to must see the browser it saw before.
 */
internal class DesktopLoginPolicy {
    sealed interface Step {
        /** Nothing to do. */
        data object None : Step
        /** Turn desktop mode on and replace the page with a GET of [url]. */
        data class RequestDesktop(val url: String) : Step
        /** Turn desktop mode off. */
        data object RestoreStock : Step
    }

    private enum class Phase { Stock, Requested, Loading }

    private var phase = Phase.Stock
    /** The sign-in service whose list was already asked for as a desktop page during this visit to it. */
    private var served: String? = null
    private var nativeTokenAvailable = false

    /** The main page started loading [url]. */
    fun started(@Suppress("UNUSED_PARAMETER") url: String) {
        if (phase == Phase.Requested) phase = Phase.Loading
    }

    /** The main page finished loading [url]. */
    fun finished(url: String): Step = when (phase) {
        // The page that was already there may report once more before the desktop page starts.
        Phase.Requested -> Step.None
        Phase.Loading -> {
            phase = Phase.Stock
            Step.RestoreStock
        }
        Phase.Stock -> {
            val service = methodList(url)
            if (service == null) {
                // Another page: coming back to the list later (the Back button) asks for the desktop page again.
                served = null
                Step.None
            } else if (served == service) {
                Step.None // once per visit: no loop if the web view loads the list again on its own
            } else {
                served = service
                phase = Phase.Requested
                Step.RequestDesktop(url)
            }
        }
    }

    /**
     * MPass omits the genuine electronic-signature option from mobile HTML. A newly selected native token on an
     * already rendered method list asks for that same list once more through the existing compatibility flow.
     * It never creates an authentication link or chooses a method for the person.
     */
    fun tokenAvailabilityChanged(url: String, available: Boolean): Step {
        val gained = available && !nativeTokenAvailable
        nativeTokenAvailable = available
        val service = methodList(url)
        if (!gained || phase != Phase.Stock || service == null || served != service) return Step.None
        served = null
        return finished(url)
    }

    /** The person went somewhere themselves (address, bookmark, reload, back): start over as the web view itself. */
    fun userNavigated(): Step {
        served = null
        if (phase == Phase.Stock) return Step.None
        phase = Phase.Stock
        return Step.RestoreStock
    }

    companion object {
        val hosts = setOf("mpass.gov.md", "testmpass.gov.md", "mpass.staging.egov.md")
        private val listPaths = setOf("/login", "/login/saml")

        /** The sign-in service's host when [url] is its list of sign-in methods, else null. */
        fun methodList(url: String): String? {
            val address = runCatching { URI(url) }.getOrNull() ?: return null
            if (!address.scheme.equals("https", ignoreCase = true) || address.rawUserInfo != null ||
                address.port !in listOf(-1, 443)) return null
            val host = address.host?.lowercase(Locale.ROOT) ?: return null
            val path = address.path.orEmpty().trimEnd('/')
            return host.takeIf { it in hosts && path in listPaths }
        }
    }
}
