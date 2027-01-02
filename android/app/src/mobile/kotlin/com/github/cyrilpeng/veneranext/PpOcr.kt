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
        val ratio = minOf(1f, 960f / maxOf(bitmap.width, bitmap.height))
        fun aligned(side: Int) = maxOf(1, (side * ratio / 32).roundToInt()) * 32
        val width = aligned(bitmap.width)
        val height = aligned(bitmap.height)
        val mask = infer(detector, bitmap, width, height)
        if (cancelled()) throw CancellationException()
        val boxes = textRegions(mask, width, height, bitmap.width, bitmap.height)
        return boxes.mapNotNull { box ->
            if (cancelled()) throw CancellationException()
            val crop = Bitmap.createBitmap(bitmap, box.left, box.top, box.width, box.height)
            try {
                val aspect = if (box.vertical) box.height.toFloat() / box.width else box.width.toFloat() / box.height
                val contentWidth = ceil(48 * aspect).toInt().coerceIn(1, 960)
                val scores = infer(recognizer, crop, contentWidth, 48, maxOf(320, contentWidth), box.vertical)
                decodeText(scores, labels, box)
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
                    val i = if (vertical) (height - 1 - x) * paddedWidth + y else y * paddedWidth + x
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
