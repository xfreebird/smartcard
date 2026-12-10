package md.moldsign.app.phonesigner

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.ParcelUuid
import androidx.core.content.ContextCompat
import md.moldsign.core.phonesigner.PhoneSigner
import md.moldsign.core.phonesigner.PhoneSignerRecordLink
import java.util.UUID

/**
 * Phone side of the Bluetooth profile (spec/phone-signer.md §6): a GATT server with the phone-signer service
 * and an advertisement that carries the service only, never the device name. Nothing here decides who is
 * answered: [PhoneSignerGattLinks] turns writes into conversations and the handshake above authenticates them.
 */
@SuppressLint("MissingPermission") // Every entry point checks the permissions first (hasPermissions).
internal class AndroidPhoneSignerPeripheral(
    context: Context,
    private val availabilityChanged: (PhoneSignerAvailability) -> Unit,
    accepted: (PhoneSignerRecordLink) -> Unit,
) : PhoneSignerRadio {
    private val context = context.applicationContext
    private val manager = this.context.getSystemService(BluetoothManager::class.java)
    private val devices = HashMap<String, BluetoothDevice>()
    private val links = PhoneSignerGattLinks(::notify, accepted)
    private var server: BluetoothGattServer? = null
    private var toComputer: BluetoothGattCharacteristic? = null
    private var wanted = false
    private var listening = false

    private val adapterState = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            synchronized(this@AndroidPhoneSignerPeripheral) {
                if (!wanted) return
                withdraw()
                publish()
            }
        }
    }

    @Synchronized override fun start() {
        wanted = true
        if (!listening) {
            listening = true
            ContextCompat.registerReceiver(context, adapterState, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED),
                ContextCompat.RECEIVER_NOT_EXPORTED)
        }
        publish()
    }

    @Synchronized override fun stop() {
        wanted = false
        if (listening) {
            listening = false
            runCatching { context.unregisterReceiver(adapterState) }
        }
        withdraw()
    }

    @Synchronized override fun restart() {
        if (server == null) return
        withdraw()
        publish()
    }

    // MARK: Service

    private fun hasPermissions(): Boolean = PhoneSignerBluetoothAccess.granted(context)

    private fun publish() {
        if (!wanted || server != null) return
        val adapter = manager?.adapter
        val state = when {
            adapter == null || !context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE) ->
                PhoneSignerAvailability.Unsupported
            !hasPermissions() -> PhoneSignerAvailability.NeedsPermission
            !adapter.isEnabled -> PhoneSignerAvailability.Off
            else -> null
        }
        if (state != null) return availabilityChanged(state)
        try {
            val gatt = manager?.openGattServer(context, callback) ?: return availabilityChanged(PhoneSignerAvailability.Unsupported)
            val toPhone = BluetoothGattCharacteristic(TO_PHONE, BluetoothGattCharacteristic.PROPERTY_WRITE,
                BluetoothGattCharacteristic.PERMISSION_WRITE)
            val notifying = BluetoothGattCharacteristic(TO_COMPUTER, BluetoothGattCharacteristic.PROPERTY_NOTIFY, 0)
            notifying.addDescriptor(BluetoothGattDescriptor(CLIENT_CONFIGURATION,
                BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
            val service = BluetoothGattService(SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY)
            service.addCharacteristic(toPhone)
            service.addCharacteristic(notifying)
            server = gatt
            toComputer = notifying
            // Advertising starts once the service is in place (onServiceAdded).
            if (!gatt.addService(service)) unsupported()
        } catch (_: SecurityException) {
            withdraw()
            availabilityChanged(PhoneSignerAvailability.NeedsPermission)
        }
    }

    private fun advertise() {
        val advertiser = manager?.adapter?.bluetoothLeAdvertiser ?: return unsupported()
        val settings = AdvertiseSettings.Builder().setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM).setConnectable(true).setTimeout(0).build()
        // No device name in the advertisement: the service alone is enough for a paired computer.
        val data = AdvertiseData.Builder().setIncludeDeviceName(false).setIncludeTxPowerLevel(false)
            .addServiceUuid(ParcelUuid(SERVICE)).build()
        advertiser.startAdvertising(settings, data, advertising)
    }

    private fun unsupported() {
        withdraw()
        availabilityChanged(PhoneSignerAvailability.Unsupported)
    }

    private fun withdraw() {
        val gatt = server
        server = null
        toComputer = null
        runCatching { manager?.adapter?.bluetoothLeAdvertiser?.stopAdvertising(advertising) }
        runCatching { gatt?.clearServices(); gatt?.close() }
        devices.clear()
        links.closeAll()
    }

    private val advertising = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings) = availabilityChanged(PhoneSignerAvailability.Ready)

        override fun onStartFailure(errorCode: Int) {
            if (errorCode == ADVERTISE_FAILED_ALREADY_STARTED) return availabilityChanged(PhoneSignerAvailability.Ready)
            synchronized(this@AndroidPhoneSignerPeripheral) { unsupported() }
        }
    }

    // MARK: Records

    private fun notify(device: String, chunk: ByteArray): Boolean = synchronized(this) {
        val gatt = server ?: return false
        val characteristic = toComputer ?: return false
        val target = devices[device] ?: return false
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                gatt.notifyCharacteristicChanged(target, characteristic, false, chunk) == BluetoothStatusCodes.SUCCESS
            } else {
                @Suppress("DEPRECATION")
                characteristic.value = chunk
                @Suppress("DEPRECATION")
                gatt.notifyCharacteristicChanged(target, characteristic, false)
            }
        } catch (_: Exception) {
            // Permission withdrawn, or a value the stack does not accept: the conversation ends, the app goes on.
            false
        }
    }

    private val callback = object : BluetoothGattServerCallback() {
        override fun onServiceAdded(status: Int, service: BluetoothGattService) {
            synchronized(this@AndroidPhoneSignerPeripheral) {
                if (server == null) return
                if (status != BluetoothGatt.GATT_SUCCESS) return unsupported()
                try { advertise() } catch (_: SecurityException) {
                    withdraw()
                    availabilityChanged(PhoneSignerAvailability.NeedsPermission)
                }
            }
        }

        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                synchronized(this@AndroidPhoneSignerPeripheral) { devices[device.address] = device }
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                synchronized(this@AndroidPhoneSignerPeripheral) { devices.remove(device.address) }
                links.disconnected(device.address)
            }
        }

        override fun onMtuChanged(device: BluetoothDevice, mtu: Int) = links.mtuChanged(device.address, mtu)

        override fun onDescriptorReadRequest(device: BluetoothDevice, requestId: Int, offset: Int, descriptor: BluetoothGattDescriptor) {
            val value = if (links.isSubscribed(device.address)) BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            else BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
            respond(device, requestId, if (descriptor.uuid == CLIENT_CONFIGURATION) BluetoothGatt.GATT_SUCCESS
                else BluetoothGatt.GATT_REQUEST_NOT_SUPPORTED, offset, value)
        }

        override fun onDescriptorWriteRequest(device: BluetoothDevice, requestId: Int, descriptor: BluetoothGattDescriptor,
                                              preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray?) {
            val known = descriptor.uuid == CLIENT_CONFIGURATION && descriptor.characteristic?.uuid == TO_COMPUTER
            if (known) {
                synchronized(this@AndroidPhoneSignerPeripheral) { devices[device.address] = device }
                if (value?.firstOrNull()?.toInt()?.and(1) == 1) links.subscribed(device.address) else links.unsubscribed(device.address)
            }
            if (responseNeeded) {
                respond(device, requestId, if (known) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_REQUEST_NOT_SUPPORTED, offset, null)
            }
        }

        override fun onCharacteristicWriteRequest(device: BluetoothDevice, requestId: Int, characteristic: BluetoothGattCharacteristic,
                                                  preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray?) {
            val bytes = value ?: ByteArray(0)
            if (characteristic.uuid != TO_PHONE) {
                if (responseNeeded) respond(device, requestId, BluetoothGatt.GATT_REQUEST_NOT_SUPPORTED, offset, null)
                return
            }
            if (preparedWrite) {
                val status = if (links.prepared(device.address, offset, bytes)) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_INVALID_OFFSET
                if (responseNeeded) respond(device, requestId, status, offset, bytes)
                return
            }
            if (responseNeeded) respond(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, null)
            links.written(device.address, bytes)
        }

        override fun onExecuteWrite(device: BluetoothDevice, requestId: Int, execute: Boolean) {
            respond(device, requestId, BluetoothGatt.GATT_SUCCESS, 0, null)
            links.executed(device.address, execute)
        }

        override fun onNotificationSent(device: BluetoothDevice, status: Int) =
            links.notificationSent(device.address, status == BluetoothGatt.GATT_SUCCESS)

        private fun respond(device: BluetoothDevice, requestId: Int, status: Int, offset: Int, value: ByteArray?) {
            val gatt = synchronized(this@AndroidPhoneSignerPeripheral) { server } ?: return
            runCatching { gatt.sendResponse(device, requestId, status, offset, value) }
        }
    }

    companion object {
        private val SERVICE: UUID = UUID.fromString(PhoneSigner.BLUETOOTH_SERVICE)
        private val TO_PHONE: UUID = UUID.fromString(PhoneSigner.BLUETOOTH_TO_PHONE)
        private val TO_COMPUTER: UUID = UUID.fromString(PhoneSigner.BLUETOOTH_TO_COMPUTER)
        private val CLIENT_CONFIGURATION: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }
}
