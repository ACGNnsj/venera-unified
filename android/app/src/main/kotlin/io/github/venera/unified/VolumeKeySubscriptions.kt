package io.github.venera.unified

/** Activity/engine-owned tokens. All calls run on the Android main thread. */
internal class VolumeKeySubscriptions {
    private val tokens = linkedMapOf<String, Boolean>()

    val isActive: Boolean
        get() = tokens.isNotEmpty()

    val longPressUpBack: Boolean
        get() = tokens.values.lastOrNull() == true

    fun listen(token: String, longPressUpBack: Boolean = false) {
        require(token.isNotBlank()) { "A volume subscription token is required" }
        // Duplicate listen must not steal ownership from a newer token.
        if (!tokens.containsKey(token)) {
            tokens[token] = longPressUpBack
        }
    }

    fun cancel(token: String) {
        tokens.remove(token)
    }

    fun dispatch(value: Int, send: (String, Int) -> Unit): Boolean {
        val token = tokens.keys.lastOrNull() ?: return false
        send(token, value)
        return true
    }

    fun clear() = tokens.clear()
}
