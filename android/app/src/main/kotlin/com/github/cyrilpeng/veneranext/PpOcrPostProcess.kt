package com.github.cyrilpeng.veneranext

import java.nio.FloatBuffer
import kotlin.math.ceil
import kotlin.math.floor

internal data class PpOcrBox(val left: Int, val top: Int, val right: Int, val bottom: Int) {
    val width get() = right - left
    val height get() = bottom - top
    val vertical get() = height >= 1.5f * width
}

/** Axis-aligned DB postprocessing for upright text rows and columns. */
internal fun textRegions(
    probabilities: FloatBuffer,
    width: Int,
    height: Int,
    originalWidth: Int,
    originalHeight: Int,
): List<PpOcrBox> {
    require(probabilities.remaining() == width * height)
    val boxes = mutableListOf<PpOcrBox>()
    // Reuse a single work queue, marking visited pixels in the detached ORT output.
    val queue = IntArray(width * height)
    for (start in queue.indices) {
        if (probabilities[start] <= 0.3f) continue
        var head = 0
        var tail = 1
        queue[0] = start
        var score = probabilities[start]
        probabilities.put(start, 0f)
        var left = start % width
        var right = left
        var top = start / width
        var bottom = top
        while (head < tail) {
            val index = queue[head++]
            val x = index % width
            val y = index / width
            left = minOf(left, x)
            right = maxOf(right, x)
            top = minOf(top, y)
            bottom = maxOf(bottom, y)
            for (ny in maxOf(0, y - 1)..minOf(height - 1, y + 1)) {
                for (nx in maxOf(0, x - 1)..minOf(width - 1, x + 1)) {
                    val next = ny * width + nx
                    val value = probabilities[next]
                    if (value > 0.3f) {
                        score += value
                        probabilities.put(next, 0f)
                        queue[tail++] = next
                    }
                }
            }
        }
        val w = right - left + 1
        val h = bottom - top + 1
        if (minOf(w, h) < 3 || score / tail < 0.5f) continue
        // Expand the shrunken DB mask by area * unclip_ratio / perimeter.
        val margin = 1.6f * tail / (2 * (w + h))
        check(boxes.size < 128) { "Exceeded OCR tile region limit" }
        boxes += PpOcrBox(
            floor((left - margin) * originalWidth / width).toInt().coerceAtLeast(0),
            floor((top - margin) * originalHeight / height).toInt().coerceAtLeast(0),
            ceil((right + 1 + margin) * originalWidth / width).toInt().coerceAtMost(originalWidth),
            ceil((bottom + 1 + margin) * originalHeight / height).toInt().coerceAtMost(originalHeight),
        )
    }
    return boxes
}

/** PP-OCR CTC: blank at index zero, then model dictionary, then a space. */
internal fun decodeText(
    scores: FloatBuffer,
    labels: List<String>,
    box: PpOcrBox,
): OcrLine? {
    require(scores.remaining() % labels.size == 0)
    val text = StringBuilder()
    var previous = 0
    var confidence = 0f
    var count = 0
    while (scores.hasRemaining()) {
        var best = 0
        var peak = scores.get()
        for (i in 1 until labels.size) {
            val value = scores.get()
            if (value > peak) {
                peak = value
                best = i
            }
        }
        if (best != 0 && best != previous) {
            text.append(labels[best])
            confidence += peak
            count++
        }
        previous = best
    }
    if (text.isBlank() || confidence / count < 0.5f) return null
    return OcrLine(text.toString().trim(), confidence / count, box.left, box.top, box.right, box.bottom)
}

/** The normalized 48x96 column must have two inked halves and a clear separator. */
internal fun hasGlyphGap(pixels: IntArray): Boolean {
    require(pixels.size == 48 * 96)
    var topInk = 0
    var bottomInk = 0
    for (y in 0 until 96) {
        var darkest = 255
        var lightest = 0
        for (x in 3 until 45) {
            val color = pixels[y * 48 + x]
            val luminance = ((color ushr 16 and 255) + 2 * (color ushr 8 and 255) + (color and 255)) / 4
            darkest = minOf(darkest, luminance)
            lightest = maxOf(lightest, luminance)
        }
        if (lightest - darkest >= 64) {
            if (y in 46..49) return false
            if (y < 46) topInk++ else bottomInk++
        }
    }
    return topInk >= 8 && bottomInk >= 8
}
