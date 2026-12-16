package md.moldsign.app.phonesigner

import android.content.Context
import android.os.Build
import android.provider.Settings

/** The name a computer shows for this phone: the one its owner gave it, else the model. */
object PhoneSignerDeviceName {
    fun of(context: Context): String {
        val given = runCatching { Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) }.getOrNull()
        return of(given, Build.MANUFACTURER, Build.MODEL)
    }

    internal fun of(given: String?, manufacturer: String?, model: String?): String {
        given?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
        val maker = manufacturer?.trim().orEmpty()
        val device = model?.trim().orEmpty()
        return when {
            device.isEmpty() -> maker.ifEmpty { "Android" }
            maker.isEmpty() || device.startsWith(maker, ignoreCase = true) -> device
            else -> "${maker.replaceFirstChar { it.uppercase() }} $device"
        }
    }
}
