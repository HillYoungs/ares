package com.hermesagent.hermes_android

import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.json.JSONObject
import java.util.concurrent.TimeUnit

/**
 * Foreground listener for incoming Hermes voice calls.
 *
 * Holds an OkHttp WebSocket to `<bridge>/ws` while the user has call alerts
 * enabled. When a `{"type":"incoming_call","from":...,"message":...}` frame
 * arrives the service rings with a high-importance call notification plus a
 * full-screen intent, and forwards the call to Dart through [VoiceCallPlugin].
 * Stopped only by the Dart `stopListening` command (or boot-time config check);
 * a swipe of the task keeps it listening.
 */
class VoiceCallRingingService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var client: OkHttpClient? = null
    private var socket: WebSocket? = null
    private var wsUrl: String? = null
    private var authToken: String = ""
    private var active = false
    private var stopRequested = false
    private val reconnect = Runnable { connect() }

    private val listener = object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            Log.i(TAG, "voice call socket connected")
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            handleFrame(text)
        }

        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            runCatching { handleFrame(bytes.utf8()) }
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            // Complete the close handshake; onClosed() schedules the reconnect.
            runCatching { webSocket.close(CLOSE_NORMAL, null) }
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            socketGone(webSocket)
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            Log.w(TAG, "voice call socket failed: ${t.javaClass.simpleName}")
            socketGone(webSocket)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        VoiceCallNotifier.ensureChannels(this)
        startForegroundCompat()
        authToken = VoiceCallStore.token(this).trim()
        wsUrl = if (VoiceCallStore.isEnabled(this)) {
            webSocketUrl(VoiceCallStore.baseUrl(this))
        } else {
            null
        }
        if (wsUrl == null) {
            // Disabled or invalid config. The foreground notification was still posted
            // above so startForegroundService's 5-second contract is always honoured.
            stopRequested = true
            stopSelf()
            return
        }
        client = OkHttpClient.Builder()
            .pingInterval(PING_INTERVAL_SECONDS, TimeUnit.SECONDS)
            .connectTimeout(CONNECT_TIMEOUT_SECONDS, TimeUnit.SECONDS)
            .build()
        active = true
        isRunning = true
        connect()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!active || wsUrl == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (socket == null) connect()
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiping the task away must not silence call alerts: stay listening.
        Log.i(TAG, "task removed; keeping the call listener alive")
    }

    override fun onDestroy() {
        stopRequested = true
        active = false
        isRunning = false
        handler.removeCallbacksAndMessages(null)
        val open = socket
        socket = null
        runCatching { open?.cancel() }
        runCatching {
            client?.connectionPool?.evictAll()
            client?.dispatcher?.executorService?.shutdown()
        }
        client = null
        super.onDestroy()
    }

    private fun startForegroundCompat() {
        val notification = VoiceCallNotifier.buildListeningNotification(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                VoiceCallNotifier.LISTENING_NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(VoiceCallNotifier.LISTENING_NOTIFICATION_ID, notification)
        }
    }

    private fun connect() {
        if (stopRequested || !active || socket != null) return
        val url = wsUrl ?: return
        val http = client ?: return
        val request = Request.Builder()
            .url(url)
            .apply {
                if (authToken.isNotEmpty()) header("Authorization", "Bearer $authToken")
            }
            .build()
        val created = try {
            http.newWebSocket(request, listener)
        } catch (e: Exception) {
            Log.w(TAG, "voice call socket start failed: ${e.javaClass.simpleName}")
            null
        }
        if (created == null) {
            scheduleReconnect()
            return
        }
        socket = created
    }

    private fun socketGone(webSocket: WebSocket) {
        handler.post {
            if (socket === webSocket) socket = null
            scheduleReconnect()
        }
    }

    private fun scheduleReconnect() {
        if (stopRequested || !active) return
        handler.removeCallbacks(reconnect)
        handler.postDelayed(reconnect, RECONNECT_DELAY_MS)
    }

    private fun handleFrame(text: String) {
        if (text.isEmpty() || text.length > MAX_FRAME_CHARS) return
        if (!text.contains("incoming_call")) return
        val json = try {
            JSONObject(text)
        } catch (_: Exception) {
            return
        }
        if (json.optString("type") != "incoming_call") return
        val from = field(json, "from")
        val message = field(json, "message")
        handler.post {
            if (!active) return@post
            VoiceCallNotifier.postIncoming(this, from, message)
            VoiceCallPlugin.dispatchIncoming(from, message)
        }
    }

    private fun field(json: JSONObject, key: String): String {
        val value = try {
            json.opt(key)
        } catch (_: Exception) {
            null
        } ?: return ""
        val raw = when (value) {
            is String -> value
            is Number, is Boolean -> value.toString()
            else -> ""
        }
        return raw.replace(WHITESPACE, " ").trim()
    }

    companion object {
        private const val TAG = "VoiceCallRinging"
        private const val PING_INTERVAL_SECONDS = 25L
        private const val CONNECT_TIMEOUT_SECONDS = 10L
        private const val RECONNECT_DELAY_MS = 3_000L
        private const val CLOSE_NORMAL = 1000
        private const val MAX_FRAME_CHARS = 64 * 1024
        private val WHITESPACE = Regex("[\\s\\p{Cntrl}]+")

        @Volatile
        var isRunning: Boolean = false
            private set

        /**
         * Maps the bridge base URL (`https://host:port`, `http://host`, or with
         * an explicit ws/wss scheme) to its `/ws` event stream. Returns null for
         * anything that is not a usable host.
         */
        fun webSocketUrl(baseUrl: String): String? {
            val trimmed = baseUrl.trim().trimEnd('/')
            if (trimmed.isEmpty()) return null
            val raw = if (trimmed.contains("://")) trimmed else "https://$trimmed"
            val parsed = raw.toHttpUrlOrNull() ?: return null
            val scheme = when (parsed.scheme) {
                "http", "ws" -> "ws"
                "https", "wss" -> "wss"
                else -> return null
            }
            if (parsed.host.isBlank()) return null
            return parsed.newBuilder()
                .scheme(scheme)
                .encodedPath("/ws")
                .query(null)
                .fragment(null)
                .build()
                .toString()
        }
    }
}
