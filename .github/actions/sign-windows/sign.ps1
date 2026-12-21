[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('app', 'installer')] [string]$Target,
    [Parameter(Mandatory)][ValidateSet('prepare', 'verify')] [string]$Phase
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $IsWindows -or $env:GITHUB_ACTIONS -ne 'true' -or $env:SIGNPATH_RUNNER -ne 'github-hosted' -or
    $env:GITHUB_REPOSITORY -ne 'CyrilPeng/Venera-Next') {
    throw 'Signing requires a GitHub-hosted Windows runner in the upstream repository.'
}
$release = Get-Content -Raw release.json | ConvertFrom-Json
$version = "$($release.version)+$($release.build)"
if ($version -cnotmatch '^\d+\.\d+\.\d+(?:-rc\.\d+)?\+\d+$') { throw 'Invalid Windows version' }
$test = $env:WINDOWS_SIGNING -eq 'test'
if ($test) {
    if ($env:GITHUB_EVENT_NAME -ne 'workflow_dispatch' -or $env:GITHUB_REF_TYPE -ne 'branch') {
        throw 'Test signing requires a manual branch build.'
    }
} elseif ($env:WINDOWS_SIGNING -ne 'release' -or $env:GITHUB_EVENT_NAME -ne 'push' -or
          $env:GITHUB_REF -cne "refs/tags/v$($release.version)" -or $release.version.Contains('-') -or
          $env:RELEASE_CERT_SHA256 -notmatch '^[A-Fa-f0-9]{64}$') {
    throw 'Stable release signing requires a matching version tag and SIGNPATH_RELEASE_CERT_SHA256.'
}
if ($Target -eq 'app') {
    $name = 'VeneraNext.exe'
    $source = "build/windows/x64/runner/Release/$name"
} else {
    # Keep the SignPath rule exact even as the published installer name changes.
    $name = 'VeneraNext-installer.exe'
    $source = "build/windows/VeneraNext-$($release.version)-windows-installer.exe"
}
$stage = "build/signpath/$Target"
function Assert-Metadata([string]$Path) {
    $info = (Get-Item -LiteralPath $Path).VersionInfo
    if ($info.ProductName.Trim() -cne 'VeneraNext' -or $info.ProductVersion.Trim() -cne $version -or
        $info.FileVersion.Trim() -cne $version) {
        throw "Unexpected $name metadata: $($info.ProductName) / $($info.ProductVersion) / $($info.FileVersion); expected $version"
    }
}
if ($Phase -eq 'prepare') {
    Assert-Metadata $source
    New-Item -ItemType Directory -Path "$stage/unsigned" | Out-Null
    Copy-Item -LiteralPath $source -Destination "$stage/unsigned/$name"
    "version=$version" >> $env:GITHUB_OUTPUT
    return
}

$signed = (Resolve-Path -LiteralPath "$stage/signed/$name").Path
Assert-Metadata $signed
$signature = Get-AuthenticodeSignature -LiteralPath $signed
$cert = $signature.SignerCertificate
if (-not $cert) { throw "Missing signing certificate: $name" }
$digest = $cert.GetCertHashString([Security.Cryptography.HashAlgorithmName]::SHA256)
# Test certificate 2026 is self-signed. Only the hosted test job may temporarily
# trust this specific public certificate, and only while WinVerifyTrust runs.
$testThumbprint = 'FE2242A17918D083F308D4CEB4D42F3D800B6F09'
if ($test) {
    if ($cert.Thumbprint -ne $testThumbprint) { throw 'Unexpected test certificate' }
    $store = [Security.Cryptography.X509Certificates.X509Store]::new('Root', 'CurrentUser')
    $store.Open('ReadWrite')
    try {
        if ($store.Certificates.Contains($cert)) { throw 'Test certificate was already trusted' }
        $store.Add($cert)
        try {
            $signature = Get-AuthenticodeSignature -LiteralPath $signed
        } finally {
            $store.Remove($cert)
        }
    } finally {
        $store.Dispose()
    }
} elseif ($digest -ne $env:RELEASE_CERT_SHA256 -or $cert.Thumbprint -eq $testThumbprint -or
          -not $signature.TimeStamperCertificate) {
    throw 'Expected the production certificate and a trusted timestamp.'
}
if ($signature.Status -ne 'Valid' -or $signature.SignatureType -ne 'Authenticode' -or
    $signature.SignerCertificate.Thumbprint -ne $cert.Thumbprint) {
    throw "Invalid embedded signature on $name : $($signature.StatusMessage)"
}
Copy-Item -LiteralPath $signed -Destination $source -Force
Write-Output "Verified $name ($version), certificate SHA-256: $digest"
"- [$name / $version]($env:REQUEST_URL) — $env:WINDOWS_SIGNING, SHA-256: $((Get-FileHash -LiteralPath $source).Hash)" >> $env:GITHUB_STEP_SUMMARY
