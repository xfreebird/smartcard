package md.moldsign.app.pin

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import androidx.core.content.ContextCompat
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import md.moldsign.core.IdentityDocument

/**
 * In-memory previews belong to one screen-unlock session. Leaving for a picker or another
 * app is not a lock. Screen-off ends the session even if Android delays showing its keyguard.
 */
internal class CardUnlockSession(context: Context, onLock: () -> Unit) : AutoCloseable {
    private val unlocked = MutableStateFlow<Map<String, IdentityDocument>>(emptyMap())
    val documents = unlocked.asStateFlow()
    private val epoch = MutableStateFlow(0L)
    val generation = epoch.asStateFlow()

    private val app = context.applicationContext
    private var closed = false
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != Intent.ACTION_SCREEN_OFF) return
            synchronized(this@CardUnlockSession) {
                if (closed) return
                lock()
            }
            onLock()
        }
    }

    init {
        ContextCompat.registerReceiver(app, receiver, IntentFilter(Intent.ACTION_SCREEN_OFF),
            ContextCompat.RECEIVER_NOT_EXPORTED)
    }

    /** Release the receiver when the owner clears, even if its child coroutines are still finishing. */
    @Synchronized override fun close() {
        if (closed) return
        closed = true
        lock()
        app.unregisterReceiver(receiver)
    }

    /** A late result from a biometric prompt or disk read cannot reopen a locked session. */
    @Synchronized fun cache(id: String, document: IdentityDocument, started: Long): Boolean {
        if (closed || started != epoch.value) return false
        unlocked.value = unlocked.value + (id to document)
        return true
    }

    @Synchronized fun forget(id: String) { unlocked.value = unlocked.value - id }

    private fun lock() {
        epoch.value += 1
        unlocked.value = emptyMap()
    }
}
