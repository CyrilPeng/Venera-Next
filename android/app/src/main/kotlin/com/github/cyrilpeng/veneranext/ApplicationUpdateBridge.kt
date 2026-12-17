package com.github.cyrilpeng.veneranext

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

internal class ApplicationUpdateBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
    private val requestInstallPermission: ((Boolean) -> Unit) -> Unit,
) {
    private val channel = MethodChannel(messenger, "venera/application_updates")
    private var closed = false
    private var pending: MethodChannel.Result? = null
    private val state = ApplicationUpdateRequestState()

    init {
        channel.setMethodCallHandler { call, result ->
            if (closed) {
                result.error("installation_cancelled", "The update bridge is closed", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "deviceInfo" -> result.success(mapOf("abis" to Build.SUPPORTED_ABIS.toList()))
                "cancelInstallation" -> {
                    val owner = call.argument<String>("owner")
                    if (owner != null && state.cancel(owner)) {
                        finishError(owner, "installation_cancelled", "The update was cancelled")
                    }
                    result.success(null)
                }
                "installPackage" -> {
                    val owner = call.argument<String>("owner")
                    val path = call.argument<String>("path")
                    val version = call.argument<String>("version")
                    if (owner.isNullOrBlank() || path.isNullOrBlank() || version.isNullOrBlank()) {
                        result.error("invalid_package", "An update path and version are required", null)
                    } else if (pending != null) {
                        result.error("installation_pending", "An installation is already pending", null)
                    } else {
                        state.begin(owner)
                        pending = result
                        Thread({
                            try {
                                val file = validatePackage(path, version)
                                activity.runOnUiThread {
                                    if (!closed && state.matches(owner)) {
                                        state.verificationFinished(owner)
                                        if (state.isActive(owner)) beginInstallation(owner, file)
                                        else finishError(owner, "installation_cancelled", "The update was cancelled")
                                    }
                                }
                            } catch (error: Exception) {
                                activity.runOnUiThread {
                                    if (!closed && state.matches(owner)) {
                                        state.verificationFinished(owner)
                                        finishError(owner,
                                            if (state.isCancelled(owner)) "installation_cancelled"
                                            else if (error is UpdatePackageException) error.code else "invalid_package",
                                            error.message,
                                        )
                                    }
                                }
                            }
                        }, "application-update-verify").start()
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun validatePackage(path: String, version: String): File {
        val file = File(path).canonicalFile
        val root = File(activity.cacheDir, "application_updates").canonicalFile
        if (file.parentFile != root || !file.isFile ||
            !file.name.startsWith("VeneraNext-") || !file.name.endsWith(".apk")) {
            throw UpdatePackageException("invalid_package", "The package is outside the update cache")
        }
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
            else PackageManager.GET_SIGNATURES
        val incoming = activity.packageManager.getPackageArchiveInfo(file.path, flags)
            ?: throw UpdatePackageException("invalid_package", "The APK could not be read")
        val installed = activity.packageManager.getPackageInfo(activity.packageName, flags)
        val installedSigners = signers(installed, history = false)
        val incomingSigners = signers(incoming, history = false)
        val rejection = ApplicationUpdatePackageChecks.rejection(
            installed.packageName, incoming.packageName,
            versionCode(installed), versionCode(incoming), version, incoming.versionName,
            installedSigners, incomingSigners, signers(incoming, history = true),
        )
        if (rejection != null) throw UpdatePackageException(rejection, "The APK cannot update this installation")
        return file
    }

    @Suppress("DEPRECATION")
    private fun versionCode(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo, history: Boolean): Set<String> {
        val signatures = if (Build.VERSION.SDK_INT >= 28) {
            val signing = info.signingInfo ?: return emptySet()
            if (history && !signing.hasMultipleSigners()) signing.signingCertificateHistory
                else signing.apkContentsSigners
        } else info.signatures
        return signatures?.map { signature ->
            MessageDigest.getInstance("SHA-256").digest(signature.toByteArray())
                .joinToString("") { byte -> "%02x".format(byte.toInt() and 0xff) }
        }?.toSet() ?: emptySet()
    }

    private fun beginInstallation(owner: String, file: File) {
        if (!state.isActive(owner)) return
        if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
            try {
                requestInstallPermission { granted ->
                    if (!closed && state.isActive(owner)) {
                        if (granted) openInstaller(owner, file)
                        else finishError(owner, "installation_permission_denied", "Installation permission was not granted")
                    }
                }
            } catch (error: Exception) {
                finishError(owner, "installer_unavailable", error.message)
            }
        } else openInstaller(owner, file)
    }

    private fun openInstaller(owner: String, file: File) {
        if (closed || !state.isActive(owner)) return
        try {
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.application_updates", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            activity.startActivity(intent)
            val result = pending
            pending = null
            state.finish(owner)
            result?.success(null)
        } catch (error: Exception) {
            finishError(owner, "installer_unavailable", error.message)
        }
    }

    private fun finishError(owner: String, code: String, message: String?) {
        if (!state.matches(owner)) return
        val result = pending
        pending = null
        state.finish(owner)
        result?.error(code, message, null)
    }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        val result = pending
        pending = null
        state.clear()
        result?.error("installation_cancelled", "The application update bridge was closed", null)
    }

    private class UpdatePackageException(val code: String, message: String) : Exception(message)
}
