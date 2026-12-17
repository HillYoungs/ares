package com.hermesagent.hermes_android

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

/**
 * Restarts the incoming-call listener after a reboot when the user left call
 * alerts enabled. Android 12+ may refuse a background foreground-service start
 * (and Android 15 restricts some FGS types from BOOT_COMPLETED), so the start is
 * guarded; Dart's startListening on next launch is the fallback.
 */
class VoiceCallBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        if (!VoiceCallStore.isEnabled(context)) return
        if (VoiceCallStore.baseUrl(context).isBlank()) return
        try {
            val service = Intent(context, VoiceCallRingingService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(service)
            } else {
                context.startService(service)
            }
        } catch (e: Exception) {
            Log.w(TAG, "boot-time listener start refused: ${e.javaClass.simpleName}")
        }
    }

    companion object {
        private const val TAG = "VoiceCallBoot"
    }
}
