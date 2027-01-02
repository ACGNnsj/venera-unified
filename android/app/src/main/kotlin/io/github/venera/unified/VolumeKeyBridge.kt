package io.github.venera.unified

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.ViewConfiguration
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Bridges Android physical volume key presses to the token-leased Flutter channel. */
internal class VolumeKeyBridge(
    private val canDispatch: () -> Boolean,
) {
    private companion object {
        const val CHANNEL = "venera/volume"
        const val METHOD_LISTEN = "listen"
        const val METHOD_CANCEL = "cancel"
    }

    private val subscriptions = VolumeKeySubscriptions()
    private val timer = Handler(Looper.getMainLooper())
    private var pendingLongPress: Runnable? = null
    private var channel: MethodChannel? = null

    private val handler = VolumeKeyHandler(
        longPressTimeoutMillis = ViewConfiguration.getLongPressTimeout().toLong(),
        scheduleLongPress = { delay, callback ->
            val task = Runnable { callback() }
            pendingLongPress = task
            timer.postDelayed(task, delay)
        },
        cancelLongPress = {
            pendingLongPress?.let { timer.removeCallbacks(it) }
            pendingLongPress = null
        },
        emit = { value ->
            val activeChannel = channel
            if (activeChannel != null && canDispatch()) {
                subscriptions.dispatch(value) { token, key ->
                    activeChannel.invokeMethod("event", mapOf("token" to token, "value" to key))
                }
            }
        },
    )

    fun install(messenger: BinaryMessenger) {
        clear()
        channel = MethodChannel(messenger, CHANNEL).also { ch ->
            ch.setMethodCallHandler { call, result ->
                if (call.method != METHOD_LISTEN && call.method != METHOD_CANCEL) {
                    result.notImplemented()
                } else {
                    val token = call.argument<String>("token")
                    if (token.isNullOrBlank()) {
                        result.error("invalid_token", "A volume subscription token is required", null)
                    } else {
                        if (call.method == METHOD_LISTEN) {
                            val longPressUpBack = call.argument<Boolean>("longPressUpBack") == true
                            subscriptions.listen(token, longPressUpBack)
                        } else {
                            subscriptions.cancel(token)
                        }
                        syncHandler()
                        result.success(null)
                    }
                }
            }
        }
    }

    fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        val key = toVolumeKey(keyCode) ?: return false
        if (!canDispatch()) return false
        return handler.onKeyDown(
            key,
            event?.repeatCount ?: 0,
            event?.eventTime ?: SystemClock.uptimeMillis(),
        )
    }

    fun onKeyUp(keyCode: Int, event: KeyEvent?): Boolean {
        val key = toVolumeKey(keyCode) ?: return false
        return handler.onKeyUp(
            key,
            event?.eventTime ?: SystemClock.uptimeMillis(),
            event?.isCanceled == true,
        )
    }

    fun cancelPresses() {
        handler.cancelPresses()
    }

    fun clear() {
        subscriptions.clear()
        handler.configure(false)
        handler.cancelPresses()
        channel?.setMethodCallHandler(null)
        channel = null
    }

    private fun syncHandler() {
        handler.configure(subscriptions.isActive, subscriptions.longPressUpBack)
    }

    private fun toVolumeKey(keyCode: Int): VolumeKey? = when (keyCode) {
        KeyEvent.KEYCODE_VOLUME_UP -> VolumeKey.UP
        KeyEvent.KEYCODE_VOLUME_DOWN -> VolumeKey.DOWN
        else -> null
    }
}
