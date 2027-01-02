package com.github.cyrilpeng.veneranext

import java.nio.FloatBuffer

fun main() {
    val mask = FloatBuffer.allocate(32 * 32)
    for (x in 0..3) for (y in 0..19) mask.put(y * 32 + x, .9f)
    for (x in 9..31) for (y in 27..31) mask.put(y * 32 + x, .8f)
    for (x in 14..20) for (y in 0..8) mask.put(y * 32 + x, .4f)
    val (column, row) = textRegions(mask, 32, 32, 64, 128).also { check(it.size == 2) }
    check(column.vertical && column.top == 0 && column.left == 0 && column.bottom in 81..100)
    check(!row.vertical && row.right == 64 && row.bottom == 128)

    val labels = listOf("", "日", "本", " ")
    fun decode(vararg tokens: Int, score: Float = .9f): OcrLine? {
        val values = FloatBuffer.allocate(tokens.size * labels.size)
        tokens.forEachIndexed { i, token -> values.put(i * labels.size + token, score) }
        return decodeText(values, labels, column)
    }
    check(decode(1, 1, 0, 1, 2, 2, 3, 1)?.text == "日日本 日")
    check(decode(0, 0, 3) == null)
    check(decode(1, 2, score = .32f) == null)

    val pair = IntArray(48 * 96) { -1 }
    for (y in 10..36) pair[y * 48 + 17] = 0
    check(!hasGlyphGap(pair))
    for (y in 58..86) pair[y * 48 + 23] = 0
    check(hasGlyphGap(pair))
    pair[48 * 48 + 20] = 0
    check(!hasGlyphGap(pair))

    val dense = FloatBuffer.allocate(80 * 80)
    for (y in 0 until 80) for (x in 0 until 80) {
        if (x % 5 < 3 && y % 5 < 3) dense.put(y * 80 + x, 1f)
    }
    check(runCatching { textRegions(dense, 80, 80, 80, 80) }.exceptionOrNull() is IllegalStateException)
}
