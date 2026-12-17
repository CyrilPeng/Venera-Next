// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 VeneraNext contributors
package com.cyrilpeng.venera_saf

/** Short-lived name indexes only. Permissions and live document metadata are
 * checked by the caller; mutations must resolve their targets without an index.
 */
internal class SafDirectoryIndexCache<T>(
    private val nameOf: (T) -> String,
    private val nowMillis: () -> Long = { System.nanoTime() / 1_000_000 },
    private val ttlMillis: Long = 5_000,
    private val maxDirectories: Int = 32,
    private val maxEntries: Int = 16_384,
) {
    private data class Entry<T>(val created: Long, val names: Map<String, T>)
    private val entries = LinkedHashMap<String, Entry<T>>(16, 0.75f, true)
    private var count = 0
    private var generation = 0L

    init {
        require(ttlMillis > 0 && maxDirectories > 0 && maxEntries > 0)
    }

    @Synchronized fun ticket(): Long = generation

    @Synchronized fun find(key: String): Map<String, T>? {
        val entry = entries[key] ?: return null
        val age = nowMillis() - entry.created
        if (age < 0 || age >= ttlMillis) {
            entries.remove(key)
            count -= entry.names.size
            return null
        }
        return entry.names
    }

    @Synchronized fun remember(key: String, values: List<T>, ticket: Long) {
        // A query started before a write or grant change cannot repopulate the
        // cache afterwards, even if its provider response arrives late.
        if (ticket != generation) return
        val names = values.associateBy(nameOf)
        require(names.size == values.size) { "Ambiguous document display names" }
        entries.remove(key)?.let { count -= it.names.size }
        if (names.size > maxEntries) return
        while (entries.isNotEmpty() &&
            (entries.size >= maxDirectories || count + names.size > maxEntries)) {
            val oldest = entries.entries.iterator()
            count -= oldest.next().value.names.size
            oldest.remove()
        }
        entries[key] = Entry(nowMillis(), names)
        count += names.size
    }

    @Synchronized fun invalidate() {
        generation++
        entries.clear()
        count = 0
    }
}
