package com.hermesagent.hermes_android

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native side of the Hermes realtime voice-call feature.
 *
 * Method channel `com.hermesagent.hermes_android/voice_call`:
 *  - getInitialIncoming() -> {from, message}? (one-shot, consumed)
 *  - startListening({baseUrl, token}) -> Boolean
 *  - stopListening() -> Boolean
 *  - callStarted() / dismissIncoming() -> Boolean
 *  - listening() -> Boolean
 *
 * Event channel `com.hermesagent.hermes_android/voice_call_events`:
 *  - {type: "incoming", from, message}
 *  - {type: "dismissed"} when the user swipes away the ringing notification
 *
 * The ringing listener itself lives in [VoiceCallRingingService]; this plugin
 * only owns the configuration, the Flutter channels, and the hand-off of an
 * incoming-call notification tap that launched MainActivity.
 */
class VoiceCallPlugin : FlutterPlugin, EventChannel.StreamHandler {
    private var context: Context? = null
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null

    @Volatile
    private var sink: EventChannel.EventSink? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).also { channel ->
            channel.setMethodCallHandler(::onMethodCall)
        }
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL).also { channel ->
            channel.setStreamHandler(this)
        }
        instance = this
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        if (instance === this) instance = null
        methodChannel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        methodChannel = null
        eventChannel = null
        sink = null
        context = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val appContext = context
        if (appContext == null) {
            result.error("detached", "Voice call plugin is not attached to an engine.", null)
            return
        }
        try {
            when (call.method) {
                "getInitialIncoming" -> result.success(takePendingIncoming())
                "startListening" -> result.success(startListening(appContext, call))
                "stopListening" -> result.success(stopListening(appContext))
                "callStarted" -> result.success(dismissRinging(appContext))
                "dismissIncoming" -> result.success(dismissRinging(appContext))
                "listening" -> result.success(
                    VoiceCallStore.isEnabled(appContext) && VoiceCallRingingService.isRunning,
                )
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("voice_call", e.message ?: e.javaClass.simpleName, null)
        }
    }

    private fun startListening(context: Context, call: MethodCall): Boolean {
        val baseUrl = (call.argument<Any?>("baseUrl") as? String)?.trim().orEmpty()
        val token = (call.argument<Any?>("token") as? String)?.trim().orEmpty()
        if (baseUrl.isEmpty() || baseUrl.length > MAX_URL_LENGTH) return false
        if (token.length > MAX_TOKEN_LENGTH) return false
        if (VoiceCallRingingService.webSocketUrl(baseUrl) == null) return false
        VoiceCallStore.saveConfig(context, baseUrl, token)
        val started = try {
            val intent = Intent(context, VoiceCallRingingService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
            true
        } catch (_: Exception) {
            // Android 12+ background-start limits or an OEM restriction: keep the
            // stored config but do not claim the listener is running.
            false
        }
        if (!started) VoiceCallStore.setEnabled(context, false)
        return started
    }

    private fun stopListening(context: Context): Boolean {
        try {
            context.stopService(Intent(context, VoiceCallRingingService::class.java))
            VoiceCallStore.setEnabled(context, false)
            VoiceCallNotifier.cancelIncoming(context)
            return true
        } catch (_: Exception) {
            return false
        }
    }

    private fun dismissRinging(context: Context): Boolean {
        try {
            VoiceCallNotifier.cancelIncoming(context)
            clearPendingIncoming()
            return true
        } catch (_: Exception) {
            return false
        }
    }

    private fun emit(payload: Map<String, Any>) {
        val target = sink ?: return
        if (Looper.myLooper() == Looper.getMainLooper()) {
            runCatching { target.success(payload) }
        } else {
            mainHandler.post { runCatching { target.success(payload) } }
        }
    }

    companion object {
        const val METHOD_CHANNEL = "com.hermesagent.hermes_android/voice_call"
        const val EVENT_CHANNEL = "com.hermesagent.hermes_android/voice_call_events"

        /** Notification intent extras that carry a pending incoming call into MainActivity. */
        const val EXTRA_INCOMING = "hermes_incoming_call"
        const val EXTRA_FROM = "hermes_incoming_from"
        const val EXTRA_MESSAGE = "hermes_incoming_message"

        private const val MAX_URL_LENGTH = 2048
        private const val MAX_TOKEN_LENGTH = 4096
        private const val MAX_FROM_LENGTH = 120
        private const val MAX_MESSAGE_LENGTH = 500
        private val WHITESPACE = Regex("[\\s\\p{Cntrl}]+")

        private val mainHandler = Handler(Looper.getMainLooper())

        @Volatile
        private var instance: VoiceCallPlugin? = null

        /** Cold-start incoming call waiting for Dart's getInitialIncoming. */
        private var pendingIncoming: Map<String, String>? = null

        @JvmStatic
        fun install(context: Context, flutterEngine: FlutterEngine): VoiceCallPlugin {
            val existing = flutterEngine.plugins.get(VoiceCallPlugin::class.java)
            if (existing is VoiceCallPlugin) return existing
            return VoiceCallPlugin().also { flutterEngine.plugins.add(it) }
        }

        /**
         * Consumes the extra keys of an incoming-call notification intent. Called
         * from MainActivity.onCreate and onNewIntent; the extras are removed from
         * the intent so a configuration-change recreation cannot re-trigger a ring.
         */
        @JvmStatic
        fun captureIncoming(context: Context, intent: Intent?) {
            if (intent == null) return
            val incoming = runCatching { intent.getBooleanExtra(EXTRA_INCOMING, false) }.getOrDefault(false)
            if (!incoming) return
            val rawFrom = runCatching { intent.getStringExtra(EXTRA_FROM) }.getOrNull().orEmpty()
            val rawMessage = runCatching { intent.getStringExtra(EXTRA_MESSAGE) }.getOrNull().orEmpty()
            intent.removeExtra(EXTRA_INCOMING)
            intent.removeExtra(EXTRA_FROM)
            intent.removeExtra(EXTRA_MESSAGE)
            deliverIncoming(clean(rawFrom, MAX_FROM_LENGTH), clean(rawMessage, MAX_MESSAGE_LENGTH))
        }

        /** Called by [VoiceCallRingingService] on the main thread when a frame rings. */
        @JvmStatic
        @Synchronized
        fun dispatchIncoming(from: String, message: String) {
            deliverIncoming(clean(from, MAX_FROM_LENGTH), clean(message, MAX_MESSAGE_LENGTH))
        }

        /** Called when the user swipes the ringing notification away. */
        @JvmStatic
        @Synchronized
        fun dispatchDismissed() {
            pendingIncoming = null
            val plugin = instance ?: return
            plugin.emit(mapOf("type" to "dismissed"))
        }

        @Synchronized
        private fun deliverIncoming(from: String, message: String) {
            val plugin = instance
            val target = plugin?.sink
            if (plugin != null && target != null) {
                plugin.emit(mapOf("type" to "incoming", "from" to from, "message" to message))
            } else {
                // Dart is not subscribed yet (cold start): hold the call for getInitialIncoming.
                pendingIncoming = mapOf("from" to from, "message" to message)
            }
        }

        @Synchronized
        private fun takePendingIncoming(): Map<String, String>? =
            pendingIncoming.also { pendingIncoming = null }

        @Synchronized
        private fun clearPendingIncoming() {
            pendingIncoming = null
        }

        private fun clean(raw: String, limit: Int): String =
            raw.replace(WHITESPACE, " ").trim().take(limit)
    }
}

/**
 * SharedPreferences("hermes_voice_call") holding the listener configuration.
 * `base_url` and `token` are kept when listening is stopped; only `enabled` toggles.
 */
internal object VoiceCallStore {
    private const val PREFS_NAME = "hermes_voice_call"
    const val KEY_BASE_URL = "base_url"
    const val KEY_TOKEN = "token"
    const val KEY_ENABLED = "enabled"

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun saveConfig(context: Context, baseUrl: String, token: String) {
        prefs(context).edit()
            .putString(KEY_BASE_URL, baseUrl)
            .putString(KEY_TOKEN, token)
            .putBoolean(KEY_ENABLED, true)
            .apply()
    }

    fun setEnabled(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_ENABLED, enabled).apply()
    }

    fun isEnabled(context: Context): Boolean =
        prefs(context).getBoolean(KEY_ENABLED, false)

    fun baseUrl(context: Context): String =
        prefs(context).getString(KEY_BASE_URL, "").orEmpty()

    fun token(context: Context): String =
        prefs(context).getString(KEY_TOKEN, "").orEmpty()
}
