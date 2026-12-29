package com.smsync

import android.bluetooth.le.ScanFilter
import android.companion.AssociationInfo
import android.companion.AssociationRequest
import android.companion.BluetoothLeDeviceFilter
import android.companion.CompanionDeviceManager
import android.content.Context
import android.content.IntentSender
import android.content.pm.PackageManager
import android.os.Build
import android.os.ParcelUuid
import android.util.Log
import androidx.annotation.ChecksSdkIntAtLeast
import androidx.annotation.RequiresApi

/**
 * Android 17 hides texts containing codes for three hours unless the app is associated with a
 * companion device. The association grants the Mac nothing: access still needs its paired credential.
 */
object CompanionAccess {
    /** Advertised by the Mac only while its user is allowing codes. Keep in step with the Mac app. */
    const val SERVICE_UUID = "7d3f0c52-5c1e-4a55-9d0b-5a4d53594e43"
    private const val TAG = "CompanionAccess"

    @ChecksSdkIntAtLeast(api = 37)
    private fun restrictedRelease() = Build.VERSION.SDK_INT >= 37

    /** Finding the Mac needs Bluetooth LE; without it the delay cannot be lifted. */
    fun canRequest(context: Context): Boolean = restrictedRelease() &&
        context.packageManager.hasSystemFeature(PackageManager.FEATURE_COMPANION_DEVICE_SETUP) &&
        context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)

    fun codesDelayed(context: Context): Boolean = restrictedRelease() && try {
        manager(context)?.myAssociations?.isEmpty() ?: true
    } catch (error: RuntimeException) {
        Log.w(TAG, "Could not read companion state", error)
        false // Unknown is not evidence of a problem worth interrupting the user for.
    }

    @RequiresApi(37)
    fun request(context: Context, onDialog: (IntentSender) -> Unit, onDone: (Boolean) -> Unit) {
        val filter = BluetoothLeDeviceFilter.Builder().setScanFilter(
            ScanFilter.Builder().setServiceUuid(ParcelUuid.fromString(SERVICE_UUID)).build()).build()
        val request = AssociationRequest.Builder().addDeviceFilter(filter).setSingleDevice(true).build()
        val service = manager(context) ?: return onDone(false)
        try {
            service.associate(request, context.mainExecutor, object : CompanionDeviceManager.Callback() {
                override fun onAssociationPending(intentSender: IntentSender) = onDialog(intentSender)
                override fun onAssociationCreated(associationInfo: AssociationInfo) = onDone(true)
                override fun onFailure(error: CharSequence?) = onDone(false)
            })
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not request companion access", error)
            onDone(false)
        }
    }

    /** Without a paired Mac there is no companion, so give the exemption back. */
    fun forget(context: Context) {
        if (!restrictedRelease()) return
        try {
            val service = manager(context) ?: return
            service.myAssociations.forEach { service.disassociate(it.id) }
        } catch (error: RuntimeException) { Log.w(TAG, "Could not remove companion access", error) }
    }

    private fun manager(context: Context) = context.getSystemService(CompanionDeviceManager::class.java)
}
