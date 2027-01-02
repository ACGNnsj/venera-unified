package io.github.venera.unified

internal enum class VolumeKey { UP, DOWN }

/** Physical press state, independent of Android timing and key-repeat delivery. */
internal class VolumeKeyHandler(
    private val longPressTimeoutMillis: Long,
    private val scheduleLongPress: (Long, () -> Unit) -> Unit,
    private val cancelLongPress: () -> Unit,
    private val emit: (Int) -> Unit,
) {
    companion object {
        const val EVENT_UP = 1
        const val EVENT_DOWN = 2
        const val EVENT_BACK = 3
    }

    private var enabled = false
    private var longPressUpBack = false
    private val pressed = mutableSetOf<VolumeKey>()
    private val repeatable = mutableSetOf<VolumeKey>()
    private var pendingUp = false
    private var upDownTimeMillis = 0L
    private var upGeneration = 0L

    fun configure(enabled: Boolean, longPressUpBack: Boolean = false) {
        if (!enabled || this.longPressUpBack != longPressUpBack) {
            cancelPendingUp()
            repeatable.clear()
        }
        this.enabled = enabled
        this.longPressUpBack = longPressUpBack
        // Keep consuming held keys through cancel/relisten until their release.
    }

    fun onKeyDown(key: VolumeKey, repeatCount: Int, eventTimeMillis: Long): Boolean {
        // A repeat is actionable only if this listener saw the original down.
        // Held keys crossing focus or subscription changes stay inert.
        if (key in pressed) {
            handleRepeat(key, repeatCount)
            return true
        }
        if (!enabled) return false
        pressed.add(key)
        if (repeatCount == 0) handleInitialPress(key, eventTimeMillis)
        return true
    }

    private fun handleRepeat(key: VolumeKey, repeatCount: Int) {
        if (repeatCount > 0 && enabled && key in repeatable) {
            emit(eventFor(key))
        }
    }

    private fun handleInitialPress(key: VolumeKey, eventTimeMillis: Long) {
        if (key == VolumeKey.DOWN || !longPressUpBack) {
            repeatable.add(key)
            emit(eventFor(key))
        } else {
            armLongPressUp(eventTimeMillis)
        }
    }

    private fun armLongPressUp(eventTimeMillis: Long) {
        pendingUp = true
        upDownTimeMillis = eventTimeMillis
        val generation = ++upGeneration
        scheduleLongPress(longPressTimeoutMillis) {
            if (isPendingUpValid(generation)) {
                pendingUp = false
                emit(EVENT_BACK)
            }
        }
    }

    private fun isPendingUpValid(generation: Long): Boolean =
        enabled && longPressUpBack && pendingUp && VolumeKey.UP in pressed &&
            generation == upGeneration

    private fun eventFor(key: VolumeKey): Int =
        if (key == VolumeKey.UP) EVENT_UP else EVENT_DOWN

    fun onKeyUp(key: VolumeKey, eventTimeMillis: Long, canceled: Boolean): Boolean {
        if (!pressed.remove(key)) return false
        repeatable.remove(key)
        if (key == VolumeKey.UP) {
            val shouldEmit = enabled && longPressUpBack && pendingUp && !canceled
            val long = eventTimeMillis - upDownTimeMillis >= longPressTimeoutMillis
            cancelPendingUp()
            // A delayed main-thread timer must not turn a long hold into a short scroll.
            if (shouldEmit) emit(if (long) EVENT_BACK else EVENT_UP)
        }
        return true
    }

    fun cancelPresses() {
        cancelPendingUp()
        pressed.clear()
        repeatable.clear()
    }

    private fun cancelPendingUp() {
        pendingUp = false
        upGeneration++
        cancelLongPress()
    }
}
