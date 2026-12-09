package io.github.venera.unified

import android.content.Context
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class KeepAliveBridge(
    private val context: Context,
    messenger: BinaryMessenger,
    private val isNotificationGranted: () -> Boolean,
    private val requestNotificationPermission: ((Boolean) -> Unit) -> Unit,
) {
    private val channel = MethodChannel(messenger, "venera/background_keepalive")

    private companion object {
        const val LOG_TAG = "BackgroundKeepAlive"
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val tag = call.argument<String>("tag")
                    if (tag.isNullOrEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    // Missing notification permission or background-start
                    // limits land here; Dart degrades silently.
                    val updated = runCatching {
                        BackgroundKeepAliveService.update(
                            context, tag, call.argument<String>("status").orEmpty(),
                        )
                    }.onFailure { Log.w(LOG_TAG, "update rejected: ${it.message}") }.isSuccess
                    result.success(updated)
                }
                "remove" -> {
                    val tag = call.argument<String>("tag")
                    if (!tag.isNullOrEmpty()) {
                        runCatching { BackgroundKeepAliveService.remove(context, tag) }
                            .onFailure { Log.w(LOG_TAG, "remove failed: ${it.message}") }
                    }
                    result.success(null)
                }
                "notificationGranted" -> result.success(isNotificationGranted())
                "notify" -> {
                    // Missing notification permission lands here; Dart degrades
                    // silently.
                    val notified = runCatching {
                        BackgroundKeepAliveService.notifyOnce(
                            context,
                            call.argument<String>("title").orEmpty(),
                            call.argument<String>("body").orEmpty(),
                        )
                    }.onFailure { Log.w(LOG_TAG, "notify rejected: ${it.message}") }.isSuccess
                    result.success(notified)
                }
                "requestNotification" -> {
                    if (isNotificationGranted()) {
                        result.success(true)
                    } else {
                        requestNotificationPermission { granted -> result.success(granted) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
    }
}
