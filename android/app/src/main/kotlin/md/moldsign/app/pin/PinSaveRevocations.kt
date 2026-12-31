package md.moldsign.app.pin

/** In-memory save approvals cannot outlive deletion of their account, or deletion of the whole vault. */
internal class PinSaveRevocations {
    private var revision = 0L
    private var allRevokedAt = 0L
    private val accounts = mutableMapOf<String, Long>()

    @Synchronized fun authorize(): (String) -> Boolean {
        val approvedAt = revision
        return { account -> isCurrent(account, approvedAt) }
    }

    @Synchronized private fun isCurrent(account: String, approvedAt: Long): Boolean =
        allRevokedAt <= approvedAt && (accounts[account] ?: 0L) <= approvedAt

    @Synchronized fun revoke(account: String) {
        revision++
        accounts[account] = revision
    }

    @Synchronized fun revokeAll() {
        revision++
        allRevokedAt = revision
        accounts.clear()
    }
}
