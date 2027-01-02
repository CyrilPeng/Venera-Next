package com.github.cyrilpeng.veneranext

import kotlin.math.abs
import kotlin.math.roundToInt

private val OcrLine.width get() = right - left
private val OcrLine.height get() = bottom - top
private val OcrLine.vertical get() = height >= width * 1.5
private val OcrLine.terminalGlyph get() = height >= width * .8 && height <= width * 1.3 &&
    text.singleOrNull()?.let { it in 'ぁ'..'ヿ' || it in '㐀'..'鿿' } == true
private val OcrLine.centerX get() = (left + right) / 2.0

/** Android-independent page geometry, with coordinates in the original image. */
internal class OcrLayout {
    data class Tile(val top: Int, val bottom: Int, val sample: Int)

    companion object {
        // Bound both the decoded bitmap and total work for oversized input.
        fun tiles(width: Int, height: Int): List<Tile> {
            require(width in 1..16384 && height in 1..131072 && width.toLong() * height <= 160_000_000L)
            var sample = 1
            while (width > 2048 * sample) sample *= 2
            // The detector caps its longest edge at 960. Avoid shrinking a
            // narrow strip's small glyphs just to fit an unnecessarily tall tile.
            val span = (width * 2 / sample).coerceIn(960, 2048) * sample
            val step = span - minOf(384 * sample, span / 5)
            return buildList {
                var top = 0
                while (true) {
                    val bottom = minOf(top + span, height)
                    add(Tile(top, bottom, sample))
                    if (bottom == height) break
                    top += step
                }
            }
        }
    }

    private val lines = mutableListOf<OcrLine>()

    fun append(tile: Tile, width: Int, decodedWidth: Int, decodedHeight: Int, detected: List<OcrLine>) {
        fun x(pixel: Int) = (pixel.coerceIn(0, decodedWidth) * width.toDouble() / decodedWidth).roundToInt()
        fun y(pixel: Int) = tile.top +
            (pixel.coerceIn(0, decodedHeight) * (tile.bottom - tile.top).toDouble() / decodedHeight).roundToInt()

        // Only compare with earlier tiles. Overlapping boxes in one detection
        // pass can be legitimate (e.g. furigana); never suppress those here.
        val previous = lines.indices.filter { lines[it].bottom > tile.top }.toMutableList()
        for (box in detected) {
            val line = box.copy(left = x(box.left), top = y(box.top), right = x(box.right), bottom = y(box.bottom))
            if (line.width <= 0 || line.height <= 0 || line.text.isBlank() || !line.score.isFinite()) continue
            val duplicate = previous.firstOrNull { sameRegion(lines[it], line) }
            if (duplicate == null) {
                check(lines.size < 2048) { "Exceeded OCR page limit" }
                lines.add(line)
            } else {
                previous.remove(duplicate)
                // A clipped fragment at the overlap can score better than the
                // full column. Prefer the full extent before using confidence.
                val old = lines[duplicate]
                if (line.height > old.height * 1.25 ||
                    (line.height >= old.height * .8 && line.score > old.score)
                ) lines[duplicate] = line
            }
        }
    }

    private fun sameRegion(a: OcrLine, b: OcrLine): Boolean {
        val across = minOf(a.right, b.right) - maxOf(a.left, b.left)
        val down = minOf(a.bottom, b.bottom) - maxOf(a.top, b.top)
        return across >= maxOf(a.width, b.width) * .65 && down >= minOf(a.height, b.height) * .7
    }

    // Use the desktop authoring tool's conservative right-to-left alignment
    // thresholds. Keep ambiguous neighbours separate instead of guessing.
    private fun aligned(right: OcrLine, left: OcrLine): Boolean {
        val pitch = (right.width + left.width) / 2.0
        val gap = right.left - left.right
        val overlap = minOf(right.bottom, left.bottom) - maxOf(right.top, left.top)
        // Only a tightly aligned final CJK glyph may finish a vertical chain.
        // A square glyph cannot initiate or extend a chain on its own.
        if (!left.vertical) {
            return minOf(right.width, left.width) >= .8 * maxOf(right.width, left.width) &&
                gap >= -.1 * pitch && gap <= .25 * pitch && abs(right.top - left.top) <= .3 * pitch &&
                overlap >= .9 * left.height
        }
        return minOf(right.width, left.width) >= .7 * maxOf(right.width, left.width) &&
            gap >= -.4 * pitch && gap <= .5 * pitch && abs(right.top - left.top) <= .5 * pitch &&
            overlap >= .8 * minOf(right.height, left.height)
    }

    fun dialogues(): List<OcrLine> {
        val columns = lines.indices.filter { lines[it].vertical }
        val candidates = columns + lines.indices.filter { lines[it].terminalGlyph }
        val next = mutableMapOf<Int, Int>()
        val incoming = IntArray(lines.size)
        for (i in columns) {
            val right = lines[i]
            var matches = 0
            var candidate = -1
            for (j in candidates) {
                val left = lines[j]
                if (right.centerX <= left.centerX || !aligned(right, left)) continue
                incoming[j]++
                candidate = j
                matches++
            }
            if (matches == 1) next[i] = candidate
        }
        next.entries.removeAll { incoming[it.value] != 1 }
        val following = next.values.toSet()
        val result = mutableListOf<OcrLine>()
        for (i in lines.indices) {
            if (i in following) continue
            if (i !in next) {
                result.add(lines[i])
                continue
            }
            val chain = generateSequence(i) { next[it] }.toList()
            val members = chain.map { lines[it] }
            val joined = OcrLine(
                members.joinToString("") { it.text }, members.minOf { it.score },
                members.minOf { it.left }, members.minOf { it.top },
                members.maxOf { it.right }, members.maxOf { it.bottom },
            )
            val selected = chain.toSet()
            val blocked = lines.indices.any { j ->
                val other = lines[j]
                j !in selected && other.top < joined.bottom && other.bottom > joined.top &&
                    other.left < members.first().centerX && other.right > members.last().centerX
            }
            if (blocked) result.addAll(members) else result.add(joined)
        }
        return result.sortedWith(compareBy<OcrLine> { it.top }.thenByDescending { it.right })
    }
}
