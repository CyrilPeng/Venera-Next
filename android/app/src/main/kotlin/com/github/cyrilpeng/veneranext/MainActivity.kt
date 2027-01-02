package com.github.cyrilpeng.veneranext

import android.Manifest
import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.Settings
import android.util.Log
import android.view.KeyEvent
import androidx.activity.result.ActivityResultCallback
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.documentfile.provider.DocumentFile
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import dev.flutter.packages.file_selector_android.FileUtils
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.GeneratedPluginRegistrant
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger

class MainActivity : FlutterFragmentActivity() {
    private val volumeSubscriptions = VolumeKeySubscriptions()
    private var volumeChannel: MethodChannel? = null
    private var ocrBridge: OcrBridge? = null
    private var downloadBridge: DownloadBridge? = null
    private var applicationUpdateBridge: ApplicationUpdateBridge? = null

    private val storageRequestCode = 0x10
    private var storagePermissionRequest: ((Boolean) -> Unit)? = null

    private val nextLocalRequestCode = AtomicInteger()

    private val sharedTexts = ArrayList<String>()

    private var textShareHandler: ((String) -> Unit)? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        if (intent?.action == Intent.ACTION_SEND) {
            if (intent.type == "text/plain") {
                val text = intent.getStringExtra(Intent.EXTRA_TEXT)
                if (text != null)
                    handleSharedText(text)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        setIntent(intent)
        super.onNewIntent(intent)
        if (intent.action == Intent.ACTION_SEND) {
            if (intent.type == "text/plain") {
                val text = intent.getStringExtra(Intent.EXTRA_TEXT)
                if (text != null)
                    handleSharedText(text)
            }
        }
    }

    private fun handleSharedText(text: String) {
        if (textShareHandler != null) {
            textShareHandler?.invoke(text)
        } else {
            sharedTexts.add(text)
        }
    }

    private fun <I, O> startContractForResult(
        contract: ActivityResultContract<I, O>,
        input: I,
        callback: ActivityResultCallback<O>
    ) {
        val key = "activity_rq_for_result#${nextLocalRequestCode.getAndIncrement()}"
        val registry = activityResultRegistry
        var launcher: ActivityResultLauncher<I>? = null
        val observer = object : LifecycleEventObserver {
            override fun onStateChanged(source: LifecycleOwner, event: Lifecycle.Event) {
                if (Lifecycle.Event.ON_DESTROY == event) {
                    launcher?.unregister()
                    lifecycle.removeObserver(this)
                }
            }
        }
        lifecycle.addObserver(observer)
        val newCallback = ActivityResultCallback<O> {
            launcher?.unregister()
            lifecycle.removeObserver(observer)
            callback.onActivityResult(it)
        }
        launcher = registry.register(key, contract, newCallback)
        launcher.launch(input)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        GeneratedPluginRegistrant.registerWith(flutterEngine)
        ocrBridge?.close()
        ocrBridge = OcrBridge(flutterEngine.dartExecutor.binaryMessenger, noBackupFilesDir)
        applicationUpdateBridge?.close()
        applicationUpdateBridge = ApplicationUpdateBridge(this, flutterEngine.dartExecutor.binaryMessenger) { callback ->
            val settings = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
            startContractForResult(ActivityResultContracts.StartActivityForResult(), settings) {
                callback(Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls())
            }
        }
        downloadBridge?.close()
        downloadBridge = DownloadBridge(
            this, flutterEngine.dartExecutor.binaryMessenger,
            isVisible = { lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) },
            requestNotifications = ::requestDownloadNotifications,
        )
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "venera/method_channel"
        ).setMethodCallHandler { call, res ->
            when (call.method) {
                "getProxy" -> res.success(getProxy())
                "setScreenOn" -> {
                    val set = call.argument<Boolean>("set") ?: false
                    if (set) {
                        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    res.success(null)
                }

                "getDirectoryPath" -> {
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                    startContractForResult(ActivityResultContracts.StartActivityForResult(), intent) { activityResult ->
                        if (activityResult.resultCode != Activity.RESULT_OK) {
                            res.success(null)
                            return@startContractForResult
                        }
                        val pickedDirectoryUri = activityResult.data?.data
                        if (pickedDirectoryUri == null)
                            res.success(null)
                        else
                            onPickedDirectory(pickedDirectoryUri, res)
                    }
                }

                else -> res.notImplemented()
            }
        }

        clearVolumeChannel()
        volumeChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "venera/volume").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method != "listen" && call.method != "cancel") {
                    result.notImplemented()
                } else {
                    val token = call.argument<String>("token")
                    if (token.isNullOrBlank()) {
                        result.error("invalid_token", "A volume subscription token is required", null)
                    } else {
                        if (call.method == "listen") volumeSubscriptions.listen(token)
                        else volumeSubscriptions.cancel(token)
                        result.success(null)
                    }
                }
            }
        }

        val storageChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "venera/storage")
        storageChannel.setMethodCallHandler { _, res ->
            requestStoragePermission { result ->
                res.success(result)
            }
        }

        val selectFileChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "venera/select_file")
        selectFileChannel.setMethodCallHandler { req, res ->
            when (req.method) {
                "selectFile" -> openFile(res, req.arguments<String>() ?: "*/*")
                "selectFiles" -> openFiles(res, req.arguments<String>() ?: "*/*")
                "prepareFile" -> prepareSelectedFile(res, req.arguments<String>()!!)
                "releaseFile" -> releaseSelectedFile(res, req.arguments<Map<String, String>>()!!)
                else -> res.notImplemented()
            }
        }

        val shareTextChannel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, "venera/text_share")
        shareTextChannel.setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    textShareHandler = {text ->
                        events.success(text)
                    }
                    if (sharedTexts.isNotEmpty()) {
                        for (text in sharedTexts) {
                            events.success(text)
                        }
                        sharedTexts.clear()
                    }
                }

                override fun onCancel(arguments: Any?) {
                    textShareHandler = null
                }
            })
    }

    private fun getProxy(): String {
        val host = System.getProperty("http.proxyHost")
        val port = System.getProperty("http.proxyPort")
        return if (host != null && port != null) {
            "$host:$port"
        } else {
            "No Proxy"
        }
    }

    private fun clearVolumeChannel() {
        volumeSubscriptions.clear()
        volumeChannel?.setMethodCallHandler(null)
        volumeChannel = null
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        applicationUpdateBridge?.close()
        applicationUpdateBridge = null
        downloadBridge?.close()
        downloadBridge = null
        ocrBridge?.close()
        ocrBridge = null
        clearVolumeChannel()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        applicationUpdateBridge?.close()
        applicationUpdateBridge = null
        downloadBridge?.close()
        downloadBridge = null
        ocrBridge?.close()
        ocrBridge = null
        clearVolumeChannel()
        super.onDestroy()
    }

    private fun requestDownloadNotifications() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        val preferences = getSharedPreferences("download_service", MODE_PRIVATE)
        if (preferences.getBoolean("notification_requested", false)) return
        preferences.edit().putBoolean("notification_requested", true).apply()
        startContractForResult(ActivityResultContracts.RequestPermission(), Manifest.permission.POST_NOTIFICATIONS) { _ -> }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        val value = when (keyCode) {
            KeyEvent.KEYCODE_VOLUME_UP -> 1
            KeyEvent.KEYCODE_VOLUME_DOWN -> 2
            else -> null
        }
        val channel = volumeChannel
        if (value != null && channel != null && lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
            if (volumeSubscriptions.dispatch(value) { token, key ->
                channel.invokeMethod("event", mapOf("token" to token, "value" to key))
            }) return true
        }
        return super.onKeyDown(keyCode, event)
    }

    /// Ensure that the directory is accessible by dart:io
    private fun onPickedDirectory(uri: Uri, result: MethodChannel.Result) {
        if (hasStoragePermission()) {
            var plain = uri.toString()
            if(plain.contains("%3A")) {
                plain = Uri.decode(plain)
            }
            val externalStoragePrefix = "content://com.android.externalstorage.documents/tree/primary:";
            if(plain.startsWith(externalStoragePrefix)) {
                val path = plain.substring(externalStoragePrefix.length)
                result.success(Environment.getExternalStorageDirectory().absolutePath + "/" + path)
            }
            // The uri cannot be parsed to plain path, use copy method
        }
        // dart:io cannot access the directory without permission.
        // so we need to copy the directory to cache directory
        val contentResolver = contentResolver
        var tmp = cacheDir
        var dirName = DocumentFile.fromTreeUri(this, uri)?.name
        tmp = File(tmp, dirName!!)
        if(tmp.exists()) {
            tmp.deleteRecursively()
        }
        tmp.mkdir()
        Thread {
            try {
                copyDirectory(contentResolver, uri, tmp)
                result.success(tmp.absolutePath)
            }
            catch (e: Exception) {
                result.error("copy error", e.message, null)
            }
        }.start()

    }

    private fun copyDirectory(resolver: ContentResolver, srcUri: Uri, destDir: File) {
        val src = DocumentFile.fromTreeUri(this, srcUri) ?: return
        for (file in src.listFiles()) {
            if (file.isDirectory) {
                val newDir = File(destDir, file.name!!)
                newDir.mkdir()
                copyDirectory(resolver, file.uri, newDir)
            } else {
                val newFile = File(destDir, file.name!!)
                resolver.openInputStream(file.uri)?.use { input ->
                    FileOutputStream(newFile).use { output ->
                        input.copyTo(output, bufferSize = DEFAULT_BUFFER_SIZE)
                        output.flush()
                    }
                }
            }
        }
    }

    private fun hasStoragePermission(): Boolean {
        return if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.READ_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED && ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.WRITE_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED
        } else {
            Environment.isExternalStorageManager()
        }
    }

    private fun requestStoragePermission(result: (Boolean) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            val readPermission = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.READ_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED

            val writePermission = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.WRITE_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED

            if (!readPermission || !writePermission) {
                storagePermissionRequest = result
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(
                        Manifest.permission.READ_EXTERNAL_STORAGE,
                        Manifest.permission.WRITE_EXTERNAL_STORAGE
                    ),
                    storageRequestCode
                )
            } else {
                result(true)
            }
        } else {
            if (!Environment.isExternalStorageManager()) {
                try {
                    val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION)
                    intent.addCategory("android.intent.category.DEFAULT")
                    intent.data = Uri.parse("package:$packageName")
                    startContractForResult(ActivityResultContracts.StartActivityForResult(), intent){ _ ->
                        result(Environment.isExternalStorageManager())
                    }
                } catch (e: Exception) {
                    result(false)
                }
            } else {
                result(true)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == storageRequestCode) {
            storagePermissionRequest?.invoke(grantResults.all {
                it == PackageManager.PERMISSION_GRANTED
            })
            storagePermissionRequest = null
        }
    }

    private fun openFiles(result: MethodChannel.Result, mimeType: String) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        startContractForResult(ActivityResultContracts.StartActivityForResult(), intent) { activityResult ->
            if (activityResult.resultCode != Activity.RESULT_OK) {
                result.success(emptyList<Any>())
                return@startContractForResult
            }
            val data = activityResult.data
            val clip = data?.clipData
            val uris = if (clip != null) {
                (0 until clip.itemCount).map { clip.getItemAt(it).uri }
            } else {
                listOfNotNull(data?.data)
            }
            try {
                result.success(uris.distinct().map { uri ->
                    val document = DocumentFile.fromSingleUri(this, uri)
                    mapOf("uri" to uri.toString(), "name" to (document?.name ?: "document.pdf"))
                })
            } catch (e: Exception) {
                result.error("selection_error", e.message, null)
            }
        }
    }

    private val selectedFileStorage by lazy { SelectedFileStorage(File(cacheDir, "selected_files")) }

    private fun prepareSelectedFile(result: MethodChannel.Result, source: String) {
        Thread {
            var copy: SelectedFileStorage.Copy? = null
            try {
                val uri = Uri.parse(source)
                if (hasStoragePermission()) {
                    val path = try { FileUtils.getPathFromUri(this, uri) } catch (_: Exception) { null }
                    if (path != null && File(path).isFile && File(path).canRead()) {
                        runOnUiThread { result.success(mapOf("path" to path, "temporary" to false)) }
                        return@Thread
                    }
                }
                val document = DocumentFile.fromSingleUri(this, uri)
                    ?: throw IllegalArgumentException("Cannot open selected document")
                val owned = selectedFileStorage.create(document.name ?: "document.pdf")
                copy = owned
                val input = contentResolver.openInputStream(uri)
                    ?: throw IllegalArgumentException("Cannot read selected document")
                input.use { sourceStream ->
                    FileOutputStream(owned.file).use { output -> sourceStream.copyTo(output) }
                }
                runOnUiThread { result.success(mapOf("path" to owned.file.absolutePath, "temporary" to true, "token" to owned.token)) }
            } catch (error: Exception) {
                var retained: Map<String, String>? = null
                if (error is SelectedFileStorage.CreationFailure) copy = error.copy
                copy?.let { owned ->
                    try {
                        selectedFileStorage.release(owned.file.absolutePath, owned.token)
                    } catch (cleanup: Exception) {
                        error.addSuppressed(cleanup)
                        retained = mapOf("path" to owned.file.absolutePath, "token" to owned.token, "cleanupError" to cleanup.toString())
                    }
                }
                val details = retained
                runOnUiThread { result.error("prepare_error", error.toString(), details) }
            }
        }.start()
    }

    private fun releaseSelectedFile(result: MethodChannel.Result, receipt: Map<String, String>) {
        Thread {
            try {
                selectedFileStorage.release(receipt.getValue("path"), receipt.getValue("token"))
                runOnUiThread { result.success(null) }
            } catch (error: Exception) {
                runOnUiThread { result.error("release_error", error.toString(), receipt) }
            }
        }.start()
    }

    private fun openFile(result: MethodChannel.Result, mimeType: String) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
        intent.addCategory(Intent.CATEGORY_OPENABLE)
        intent.type = mimeType
        startContractForResult(ActivityResultContracts.StartActivityForResult(), intent){ activityResult ->
            if (activityResult.resultCode != Activity.RESULT_OK) {
                result.success(null)
                return@startContractForResult
            }
            val uri = activityResult.data?.data
            if (uri == null) {
                result.success(null)
                return@startContractForResult
            }
            try {
                val document = DocumentFile.fromSingleUri(this, uri)
                    ?: throw IllegalArgumentException("Cannot open selected document")
                result.success(mapOf("uri" to uri.toString(), "name" to (document.name ?: "document")))
            } catch (error: Exception) {
                result.error("selection_error", error.message, null)
            }
        }
    }
}
