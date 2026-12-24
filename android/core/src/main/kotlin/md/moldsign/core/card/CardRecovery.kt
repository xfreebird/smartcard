package md.moldsign.core

/**
 * When a card may be power-cycled to make it forget a state an earlier session left (spec/diagnostics.md §3,
 * X-06). Port of the Swift `CardRecovery`.
 */
object CardRecovery {
    /** One recovery per reader in this many milliseconds. */
    const val INTERVAL_MS = 30_000L

    private val last = HashMap<String, Long>()

    /** Tests move the clock (milliseconds). */
    internal var now: () -> Long = { System.nanoTime() / 1_000_000 }

    /**
     * Refusals that a power cycle clears. A wrong cryptogram (63xx) is not one: repeating it costs the key's
     * counter. A transport failure is not one either: the card may be gone.
     */
    fun appliesTo(error: Throwable): Boolean = error is CardError.CardStateStuck || error is CardError.SmOutOfSync

    /**
     * True when a recovery may start on [reader] now; the attempt is counted from this call. A power cycle
     * makes reader monitors read the card again: without the limit a card that stays refused would be
     * power-cycled without end.
     */
    @Synchronized
    internal fun begin(reader: String): Boolean {
        val time = now()
        val previous = last[reader]
        if (previous != null && time >= previous && time - previous < INTERVAL_MS) return false
        last[reader] = time
        return true
    }

    @Synchronized
    internal fun forget() = last.clear()
}
