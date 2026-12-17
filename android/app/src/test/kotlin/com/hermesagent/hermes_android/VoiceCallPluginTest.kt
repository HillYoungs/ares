package com.hermesagent.hermes_android

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec
import java.nio.ByteBuffer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * Contract tests for the voice-call MethodChannel/EventChannel and the incoming
 * call notification. The ringing service's OkHttp socket is not exercised here:
 * Robolectric only records the startForegroundService intent, so the socket
 * connection itself needs a device/emulator check.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class VoiceCallPluginTest {
    private class Messenger : BinaryMessenger {
        val handlers = mutableMapOf<String, BinaryMessenger.BinaryMessageHandler>()
        val emitted = mutableListOf<Map<*, *>>()

        override fun send(channel: String, message: ByteBuffer?) {
            if (channel == VoiceCallPlugin.EVENT_CHANNEL && message != null) {
                val decoded = StandardMethodCodec.INSTANCE.decodeEnvelope(message.duplicate().apply { flip() })
                if (decoded is Map<*, *>) emitted.add(decoded)
            }
        }

        override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
            callback?.reply(null)
        }

        override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {
            if (handler == null) handlers.remove(channel) else handlers[channel] = handler
        }
    }

    private class Reply {
        var called = false
        var value: Any? = null
        var error: Throwable? = null
    }

    private val context: Context = RuntimeEnvironment.getApplication()
    private val messenger = Messenger()
    private val binding = FlutterPlugin.FlutterPluginBinding::class.java.constructors.single()
        .newInstance(context, null, messenger, null, null, null, null) as FlutterPlugin.FlutterPluginBinding
    private val plugin = VoiceCallPlugin().also { it.onAttachedToEngine(binding) }

    private fun call(
        method: String,
        args: Map<String, Any?> = emptyMap(),
        channel: String = VoiceCallPlugin.METHOD_CHANNEL,
    ): Reply {
        val reply = Reply()
        val codec = StandardMethodCodec.INSTANCE
        val message = codec.encodeMethodCall(MethodCall(method, args)).apply { flip() }
        messenger.handlers.getValue(channel).onMessage(message) { envelope ->
            reply.called = true
            try {
                reply.value = codec.decodeEnvelope(envelope!!.apply { flip() })
            } catch (error: Throwable) {
                reply.error = error
            }
        }
        return reply
    }

    private fun listenForEvents() {
        assertNull(call("listen", channel = VoiceCallPlugin.EVENT_CHANNEL).error)
    }

    private fun incomingIntent(from: String, message: String): Intent = Intent().apply {
        putExtra(VoiceCallPlugin.EXTRA_INCOMING, true)
        putExtra(VoiceCallPlugin.EXTRA_FROM, from)
        putExtra(VoiceCallPlugin.EXTRA_MESSAGE, message)
    }

    private fun manager(): NotificationManager = context.getSystemService(NotificationManager::class.java)

    private fun prefs() = context.getSharedPreferences("hermes_voice_call", Context.MODE_PRIVATE)

    @Before fun setUp() {
        prefs().edit().clear().commit()
        manager().cancelAll()
        // Clears any pending cold-start call left by another test.
        call("dismissIncoming")
        messenger.emitted.clear()
    }

    @After fun tearDown() {
        plugin.onDetachedFromEngine(binding)
    }

    @Test fun coldStartIncomingIsDeliveredOnceThroughGetInitialIncoming() {
        assertNull(call("getInitialIncoming").value)

        val intent = incomingIntent("Alice\n", "  Line1\tLine2 ")
        VoiceCallPlugin.captureIncoming(context, intent)
        assertFalse(intent.hasExtra(VoiceCallPlugin.EXTRA_INCOMING))
        assertFalse(intent.hasExtra(VoiceCallPlugin.EXTRA_FROM))
        assertFalse(intent.hasExtra(VoiceCallPlugin.EXTRA_MESSAGE))

        // Re-reading the same intent (activity recreation) must not ring again.
        VoiceCallPlugin.captureIncoming(context, intent)

        val first = call("getInitialIncoming").value as Map<*, *>
        assertEquals(setOf("from", "message"), first.keys)
        assertEquals("Alice", first["from"])
        assertEquals("Line1 Line2", first["message"])
        assertNull(call("getInitialIncoming").value)
    }

    @Test fun subscribedDartReceivesIncomingEventAndNoPendingColdCall() {
        listenForEvents()
        VoiceCallPlugin.captureIncoming(context, incomingIntent("Bob", "Call me"))
        shadowOf(Looper.getMainLooper()).idle()

        val event = messenger.emitted.single()
        assertEquals("incoming", event["type"])
        assertEquals("Bob", event["from"])
        assertEquals("Call me", event["message"])
        assertNull(call("getInitialIncoming").value)
    }

    @Test fun incomingNotificationRingsWithCallExtrasAndFullScreenIntent() {
        VoiceCallNotifier.postIncoming(context, "Dave", "Need\nhelp")
        val entry = manager().activeNotifications.single()
        assertEquals(VoiceCallNotifier.INCOMING_NOTIFICATION_ID, entry.id)
        val notification = entry.notification
        assertEquals(VoiceCallNotifier.INCOMING_CHANNEL_ID, notification.channelId)
        assertEquals(Notification.CATEGORY_CALL, notification.category)
        assertEquals("Hermes call · Dave", notification.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Need help", notification.extras.getString(Notification.EXTRA_TEXT))
        assertNotNull(notification.fullScreenIntent)
        assertNotNull(notification.contentIntent)
        assertNotNull(notification.deleteIntent)

        val saved = shadowOf(notification.contentIntent).savedIntent
        assertTrue(saved.getBooleanExtra(VoiceCallPlugin.EXTRA_INCOMING, false))
        assertEquals("Dave", saved.getStringExtra(VoiceCallPlugin.EXTRA_FROM))
        assertEquals("Need help", saved.getStringExtra(VoiceCallPlugin.EXTRA_MESSAGE))
        assertEquals(
            saved.getBooleanExtra(VoiceCallPlugin.EXTRA_INCOMING, false),
            shadowOf(notification.fullScreenIntent!!).savedIntent.getBooleanExtra(
                VoiceCallPlugin.EXTRA_INCOMING,
                false,
            ),
        )
        // The best-effort activity launch carries the same extras for warm onNewIntent.
        val started = shadowOf(RuntimeEnvironment.getApplication() as Application).nextStartedActivity
        assertNotNull(started)
        assertEquals("Dave", started.getStringExtra(VoiceCallPlugin.EXTRA_FROM))
    }

    @Test fun callStartedAndDismissIncomingCancelRingingNotification() {
        VoiceCallNotifier.postIncoming(context, "Eve", "")
        assertEquals(1, manager().activeNotifications.size)
        assertEquals(true, call("callStarted").value)
        assertTrue(manager().activeNotifications.isEmpty())
        VoiceCallNotifier.postIncoming(context, "Eve", "again")
        assertEquals(true, call("dismissIncoming").value)
        assertTrue(manager().activeNotifications.isEmpty())
    }

    @Test fun swipingRingingNotificationCancelsAndEmitsDismissed() {
        listenForEvents()
        VoiceCallNotifier.postIncoming(context, "Carol", "hi")
        assertEquals(1, manager().activeNotifications.size)

        val dismiss = Intent(context, VoiceCallDismissReceiver::class.java)
            .setAction(VoiceCallNotifier.ACTION_DISMISS)
        VoiceCallDismissReceiver().onReceive(context, dismiss)
        shadowOf(Looper.getMainLooper()).idle()

        assertTrue(manager().activeNotifications.isEmpty())
        val event = messenger.emitted.single()
        assertEquals(setOf("type"), event.keys)
        assertEquals("dismissed", event["type"])
        // The listening service is not affected by dismissing the ring.
        assertTrue(prefs().getBoolean(VoiceCallStore.KEY_ENABLED, false).not())
    }

    @Test fun startAndStopPersistConfigAndOnlyToggleEnabled() {
        val started = call(
            "startListening",
            mapOf("baseUrl" to "https://voice.example:9443", "token" to "tok"),
        )
        assertEquals(true, started.value)
        assertEquals("https://voice.example:9443", prefs().getString(VoiceCallStore.KEY_BASE_URL, null))
        assertEquals("tok", prefs().getString(VoiceCallStore.KEY_TOKEN, null))
        assertTrue(prefs().getBoolean(VoiceCallStore.KEY_ENABLED, false))
        // Robolectric only records startForegroundService; the service process is not
        // executing here, so the rough running flag stays false.
        assertFalse(VoiceCallRingingService.isRunning)
        assertEquals(false, call("listening").value)

        val stopped = call("stopListening")
        assertEquals(true, stopped.value)
        assertFalse(prefs().getBoolean(VoiceCallStore.KEY_ENABLED, true))
        assertEquals("https://voice.example:9443", prefs().getString(VoiceCallStore.KEY_BASE_URL, null))
        assertEquals("tok", prefs().getString(VoiceCallStore.KEY_TOKEN, null))

        val rejected = call("startListening", mapOf("baseUrl" to "ftp://voice.example", "token" to null))
        assertEquals(false, rejected.value)
        assertFalse(prefs().getBoolean(VoiceCallStore.KEY_ENABLED, true))
    }

    @Test fun webSocketUrlMapsBridgeBaseToEventStream() {
        assertEquals(
            "wss://voice.hillyoung.ccwu.cc:9443/ws",
            VoiceCallRingingService.webSocketUrl("https://voice.hillyoung.ccwu.cc:9443/"),
        )
        assertEquals(
            "wss://voice.hillyoung.ccwu.cc:9443/ws",
            VoiceCallRingingService.webSocketUrl("wss://voice.hillyoung.ccwu.cc:9443"),
        )
        assertEquals(
            "ws://10.0.0.5:8080/ws",
            VoiceCallRingingService.webSocketUrl("http://10.0.0.5:8080"),
        )
        assertEquals("wss://host/ws", VoiceCallRingingService.webSocketUrl("host"))
        assertEquals("wss://host/ws", VoiceCallRingingService.webSocketUrl("https://host/prefix?x=1"))
        assertNull(VoiceCallRingingService.webSocketUrl("ftp://host"))
        assertNull(VoiceCallRingingService.webSocketUrl(""))
        assertNull(VoiceCallRingingService.webSocketUrl("   "))
    }
}
