package md.moldsign.app.phonesigner

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.ContextCompat
import md.moldsign.core.phonesigner.PhoneSignerRecordLink

/** Whether a computer can reach this phone over Bluetooth right now. */
enum class PhoneSignerAvailability {
    Unknown,
    Ready,

    /** Bluetooth is switched off. */
    Off,

    /** Android 12 and later: the owner has not allowed "Nearby devices" for this app. */
    NeedsPermission,

    /** No Bluetooth LE, or this phone cannot advertise. */
    Unsupported,
}

/**
 * What the owner allows as "Nearby devices" on Android 12 and later: advertising the service and answering the
 * computers that connect. The phone never scans, so it asks for no scan or location permission. Earlier
 * versions grant Bluetooth at install time.
 */
object PhoneSignerBluetoothAccess {
    val permissions: Array<String> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        arrayOf(Manifest.permission.BLUETOOTH_ADVERTISE, Manifest.permission.BLUETOOTH_CONNECT)
    } else emptyArray()

    fun granted(context: Context): Boolean =
        permissions.all { ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED }
}

/** The phone's radio: offers the phone-signer service while started. */
interface PhoneSignerRadio {
    fun start()

    /** Withdraws the service, which tells a connected computer at once that the phone is gone. */
    fun stop()

    /** Ends every conversation; computers reconnect and learn the phone's current state. */
    fun restart()
}

/** What a radio is created with: where it reports its state and each new conversation. */
typealias PhoneSignerRadioFactory =
    (availabilityChanged: (PhoneSignerAvailability) -> Unit, accepted: (PhoneSignerRecordLink) -> Unit) -> PhoneSignerRadio
