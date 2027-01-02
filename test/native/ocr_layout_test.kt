package com.github.cyrilpeng.veneranext

private fun group(vararg lines: OcrLine) = OcrLayout().apply {
    append(OcrLayout.tiles(1024, 1536).single(), 1024, 1024, 1536, lines.toList())
}.dialogues()

fun main() {
    val left = OcrLine("です", .82f, 50, 22, 70, 68)
    val right = OcrLine("山", .93f, 74, 20, 94, 65)
    val third = OcrLine("ここは", .91f, 96, 20, 116, 78)
    val joined = group(left, third, right).single()
    check(joined == OcrLine("ここは山です", .82f, 50, 20, 116, 78))
    val horizontal = OcrLine("note", .85f, 46, 30, 100, 42)
    check(group(left, right, horizontal).size == 3)
    check(group(left, right, left.copy(top = 23)).size == 3)
    check(group(left, right.copy(top = 49, bottom = 100)).size == 2)
    check(group(left, right.copy(left = 100, right = 120)).size == 2)

    val mountain = OcrLine("山の", .91f, 97, 35, 133, 97)
    val tail = OcrLine("下", .99f, 60, 44, 93, 80)
    check(group(tail, mountain).single() == OcrLine("山の下", .91f, 60, 35, 133, 97))
    check(group(tail.copy(text = "下へ"), mountain).size == 2)
    check(group(tail.copy(text = "A"), mountain).size == 2)
    check(group(tail.copy(top = 50, bottom = 86), mountain).size == 2)
    check(group(tail.copy(left = 54, right = 87), mountain).size == 2)
    check(group(tail.copy(left = 138, right = 171), mountain).size == 2)
    check(group(tail, tail.copy(left = 23, right = 56)).size == 2)
    check(group(tail, tail.copy(top = 43), mountain).size == 3)

    val strip = OcrLayout.tiles(192, 4608)
    check(strip.first().top == 0 && strip.last().bottom == 4608)
    check(strip.all { it.sample == 1 && it.bottom - it.top <= 960 })
    check(strip.zipWithNext().all { (a, b) -> b.top > a.top && a.bottom - b.top >= 160 })

    val tiles = OcrLayout.tiles(1024, 3500)
    val layout = OcrLayout()
    val complete = OcrLine("本文", .8f, 400, 1980, 440, 2130)
    val repeated = OcrLine("text", .72f, 20, 1700, 120, 1740)
    layout.append(tiles.first(), 1024, 1024, 2048, listOf(
        complete.copy(text = "本", score = .99f, bottom = 2048), repeated,
    ))
    val second = tiles[1]
    val offset = second.top
    layout.append(second, 1024, 1024, second.bottom - offset, listOf(
        complete.copy(top = complete.top - offset, bottom = complete.bottom - offset),
        repeated.copy(top = 1700 - offset, bottom = 1740 - offset, score = .91f),
        repeated.copy(top = 1780 - offset, bottom = 1820 - offset),
    ))
    check(layout.dialogues() == listOf(repeated.copy(score = .91f), repeated.copy(top = 1780, bottom = 1820), complete))

    val wide = OcrLayout.tiles(4097, 10_001)
    check(wide.size == 2 && wide.last().sample == 4)
    val scaled = OcrLayout()
    scaled.append(wide.last(), 4097, 1024, 836, listOf(OcrLine("ok", .85f, 0, 0, 1024, 836)))
    check(scaled.dialogues().single() == OcrLine("ok", .85f, 0, wide.last().top, 4097, 10_001))
    check(runCatching { OcrLayout.tiles(65536, 65536) }.isFailure)
    check(runCatching { OcrLayout.tiles(8192, 100_000) }.isFailure)
    check(runCatching { OcrLayout.tiles(0, 100) }.isFailure)
    check(OcrLayout.tiles(1000, 131072).last().bottom == 131072)
}
