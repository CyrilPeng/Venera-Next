package com.github.cyrilpeng.veneranext

import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Rect
import android.os.Debug
import android.os.SystemClock
import java.io.File
import java.util.concurrent.CancellationException

/** Standalone entry for the Android device probe and the Flutter channel. */
object OcrRunner {
    @JvmStatic
    @JvmOverloads
    @Suppress("DEPRECATION") // The one-argument decoder factory requires API 31.
    fun run(path: String, modelDir: String, cancelled: () -> Boolean = { false }): Map<String, Any> {
        fun checkActive() {
            if (cancelled()) throw CancellationException()
        }
        checkActive()
        val start = SystemClock.elapsedRealtime()
        val file = File(path)
        require(file.isAbsolute && file.isFile && file.length() in 1..100L * 1024 * 1024)
        val models = File(modelDir)
        require(models.isAbsolute && models.isDirectory)
        var peakPssKb = Debug.getPss()
        fun sampleMemory() { peakPssKb = maxOf(peakPssKb, Debug.getPss()) }
        val decoder = requireNotNull(BitmapRegionDecoder.newInstance(path, false))
        try {
            val width = decoder.width
            val height = decoder.height
            val tiles = OcrLayout.tiles(width, height)
            val layout = OcrLayout()
            PpOcr(models).use { ocr ->
                sampleMemory()
                for (tile in tiles) {
                    checkActive()
                    val region = Rect(0, tile.top, width, tile.bottom)
                    val options = BitmapFactory.Options().apply { inSampleSize = tile.sample }
                    val bitmap = requireNotNull(decoder.decodeRegion(region, options))
                    try {
                        checkActive()
                        val lines = ocr.recognize(bitmap, cancelled)
                        sampleMemory()
                        checkActive()
                        layout.append(tile, width, bitmap.width, bitmap.height, lines)
                    } finally {
                        bitmap.recycle()
                    }
                }
            }
            checkActive()
            val lines = layout.dialogues().map { line ->
                mapOf(
                    "text" to line.text, "score" to line.score.toDouble(),
                    "left" to line.left, "top" to line.top, "right" to line.right, "bottom" to line.bottom,
                )
            }
            return mapOf(
                "width" to width, "height" to height, "tiles" to tiles.size,
                "elapsedMs" to SystemClock.elapsedRealtime() - start,
                "peakPssKb" to peakPssKb, "lines" to lines,
            )
        } finally {
            decoder.recycle()
        }
    }
}
