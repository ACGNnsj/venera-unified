// SPDX-License-Identifier: GPL-3.0-or-later

import com.cyrilpeng.venera_saf.SafDirectoryIndexCache

private const val CHAPTER = "chapter"
private const val FIRST_IMAGE = "1.jpg"
private const val SECOND_IMAGE = "2.jpg"
private const val FIRST = "first"
private const val SECOND = "second"
private const val THIRD = "third"
private const val LARGE = "large"
private const val OVERSIZED = "oversized"
private const val LATE = "late"
private const val FRESH = "fresh"
private const val OTHER_GRANT = "other-grant"
private const val NEW_NAME = "new-name"
private const val A = "a"

fun main() {
    var clock = 100L
    val cache = SafDirectoryIndexCache<String>(
        nameOf = { it }, nowMillis = { clock }, ttlMillis = 50,
        maxDirectories = 2, maxEntries = 3,
    )
    cache.remember(CHAPTER, listOf(FIRST_IMAGE, SECOND_IMAGE), cache.ticket())
    check(cache.find(CHAPTER)?.get(SECOND_IMAGE) == SECOND_IMAGE)
    clock = 149
    check(cache.find(CHAPTER) != null)
    clock = 150
    check(cache.find(CHAPTER) == null)

    cache.remember(FIRST, listOf(A), cache.ticket())
    cache.remember(SECOND, listOf("b"), cache.ticket())
    cache.find(FIRST)
    cache.remember(THIRD, listOf("c"), cache.ticket())
    check(cache.find(SECOND) == null)
    check(cache.find(FIRST) != null && cache.find(THIRD) != null)
    cache.remember(LARGE, listOf("d", "e", "f"), cache.ticket())
    check(cache.find(FIRST) == null && cache.find(THIRD) == null)
    check(cache.find(LARGE)?.size == 3)
    cache.remember(OVERSIZED, listOf(A, "b", "c", "d"), cache.ticket())
    check(cache.find(OVERSIZED) == null && cache.find(LARGE)?.size == 3)

    val pendingQuery = cache.ticket()
    cache.invalidate()
    cache.remember(LATE, listOf("old-name"), pendingQuery)
    check(cache.find(LATE) == null && cache.find(LARGE) == null)
    cache.remember(FRESH, listOf(NEW_NAME), cache.ticket())
    check(cache.find(FRESH)?.containsKey(NEW_NAME) == true)
    cache.remember(OTHER_GRANT, listOf(NEW_NAME), cache.ticket())
    check(cache.find(FRESH) != null && cache.find(OTHER_GRANT) != null)
    cache.invalidate()
    check(cache.find(FRESH) == null && cache.find(OTHER_GRANT) == null)

    var rejected = false
    try { cache.remember("ambiguous", listOf("same", "same"), cache.ticket()) }
    catch (_: IllegalArgumentException) { rejected = true }
    check(rejected && cache.find("ambiguous") == null)
    println("SAF directory index cache: expiry, bounds, LRU, mutation and late-query checks passed")
}
