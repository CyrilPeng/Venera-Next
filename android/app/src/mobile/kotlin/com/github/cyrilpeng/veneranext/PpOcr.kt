package com.github.cyrilpeng.veneranext

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.graphics.Bitmap
import java.io.Closeable
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.CancellationException
import kotlin.math.ceil
import kotlin.math.roundToInt

/** One worker owns both sessions, reusing them across all tiles of the image. */
class PpOcr(modelDir: File) : Closeable {
    private val env = OrtEnvironment.getEnvironment()
    private val recFile = File(modelDir, "PP-OCRv6_rec_small.onnx")
    private val labels = readLabels(recFile)
    private val detector = session(File(modelDir, "PP-OCRv6_det_small.onnx"))
    private val recognizer = try {
        session(recFile)
    } catch (failure: Throwable) {
        detector.close()
        throw failure
    }

    private fun session(file: File) = OrtSession.SessionOptions().use { options ->
        options.setIntraOpNumThreads(2)
        options.setInterOpNumThreads(1)
        // Avoid retaining the largest tile's activation buffers across runs.
        options.setCPUArenaAllocator(false)
        options.setMemoryPatternOptimization(false)
        env.createSession(file.absolutePath, options)
    }

    fun recognize(bitmap: Bitmap, cancelled: () -> Boolean = { false }): List<OcrLine> {
        val boxes = detect(bitmap, cancelled)
        val result = readBoxes(bitmap, boxes, cancelled)
        // A frame mistaken for a single text line can swallow the whole page.
        // Retry once without the outer margins; never recurse or replace a good read.
        val box = boxes.singleOrNull() ?: return result
        if (box.width * box.height < .75f * bitmap.width * bitmap.height ||
            minOf(bitmap.width, bitmap.height) < 96 || (result.firstOrNull()?.score ?: 0f) >= .75f
        ) return result
        if (cancelled()) throw CancellationException()
        val dx = bitmap.width / 6
        val dy = bitmap.height / 6
        val center = Bitmap.createBitmap(bitmap, dx, dy, bitmap.width - 2 * dx, bitmap.height - 2 * dy)
        try {
            val candidates = detect(center, cancelled).filter {
                it.left > 0 && it.top > 0 && it.right < center.width && it.bottom < center.height
            }
            return readBoxes(center, candidates, cancelled).filter { it.score >= .8f }.map {
                it.copy(left = it.left + dx, top = it.top + dy, right = it.right + dx, bottom = it.bottom + dy)
            }.ifEmpty { result }
        } finally {
            center.recycle()
        }
    }

    private fun detect(bitmap: Bitmap, cancelled: () -> Boolean): List<PpOcrBox> {
        val ratio = minOf(1f, 960f / maxOf(bitmap.width, bitmap.height))
        fun aligned(side: Int) = maxOf(1, (side * ratio / 32).roundToInt()) * 32
        val width = aligned(bitmap.width)
        val height = aligned(bitmap.height)
        val mask = infer(detector, bitmap, width, height)
        if (cancelled()) throw CancellationException()
        return textRegions(mask, width, height, bitmap.width, bitmap.height)
    }

    private fun readBoxes(bitmap: Bitmap, boxes: List<PpOcrBox>, cancelled: () -> Boolean): List<OcrLine> {
        return boxes.mapNotNull { box ->
            if (cancelled()) throw CancellationException()
            val crop = Bitmap.createBitmap(bitmap, box.left, box.top, box.width, box.height)
            try {
                val aspect = if (box.vertical) box.height.toFloat() / box.width else box.width.toFloat() / box.height
                val contentWidth = ceil(48 * aspect).toInt().coerceIn(1, 960)
                val scores = infer(recognizer, crop, contentWidth, 48, maxOf(320, contentWidth), box.vertical)
                val initial = decodeText(scores, labels, box)
                if (!box.vertical || aspect > 2.5f || (initial?.score ?: 0f) >= .96f) return@mapNotNull initial
                // Short CJK columns can resemble different characters when rotated.
                // Read two upright glyphs as a row only if the midpoint is clear.
                if (cancelled()) throw CancellationException()
                val pair = Bitmap.createScaledBitmap(crop, 48, 96, true)
                try {
                    val pixels = IntArray(48 * 96)
                    pair.getPixels(pixels, 0, 48, 0, 0, 48, 96)
                    if (!hasGlyphGap(pixels)) return@mapNotNull initial
                    val upright = infer(recognizer, pair, 96, 48, 320, vertical = true, uprightPair = true)
                    val alternative = decodeText(upright, labels, box)
                    if (alternative != null && alternative.text.codePointCount(0, alternative.text.length) == 2 &&
                        alternative.score >= .85f && alternative.score > (initial?.score ?: 0f) + .03f
                    ) alternative else initial
                } finally {
                    if (pair !== crop) pair.recycle()
                }
            } finally {
                if (crop !== bitmap) crop.recycle()
            }
        }
    }

    private fun infer(
        session: OrtSession,
        bitmap: Bitmap,
        width: Int,
        height: Int,
        paddedWidth: Int = width,
        vertical: Boolean = false,
        uprightPair: Boolean = false,
    ): FloatBuffer {
        val plane = paddedWidth * height
        val buffer = ByteBuffer.allocateDirect(3 * plane * Float.SIZE_BYTES)
            .order(ByteOrder.nativeOrder()).asFloatBuffer()
        val scaled = if (vertical) Bitmap.createScaledBitmap(bitmap, height, width, true)
                     else Bitmap.createScaledBitmap(bitmap, width, height, true)
        try {
            val row = IntArray(scaled.width)
            for (y in 0 until scaled.height) {
                scaled.getPixels(row, 0, row.size, 0, y, row.size, 1)
                for (x in row.indices) {
                    // RapidOCR uses BGR, normalized to [-1,1]. Vertical strips are
                    // rotated counter-clockwise so the top character comes first.
                    val i = when {
                        uprightPair -> (y % height) * paddedWidth + x + (y / height) * height
                        vertical -> (height - 1 - x) * paddedWidth + y
                        else -> y * paddedWidth + x
                    }
                    val pixel = row[x]
                    buffer.put(i, (pixel and 255) / 127.5f - 1)
                    buffer.put(i + plane, (pixel ushr 8 and 255) / 127.5f - 1)
                    buffer.put(i + 2 * plane, (pixel ushr 16 and 255) / 127.5f - 1)
                }
            }
        } finally {
            if (scaled !== bitmap) scaled.recycle()
        }
        val shape = longArrayOf(1, 3, height.toLong(), paddedWidth.toLong())
        return OnnxTensor.createTensor(env, buffer, shape).use { tensor ->
            session.run(mapOf(session.inputNames.single() to tensor)).use { result ->
                (result[0] as OnnxTensor).floatBuffer
            }
        }
    }

    override fun close() {
        try {
            recognizer.close()
        } finally {
            detector.close()
        }
    }
}

// The pinned RapidOCR v3.10.0 Small model ends with the UTF-8 `character`
// metadata value. Read it directly: four-byte Unicode (emoji) is not JNI
// modified UTF-8 and can break NewStringUTF in ORT's metadata binding.
private fun readLabels(file: File): List<String> {
    val bytes = ByteArray(74946)
    RandomAccessFile(file, "r").use { input ->
        input.seek(input.length() - bytes.size)
        input.readFully(bytes)
    }
    val labels = bytes.toString(Charsets.UTF_8).split('\n')
    require(labels.size == 18708 && labels.first() == "!" && labels.last() == "\uD83D\uDEC5")
    return listOf("") + labels + " "
}
