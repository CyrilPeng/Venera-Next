package com.github.cyrilpeng.veneranext

data class OcrLine(
    val text: String,
    val score: Float,
    val left: Int,
    val top: Int,
    val right: Int,
    val bottom: Int,
)
