package com.hermesagent.hermes_android

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Target of the incoming-call notification's delete intent: the user swiped the
 * ringing notification away. Cancels the ring and tells Dart to dismiss the
 * incoming-call UI. The listening service itself keeps running.
 */
class VoiceCallDismissReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != VoiceCallNotifier.ACTION_DISMISS) return
        VoiceCallNotifier.cancelIncoming(context)
        VoiceCallPlugin.dispatchDismissed()
    }
}
