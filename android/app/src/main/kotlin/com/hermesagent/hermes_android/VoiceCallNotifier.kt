package com.hermesagent.hermes_android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat

/**
 * Notification channels and notifications for the Hermes voice-call listener:
 * a quiet ongoing foreground notification while listening, and a high-importance
 * ringing call notification with a full-screen intent.
 */
internal object VoiceCallNotifier {
    const val LISTENING_CHANNEL_ID = "hermes_voice_call"
    const val INCOMING_CHANNEL_ID = "hermes_incoming_call"
    const val LISTENING_NOTIFICATION_ID = 4710
    const val INCOMING_NOTIFICATION_ID = 4711
    const val ACTION_DISMISS = "com.hermesagent.hermes_android.action.VOICE_CALL_DISMISS"

    private const val REQUEST_CODE_INCOMING = 4712
    private const val REQUEST_CODE_DISMISS = 4713
    private const val REQUEST_CODE_LISTENING = 4714
    private const val MAX_FROM_LENGTH = 120
    private const val MAX_MESSAGE_LENGTH = 500
    private const val TAG = "VoiceCallNotifier"
    private val WHITESPACE = Regex("[\\s\\p{Cntrl}]+")

    private fun manager(context: Context): NotificationManager? =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = manager(context) ?: return
        if (nm.getNotificationChannel(LISTENING_CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(
                    LISTENING_CHANNEL_ID,
                    "Hermes voice calls",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Shown while Ares listens for incoming Hermes voice calls"
                    setShowBadge(false)
                },
            )
        }
        if (nm.getNotificationChannel(INCOMING_CHANNEL_ID) == null) {
            val ringtone = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            val audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            nm.createNotificationChannel(
                NotificationChannel(
                    INCOMING_CHANNEL_ID,
                    "Incoming Hermes calls",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "Rings and shows a full-screen alert for incoming Hermes voice calls"
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 400, 200, 400, 200, 600)
                    setSound(ringtone, audioAttributes)
                },
            )
        }
    }

    fun buildListeningNotification(context: Context): Notification {
        val launch = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            context,
            REQUEST_CODE_LISTENING,
            launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(context, LISTENING_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_mobile_push)
            .setContentTitle("Ares")
            .setContentText("Listening for Hermes voice calls")
            .setContentIntent(contentIntent)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .build()
    }

    fun postIncoming(context: Context, from: String, message: String) {
        ensureChannels(context)
        val cleanFrom = clean(from, MAX_FROM_LENGTH)
        val cleanMessage = clean(message, MAX_MESSAGE_LENGTH)
        val launch = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(VoiceCallPlugin.EXTRA_INCOMING, true)
            putExtra(VoiceCallPlugin.EXTRA_FROM, cleanFrom)
            putExtra(VoiceCallPlugin.EXTRA_MESSAGE, cleanMessage)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val contentIntent = PendingIntent.getActivity(context, REQUEST_CODE_INCOMING, launch, flags)
        val dismissIntent = Intent(context, VoiceCallDismissReceiver::class.java).setAction(ACTION_DISMISS)
        val deleteIntent = PendingIntent.getBroadcast(context, REQUEST_CODE_DISMISS, dismissIntent, flags)
        val title = if (cleanFrom.isEmpty()) "Incoming Hermes call" else "Hermes call · $cleanFrom"
        val body = cleanMessage.ifEmpty {
            if (cleanFrom.isEmpty()) "Tap to answer" else "From $cleanFrom — tap to answer"
        }
        val notification = NotificationCompat.Builder(context, INCOMING_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_mobile_push)
            .setContentTitle(title)
            .setContentText(body)
            .setTicker(title)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setFullScreenIntent(contentIntent, true)
            .setContentIntent(contentIntent)
            .setDeleteIntent(deleteIntent)
            .setAutoCancel(true)
            .setWhen(System.currentTimeMillis())
            .setShowWhen(true)
            .build()
        manager(context)?.notify(INCOMING_NOTIFICATION_ID, notification)
        // The full-screen intent only fires while USE_FULL_SCREEN_INTENT is held and the
        // screen is locked / the app is backgrounded. startActivity is a best-effort
        // fallback; the OS may silently refuse background activity starts, so catch.
        try {
            val alert = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(VoiceCallPlugin.EXTRA_INCOMING, true)
                putExtra(VoiceCallPlugin.EXTRA_FROM, cleanFrom)
                putExtra(VoiceCallPlugin.EXTRA_MESSAGE, cleanMessage)
            }
            context.startActivity(alert)
        } catch (e: Exception) {
            Log.w(TAG, "incoming call launch refused: ${e.javaClass.simpleName}")
        }
    }

    fun cancelIncoming(context: Context) {
        runCatching { manager(context)?.cancel(INCOMING_NOTIFICATION_ID) }
    }

    private fun clean(raw: String, limit: Int): String =
        raw.replace(WHITESPACE, " ").trim().take(limit)
}
