package com.github.cyrilpeng.veneranext

/** Pure checks shared by the Android bridge and JVM regressions. */
internal object ApplicationUpdatePackageChecks {
    fun rejection(
        installedPackage: String,
        incomingPackage: String,
        installedVersionCode: Long,
        incomingVersionCode: Long,
        expectedVersion: String,
        incomingVersion: String?,
        installedSigners: Set<String>,
        incomingSigners: Set<String>,
        incomingSignerHistory: Set<String>,
    ): String? {
        if (incomingPackage != installedPackage) return "package_mismatch"
        if (incomingVersion != expectedVersion) return "version_mismatch"
        if (incomingVersionCode < installedVersionCode) return "version_downgrade"
        if (installedSigners.isEmpty() || incomingSigners.isEmpty()) return "signature_mismatch"
        if (installedSigners.size > 1 || incomingSigners.size > 1) {
            if (installedSigners != incomingSigners) return "signature_mismatch"
        } else if (!incomingSignerHistory.containsAll(installedSigners)) {
            return "signature_mismatch"
        }
        return null
    }
}

/** Keep asynchronous package verification and permission results with their owner. */
internal class ApplicationUpdateRequestState {
    private data class Request(val owner: String, var verifying: Boolean = true, var cancelled: Boolean = false)
    private var request: Request? = null
    fun begin(owner: String): Boolean {
        if (request != null) return false
        request = Request(owner)
        return true
    }
    fun matches(owner: String): Boolean = request?.owner == owner
    fun isActive(owner: String): Boolean = matches(owner) && request?.cancelled == false
    fun isCancelled(owner: String): Boolean = matches(owner) && request?.cancelled == true
    fun verificationFinished(owner: String) {
        if (matches(owner)) request?.verifying = false
    }
    /** A running verifier must finish before its original result is retired. */
    fun cancel(owner: String): Boolean {
        if (!matches(owner)) return false
        request?.cancelled = true
        return request?.verifying == false
    }
    fun finish(owner: String) { if (matches(owner)) request = null }
    fun clear() { request = null }
}
