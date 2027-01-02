package com.github.cyrilpeng.veneranext

import android.os.Handler
import android.os.Looper
import android.os.Process
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.Closeable
import java.io.File
import java.util.concurrent.CancellationException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

internal class OcrBridge(messenger: BinaryMessenger, noBackupDir: File) : Closeable {
    private val modelDir = File(noBackupDir, "ppocr-v6-small").absolutePath
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "venera/ocr")
    private var active: Job? = null

    private class Job(val result: MethodChannel.Result) {
        val cancelled = AtomicBoolean(false)
    }

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "modelDir" -> result.success(modelDir)
            "cancel" -> {
                active?.cancelled?.set(true)
                result.success(null)
            }
            "recognize" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank() || call.argument<String>("modelDir") != modelDir) {
                    result.error("invalid_arguments", "Invalid image or model path", null)
                    return
                }
                if (active != null) {
                    result.error("busy", "OCR is already running", null)
                    return
                }
                val job = Job(result)
                active = job
                worker.execute {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                    try {
                        val output = OcrRunner.run(path, modelDir, job.cancelled::get)
                        finish(job) { result.success(output) }
                    } catch (_: CancellationException) {
                        finish(job) { result.error("cancelled", null, null) }
                    } catch (_: OutOfMemoryError) {
                        finish(job) { result.error("out_of_memory", "Not enough memory for OCR", null) }
                    } catch (_: LinkageError) {
                        finish(job) { result.error("runtime_unavailable", "OCR runtime unavailable", null) }
                    } catch (error: Exception) {
                        finish(job) { result.error("ocr_failed", error.javaClass.simpleName, null) }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun finish(job: Job, complete: () -> Unit) {
        main.post {
            if (active !== job) return@post
            active = null
            if (job.cancelled.get()) job.result.error("cancelled", null, null) else complete()
        }
    }

    override fun close() {
        channel.setMethodCallHandler(null)
        active?.let {
            it.cancelled.set(true)
            it.result.error("cancelled", null, null)
        }
        active = null
        worker.shutdown()
    }
}
