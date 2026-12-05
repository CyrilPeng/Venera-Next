// SPDX-License-Identifier: GPL-3.0-or-later
package com.cyrilpeng.venera_saf

fun main() {
    var clock = 100L
    val cache = SafDirectoryIndexCache<String>(
        nameOf = { it }, nowMillis = { clock }, ttlMillis = 50,
        maxDirectories = 2, maxEntries = 3,
    )
    cache.remember("chapter", listOf("1.jpg", "2.jpg"), cache.ticket())
    check(cache.find("chapter")?.get("2.jpg") == "2.jpg")
    clock = 149
    check(cache.find("chapter") != null)
    clock = 150
    check(cache.find("chapter") == null)

    cache.remember("first", listOf("a"), cache.ticket())
    cache.remember("second", listOf("b"), cache.ticket())
    cache.find("first")
    cache.remember("third", listOf("c"), cache.ticket())
    check(cache.find("second") == null)
    check(cache.find("first") != null && cache.find("third") != null)
    cache.remember("large", listOf("d", "e", "f"), cache.ticket())
    check(cache.find("first") == null && cache.find("third") == null)
    check(cache.find("large")?.size == 3)
    cache.remember("oversized", listOf("a", "b", "c", "d"), cache.ticket())
    check(cache.find("oversized") == null && cache.find("large")?.size == 3)

    val pendingQuery = cache.ticket()
    cache.invalidate()
    cache.remember("late", listOf("old-name"), pendingQuery)
    check(cache.find("late") == null && cache.find("large") == null)
    cache.remember("fresh", listOf("new-name"), cache.ticket())
    check(cache.find("fresh")?.containsKey("new-name") == true)
    cache.remember("other-grant", listOf("new-name"), cache.ticket())
    check(cache.find("fresh") != null && cache.find("other-grant") != null)
    cache.invalidate()
    check(cache.find("fresh") == null && cache.find("other-grant") == null)

    var rejected = false
    try { cache.remember("ambiguous", listOf("same", "same"), cache.ticket()) }
    catch (_: IllegalArgumentException) { rejected = true }
    check(rejected && cache.find("ambiguous") == null)
    println("SAF directory index cache: expiry, bounds, LRU, mutation and late-query checks passed")
}
