package io.github.venera.unified

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build

/**
 * Queries Android's historical process exit reasons (API 30+) for the main
 * app process so native crashes, ANRs, and OOM kills can be correlated on the
 * next launch.
 */
object ProcessExit {
    private const val MAX_TRACE_BYTES = 512 * 1024

    /** Null before Android 11, or when nothing is on record. */
    fun last(
        context: Context,
        withTrace: Boolean,
        expectedAt: Long? = null,
    ): Map<String, Any?>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val manager =
            context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
                ?: return null
        val info =
            cause(
                manager
                    .getHistoricalProcessExitReasons(context.packageName, 0, 8)
                    .filter { it.processName == context.packageName }
                    .sortedByDescending { it.timestamp },
                { it.pid },
            ) ?: return null
        if (expectedAt != null && info.timestamp != expectedAt) return null
        return mapOf(
            "kind" to kind(info.reason),
            "name" to name(info.reason),
            "reason" to info.reason,
            "description" to (info.description ?: ""),
            "at" to info.timestamp,
            "status" to info.status,
            "pssKb" to info.pss.takeIf { it > 0 },
            "rssKb" to info.rss.takeIf { it > 0 },
            "format" to
                if (info.reason == ApplicationExitInfo.REASON_CRASH_NATIVE) {
                    "tombstone"
                } else {
                    "text"
                },
            "trace" to if (withTrace) trace(info) else null,
        )
    }

    /**
     * Picks the earliest exit record for the most recent PID, since Android can
     * emit a follow-up cleanup record after a crash dialog is dismissed.
     */
    fun <T> cause(records: List<T>, pid: (T) -> Int): T? {
        val latest = records.firstOrNull() ?: return null
        return records.takeWhile { pid(it) == pid(latest) }.last()
    }

    private fun kind(reason: Int): String = when (reason) {
        ApplicationExitInfo.REASON_CRASH,
        ApplicationExitInfo.REASON_CRASH_NATIVE,
        ApplicationExitInfo.REASON_ANR,
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "crash"

        ApplicationExitInfo.REASON_EXIT_SELF,
        ApplicationExitInfo.REASON_USER_REQUESTED,
        ApplicationExitInfo.REASON_USER_STOPPED,
        ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "ended"

        else -> "other"
    }

    private fun name(reason: Int): String = when (reason) {
        ApplicationExitInfo.REASON_EXIT_SELF -> "EXIT_SELF"
        ApplicationExitInfo.REASON_SIGNALED -> "SIGNALED"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "LOW_MEMORY"
        ApplicationExitInfo.REASON_CRASH -> "CRASH"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "CRASH_NATIVE"
        ApplicationExitInfo.REASON_ANR -> "ANR"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "INITIALIZATION_FAILURE"
        ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "PERMISSION_CHANGE"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "EXCESSIVE_RESOURCE_USAGE"
        ApplicationExitInfo.REASON_USER_REQUESTED -> "USER_REQUESTED"
        ApplicationExitInfo.REASON_USER_STOPPED -> "USER_STOPPED"
        ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "DEPENDENCY_DIED"
        ApplicationExitInfo.REASON_OTHER -> "OTHER"
        else -> "UNKNOWN"
    }

    private fun trace(info: ApplicationExitInfo): ByteArray? = runCatching {
        info.traceInputStream?.use { stream ->
            val buffer = ByteArray(MAX_TRACE_BYTES)
            var total = 0
            while (total < buffer.size) {
                val read = stream.read(buffer, total, buffer.size - total)
                if (read < 0) break
                total += read
            }
            buffer.copyOf(total)
        }
    }.getOrNull()
}
