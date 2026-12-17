package com.github.cyrilpeng.veneranext

private fun reject(
    incomingPackage: String = "com.github.cyrilpeng.veneranext",
    installedPackage: String = "com.github.cyrilpeng.veneranext",
    installedCode: Long = 255,
    incomingCode: Long = 256,
    incomingVersion: String? = "2.0.0",
    installedSigners: Set<String> = setOf("existing-key"),
    incomingSigners: Set<String> = setOf("existing-key"),
    history: Set<String> = incomingSigners,
): String? = ApplicationUpdatePackageChecks.rejection(
    installedPackage, incomingPackage, installedCode, incomingCode,
    "2.0.0", incomingVersion, installedSigners, incomingSigners, history,
)

fun main() {
    check(reject() == null)
    check(reject(installedCode = 256) == null) // A same-code reinstall is supported by Android.
    check(reject(installedCode = 257) == "version_downgrade")
    check(reject(incomingVersion = "1.18.6") == "version_mismatch")
    check(reject(incomingVersion = null) == "version_mismatch")
    check(reject(installedPackage = "com.github.cyrilpeng.veneranext.tv") == "package_mismatch")
    check(reject(incomingPackage = "com.github.cyrilpeng.veneranext.tv") == "package_mismatch")
    check(reject(incomingSigners = setOf("other-key")) == "signature_mismatch")
    check(reject(incomingSigners = emptySet()) == "signature_mismatch")
    check(reject(installedSigners = emptySet()) == "signature_mismatch")
    // Android's verified certificate rotation history can preserve identity.
    check(reject(incomingSigners = setOf("rotated-key"),
        history = setOf("existing-key", "rotated-key")) == null)
    check(reject(incomingSigners = setOf("rotated-key"), history = setOf("rotated-key")) == "signature_mismatch")
    check(reject(installedSigners = setOf("a", "b"), incomingSigners = setOf("a", "b")) == null)
    check(reject(installedSigners = setOf("a", "b"), incomingSigners = setOf("a")) == "signature_mismatch")
    check(reject(installedSigners = setOf("a"), incomingSigners = setOf("a", "b")) == "signature_mismatch")
    val state = ApplicationUpdateRequestState()
    check(state.begin("first"))
    check(!state.begin("second"))
    check(!state.cancel("first")) // Wait for the active verifier to drain.
    check(state.isCancelled("first"))
    check(!state.isActive("first"))
    state.verificationFinished("first")
    check(state.cancel("first"))
    state.finish("first")
    check(state.begin("second"))
    check(!state.cancel("first"))
    state.verificationFinished("first") // A retired verifier cannot change a new owner.
    check(state.isActive("second"))
    state.verificationFinished("second")
    check(state.cancel("second"))
    state.finish("second")
    check(!state.isActive("second"))
    state.clear()
    println("Application update package checks passed")
}
