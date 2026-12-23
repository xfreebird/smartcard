package md.moldsign.app.pin

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import androidx.core.content.ContextCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.job
import md.moldsign.core.IdentityDocument

/**
 * In-memory previews belong to one screen-unlock session. Leaving for a picker or another
 * app is not a lock. Screen-off ends the session even if Android delays showing its keyguard.
 */
internal class CardUnlockSession(context: Context, scope: CoroutineScope, onLock: () -> Unit) {
    private val unlocked = MutableStateFlow<Map<String, IdentityDocument>>(emptyMap())
    val documents = unlocked.asStateFlow()
    private val epoch = MutableStateFlow(0L)
    val generation = epoch.asStateFlow()

    init {
        val app = context.applicationContext
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action != Intent.ACTION_SCREEN_OFF) return
                lock()
                onLock()
            }
        }
        ContextCompat.registerReceiver(app, receiver, IntentFilter(Intent.ACTION_SCREEN_OFF),
            ContextCompat.RECEIVER_NOT_EXPORTED)
        scope.coroutineContext.job.invokeOnCompletion {
            app.unregisterReceiver(receiver)
            lock()
        }
    }

    /** A late result from a biometric prompt or disk read cannot reopen a locked session. */
    @Synchronized fun cache(id: String, document: IdentityDocument, started: Long): Boolean {
        if (started != epoch.value) return false
        unlocked.value = unlocked.value + (id to document)
        return true
    }

    @Synchronized fun forget(id: String) { unlocked.value = unlocked.value - id }

    @Synchronized fun lock() {
        epoch.value += 1
        unlocked.value = emptyMap()
    }
}
