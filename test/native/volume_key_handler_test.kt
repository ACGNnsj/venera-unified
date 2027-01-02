package io.github.venera.unified

private class Fixture {
    val events = mutableListOf<Int>()
    var scheduled: (() -> Unit)? = null
    val handler = VolumeKeyHandler(
        longPressTimeoutMillis = 500,
        scheduleLongPress = { delay, callback ->
            check(delay == 500L)
            scheduled = callback
        },
        cancelLongPress = { scheduled = null },
        emit = { events.add(it) },
    )
}

fun main() {
    // 1. Short Up is deferred until release when back is enabled.
    run {
        val f = Fixture()
        f.handler.configure(true, true)
        check(f.handler.onKeyDown(VolumeKey.UP, 0, 1000))
        val callback = requireNotNull(f.scheduled)
        check(f.events.isEmpty())
        check(f.handler.onKeyUp(VolumeKey.UP, 1100, false))
        callback()
        check(f.events == listOf(1))
        check(f.scheduled == null)
    }

    // 2. Long Up returns once across repeats and does not scroll on release.
    run {
        val f = Fixture()
        f.handler.configure(true, true)
        f.handler.onKeyDown(VolumeKey.UP, 0, 1000)
        val callback = requireNotNull(f.scheduled)
        callback()
        repeat(20) { check(f.handler.onKeyDown(VolumeKey.UP, it + 1, 1600L + it)) }
        callback()
        check(f.handler.onKeyUp(VolumeKey.UP, 2400, false))
        check(f.events == listOf(3))
        f.handler.onKeyDown(VolumeKey.UP, 0, 3000)
        f.handler.onKeyUp(VolumeKey.UP, 3100, false)
        check(f.events == listOf(3, 1))
    }

    // 3. A delayed timer still treats late release as long press.
    run {
        val f = Fixture()
        f.handler.configure(true, true)
        f.handler.onKeyDown(VolumeKey.UP, 0, 1000)
        val callback = requireNotNull(f.scheduled)
        f.handler.onKeyUp(VolumeKey.UP, 1600, false)
        callback()
        check(f.events == listOf(3))
    }

    // 4. Normal mode retains immediate and repeated Up and Down paging.
    run {
        val f = Fixture()
        f.handler.configure(true)
        f.handler.onKeyDown(VolumeKey.UP, 0, 1000)
        f.handler.onKeyDown(VolumeKey.UP, 10, 1800)
        f.handler.onKeyUp(VolumeKey.UP, 2000, false)
        f.handler.onKeyDown(VolumeKey.DOWN, 0, 2100)
        f.handler.onKeyDown(VolumeKey.DOWN, 5, 2900)
        f.handler.onKeyUp(VolumeKey.DOWN, 3100, false)
        check(f.events == listOf(1, 1, 2, 2))
        check(f.scheduled == null)
    }

    // 5. Back-enabled Down still pages immediately and repeats.
    run {
        val f = Fixture()
        f.handler.configure(true, true)
        f.handler.onKeyDown(VolumeKey.DOWN, 0, 1000)
        f.handler.onKeyDown(VolumeKey.DOWN, 2, 1800)
        f.handler.onKeyUp(VolumeKey.DOWN, 2000, false)
        check(f.events == listOf(2, 2))
        check(f.scheduled == null)
    }

    // 6. Cancel and relisten do not invent an action for a held key.
    run {
        val f = Fixture()
        f.handler.configure(true, true)
        f.handler.onKeyDown(VolumeKey.UP, 0, 1000)
        val callback = requireNotNull(f.scheduled)
        f.handler.configure(false)
        f.handler.configure(true, true)
        check(f.handler.onKeyDown(VolumeKey.UP, 5, 1800))
        check(f.handler.onKeyUp(VolumeKey.UP, 1900, false))
        callback()
        check(f.events.isEmpty())
    }

    // 7. Lost focus or background cancels pending and rejects stale timers.
    run {
        val f = Fixture()
        f.handler.configure(true, true)
        f.handler.onKeyDown(VolumeKey.UP, 0, 1000)
        val previous = requireNotNull(f.scheduled)
        f.handler.cancelPresses()
        check(!f.handler.onKeyUp(VolumeKey.UP, 1700, false))
        f.handler.onKeyDown(VolumeKey.UP, 0, 2000)
        previous()
        check(f.events.isEmpty())
        f.handler.onKeyUp(VolumeKey.UP, 2100, false)
        check(f.events == listOf(1))
    }

    // 8. Disabled and mid-hold activation leave no synthetic gesture.
    run {
        val f = Fixture()
        check(!f.handler.onKeyDown(VolumeKey.UP, 0, 1000))
        check(!f.handler.onKeyUp(VolumeKey.UP, 1100, false))
        f.handler.configure(true, true)
        check(f.handler.onKeyDown(VolumeKey.UP, 4, 2000))
        f.handler.onKeyUp(VolumeKey.UP, 2100, false)
        check(f.events.isEmpty())
        check(f.scheduled == null)
    }

    // 9. Lost focus blocks all orphan repeats until a new press.
    run {
        val f = Fixture()
        f.handler.configure(true)
        f.handler.onKeyDown(VolumeKey.DOWN, 0, 1000)
        f.handler.cancelPresses()
        f.handler.onKeyDown(VolumeKey.DOWN, 3, 1800)
        f.handler.onKeyDown(VolumeKey.DOWN, 4, 1900)
        f.handler.onKeyUp(VolumeKey.DOWN, 2000, false)
        check(f.events == listOf(2))
        f.handler.onKeyDown(VolumeKey.DOWN, 0, 2100)
        f.handler.onKeyDown(VolumeKey.DOWN, 1, 2600)
        check(f.events == listOf(2, 2, 2))
    }

    // 10. Relistening does not resume repeats from the old listener.
    run {
        val f = Fixture()
        f.handler.configure(true)
        f.handler.onKeyDown(VolumeKey.UP, 0, 1000)
        f.handler.configure(false)
        f.handler.configure(true)
        f.handler.onKeyDown(VolumeKey.UP, 1, 1600)
        f.handler.onKeyUp(VolumeKey.UP, 1800, false)
        check(f.events == listOf(1))
    }

    // 11. Canceled release does not emit either action.
    run {
        val f = Fixture()
        f.handler.configure(true, true)
        f.handler.onKeyDown(VolumeKey.UP, 0, 1000)
        f.handler.onKeyUp(VolumeKey.UP, 1800, true)
        check(f.events.isEmpty())
        check(f.scheduled == null)
    }

    println("Volume key handler: 11 scenarios passed")
}
