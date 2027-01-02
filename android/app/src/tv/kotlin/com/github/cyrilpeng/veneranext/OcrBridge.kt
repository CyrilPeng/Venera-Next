package com.github.cyrilpeng.veneranext

import io.flutter.plugin.common.BinaryMessenger
import java.io.Closeable
import java.io.File

/** TV has no OCR entry point or native inference dependency. */
@Suppress("UNUSED_PARAMETER")
internal class OcrBridge(messenger: BinaryMessenger, noBackupDir: File) : Closeable {
    override fun close() = Unit
}
