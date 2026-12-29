package md.moldsign.app.infrastructure

import android.content.Context

/** Stable native support has its own preference; an owner's previous USB opt-out survives promotion. */
internal class NativeTokenPreferences(context: Context) {
    private val settings = context.getSharedPreferences("settings", Context.MODE_PRIVATE)

    init {
        if (!settings.contains(NATIVE_TOKENS)) {
            settings.edit().putBoolean(NATIVE_TOKENS, settings.getBoolean(LEGACY_TOKENS, true)).apply()
        }
    }

    var enabled: Boolean
        get() = settings.getBoolean(NATIVE_TOKENS, true)
        set(value) { settings.edit().putBoolean(NATIVE_TOKENS, value).apply() }

    private companion object {
        const val NATIVE_TOKENS = "nativeUsbTokensEnabled"
        const val LEGACY_TOKENS = "experimentalTokens"
    }
}
