package com.github.cyrilpeng.veneranext

import android.app.Activity
import android.app.Instrumentation
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.os.Bundle
import org.json.JSONObject
import java.io.File

/** Runs production inference on the three public Mountain Path fixtures only. */
class OcrProbe : Instrumentation() {
    override fun onCreate(arguments: Bundle?) {
        super.onCreate(arguments)
        start()
    }

    override fun onStart() {
        val report = Bundle()
        try {
            val dir = context.filesDir
            for (name in context.assets.list("samples")!!) {
                context.assets.open("samples/$name").use { input ->
                    File(dir, name).outputStream().use { input.copyTo(it) }
                }
            }
            // Repeat the strip so the last balloon is beyond several tile boundaries.
            val strip = BitmapFactory.decodeFile(File(dir, "0003.png").path)
            val long = Bitmap.createBitmap(strip.width, strip.height * 6, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(long)
            repeat(6) { canvas.drawBitmap(strip, 0f, (strip.height * it).toFloat(), null) }
            File(dir, "long.png").outputStream().use { long.compress(Bitmap.CompressFormat.PNG, 100, it) }
            long.recycle()
            strip.recycle()
            for (name in listOf("0001", "0002", "0003", "long")) {
                val page = OcrRunner.run(File(dir, "$name.png").path, dir.path)
                report.putString(name, JSONObject(page).toString())
            }
            report.putString("probe", "completed")
            finish(Activity.RESULT_OK, report)
        } catch (failure: Throwable) {
            report.putString("error", failure.stackTraceToString())
            finish(Activity.RESULT_CANCELED, report)
        }
    }
}
