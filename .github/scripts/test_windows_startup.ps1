[CmdletBinding(DefaultParameterSetName = 'Application')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Application')]
    [string]$Application,
    [Parameter(Mandatory, ParameterSetName = 'Installer')]
    [string]$Installer,
    [Parameter(ParameterSetName = 'Installer')]
    [switch]$SubtitleTest,
    [Parameter(Mandatory, ParameterSetName = 'Installer')]
    [string]$ExpectedApp,
    [Parameter(Mandatory, ParameterSetName = 'Installer')]
    [string]$Portable,
    [Parameter(ParameterSetName = 'Installer')]
    [switch]$UpgradeFromUnsigned,
    [string]$OutputDirectory = 'build/windows/startup-smoke'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# This test installs and runs the real app. Never use a daily-use user profile.
if (-not $IsWindows -or $env:GITHUB_ACTIONS -ne 'true') {
    throw 'Full application startup tests require a disposable GitHub Actions Windows runner.'
}
if ($SubtitleTest -and $UpgradeFromUnsigned) {
    throw 'A subtitle test installation must not upgrade the stable application.'
}
$product = if ($SubtitleTest) { 'VeneraNextSubtitleTest' } else { 'VeneraNext' }
$displayName = if ($SubtitleTest) { 'VeneraNext Subtitle Test' } else { 'VeneraNext' }
$stableAppId = '{C6B7E69A-0FD6-4F2A-AC64-7D1AE8A40FB8}'
$testAppId = '{4DCF1A23-5B6E-45BC-9377-89A0CA28D694}'
$exeName = "$product.exe"
$relativeProfile = "com.github.cyrilpeng\$product"
function Find-Installations([string]$AppId) {
    foreach ($hive in 'HKLM:', 'HKCU:') {
        foreach ($subkey in 'SOFTWARE', 'SOFTWARE\WOW6432Node') {
            $key = "$hive\$subkey\Microsoft\Windows\CurrentVersion\Uninstall\${AppId}_is1"
            if (Test-Path -LiteralPath $key) { Get-ItemProperty -LiteralPath $key }
        }
    }
}
if (@(Get-Process -Name @('VeneraNext', $product) -ErrorAction SilentlyContinue).Count -ne 0) {
    throw 'VeneraNext is already running. Refusing to touch existing processes.'
}
if (@(Find-Installations $stableAppId).Count -or @(Find-Installations $testAppId).Count) {
    throw 'An existing VeneraNext installation was found. Use a fresh runner.'
}
if (Test-Path -LiteralPath 'C:\Program Files (x86)\Venera') {
    throw 'A legacy Venera installation was found. Use a fresh runner.'
}
foreach ($root in $env:APPDATA, $env:LOCALAPPDATA) {
    foreach ($relative in @(
        'com.github.cyrilpeng\VeneraNext',
        $relativeProfile,
        'CyrilPeng_venera-next\VeneraNext',
        'CyrilPeng_venera-next\venera',
        'com.github.wgh136\venera'
    )) {
        if (Test-Path -LiteralPath (Join-Path $root $relative)) {
            throw "Existing app data was found: $relative. Use a fresh runner."
        }
    }
}

$workspace = (Resolve-Path -LiteralPath $env:GITHUB_WORKSPACE).Path.TrimEnd('\') + '\'
$output = [IO.Path]::GetFullPath($OutputDirectory)
if (-not $output.StartsWith($workspace, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Test output must be inside the current CI workspace.'
}
$testRoot = Join-Path $output ([Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
$startupLog = Join-Path $env:LOCALAPPDATA "$relativeProfile\logs\windows-startup.log"
$appPath = $null
$uninstaller = $null
$started = [Collections.Generic.List[Diagnostics.Process]]::new()

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class StartupSmokeWindow {
    [DllImport("user32.dll")]
    public static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")]
    public static extern bool ShowWindowAsync(IntPtr window, int command);
}
'@

function Wait-ForCondition([scriptblock]$Condition, [string]$Message, [int]$Seconds = 30) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($watch.Elapsed.TotalSeconds -lt $Seconds) {
        if (& $Condition) { return }
        Start-Sleep -Milliseconds 200
    }
    throw $Message
}

function Wait-ForExit(
    [Diagnostics.Process]$Process,
    [int]$Seconds,
    [int]$Expected = 0,
    [switch]$ExpectFailure
) {
    if (-not $Process.WaitForExit($Seconds * 1000)) {
        throw "Process $($Process.Id) did not exit within $Seconds seconds."
    }
    $Process.Refresh()
    if ($ExpectFailure) {
        if ($Process.ExitCode -eq 0) {
            throw "Process $($Process.Id) succeeded despite missing Flutter resources."
        }
    } elseif ($Process.ExitCode -ne $Expected) {
        throw "Process $($Process.Id) returned $($Process.ExitCode); expected $Expected."
    }
}

function Start-TestProcess(
    [string]$Path,
    [string]$Name,
    [string[]]$Arguments = @(),
    [switch]$Interactive
) {
    # Hidden overrides the first native show request. Interactive smoke tests
    # need a normal launch on this disposable runner to assert window visibility.
    $options = @{ WindowStyle = if ($Interactive) { 'Normal' } else { 'Hidden' } }
    if ($Arguments.Count -gt 0) { $options.ArgumentList = $Arguments }
    $process = Start-Process -FilePath $Path -WorkingDirectory $testRoot `
        -PassThru @options `
        -RedirectStandardOutput (Join-Path $testRoot "$Name.stdout.log") `
        -RedirectStandardError (Join-Path $testRoot "$Name.stderr.log")
    $started.Add($process)
    # Retain the handle so even a fast secondary launch has a readable exit code.
    $null = $process.Handle
    return $process
}

function Assert-HeadlessOutput(
    [string]$LogPath,
    [string]$ExpectedMessage,
    [string]$ExpectedStatus = 'error'
) {
    $messages = @(Get-Content -LiteralPath $LogPath | ForEach-Object {
        if ($_.StartsWith('[CLI PRINT] ')) {
            $_.Substring('[CLI PRINT] '.Length) | ConvertFrom-Json -ErrorAction Stop
        }
    })
    if ($messages.Count -eq 0) { throw 'Headless command produced no CLI JSON output.' }
    $last = $messages[-1]
    if ($last.status -cne $ExpectedStatus -or $last.message -cne $ExpectedMessage) {
        throw "Unexpected headless result; expected: $ExpectedMessage"
    }
    return $last
}

function Test-HeadlessCommand(
    [string]$Name,
    [string[]]$Arguments,
    [string]$ExpectedMessage,
    [int]$ExpectedExitCode = 1,
    [string]$ExpectedStatus = 'error'
) {
    $process = Start-TestProcess $appPath $Name $Arguments
    Wait-ForExit $process 60 $ExpectedExitCode
    $result = Assert-HeadlessOutput (Join-Path $testRoot "$Name.stdout.log") `
        $ExpectedMessage $ExpectedStatus
    if ($Name -eq 'cli-subscriptions' -and
        ($result.data -isnot [Array] -or $result.data.Count -ne 0)) {
        throw 'A fresh profile must have an empty subscribed comics list.'
    }
    Write-Output "PASS: $Name returned $ExpectedStatus CLI JSON and exit code $ExpectedExitCode."
}

function Has-StartupEvent([int]$ProcessId, [string]$Event) {
    try {
        $stream = [IO.File]::Open($startupLog, [IO.FileMode]::Open,
            [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            $reader = [IO.StreamReader]::new($stream)
            try {
                return $reader.ReadToEnd().Contains("pid=$ProcessId $Event")
            } finally {
                $reader.Dispose()
            }
        } finally {
            $stream.Dispose()
        }
    } catch [IO.IOException] {
        return $false
    }
}

function Install-Silently([string]$Path, [string]$Name) {
    $installLog = Join-Path $testRoot "$Name.log"
    $options = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/ALLUSERS', "/LOG=`"$installLog`"")
    if (-not $SubtitleTest) { $options += "/DIR=`"$installDir`"" }
    $setup = Start-Process -FilePath $Path -WindowStyle Hidden -PassThru -ArgumentList $options
    $started.Add($setup)
    $null = $setup.Handle
    Wait-ForExit $setup 180 0
    Start-Sleep -Seconds 2
    if (@(Get-Process -Name @('VeneraNext', $product) -ErrorAction SilentlyContinue).Count -ne 0 -or
        (Test-Path -LiteralPath $startupLog)) {
        throw 'Silent installation unexpectedly started VeneraNext.'
    }
    Write-Output 'PASS: silent installation did not start the application.'
}

try {
    if ($PSCmdlet.ParameterSetName -eq 'Installer') {
        $installerPath = (Resolve-Path -LiteralPath $Installer).Path
        $installDir = if ($SubtitleTest) { Join-Path $env:ProgramFiles $displayName } else { Join-Path $testRoot 'installed' }
        if (Test-Path -LiteralPath $installDir) { throw "Install directory already exists: $installDir" }
        $appPath = Join-Path $installDir $exeName
        $uninstaller = Join-Path $installDir 'unins000.exe'
        $digest = (Get-FileHash -LiteralPath $ExpectedApp).Hash
        if ($UpgradeFromUnsigned) {
            $previous = Join-Path $testRoot 'previous.exe'
            $uri = 'https://github.com/CyrilPeng/Venera-Next/releases/download/v1.20.2/VeneraNext-1.20.2-windows-installer.exe'
            Invoke-WebRequest -Uri $uri -OutFile $previous -TimeoutSec 120
            if ((Get-FileHash -LiteralPath $previous).Hash -ne 'b7495efb3ee6206787003f354961dfe115682a5d8d34ea8ea497a9a26cca71c3') {
                throw 'Unexpected v1.20.2 upgrade fixture'
            }
            Install-Silently $previous 'previous'
            if ((Get-FileHash -LiteralPath $appPath).Hash -eq $digest) { throw 'Upgrade fixture was not replaced' }
        }
        Install-Silently $installerPath 'installer'
        if ((Get-FileHash -LiteralPath $appPath).Hash -ne $digest) { throw 'Installed executable differs from build' }
        $portableRoot = Join-Path $testRoot 'portable'
        [IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path -LiteralPath $Portable).Path, $portableRoot)
        $portableApp = Join-Path $portableRoot ([IO.Path]::GetFileNameWithoutExtension($Portable)) $exeName
        if ((Get-FileHash -LiteralPath $portableApp).Hash -ne $digest) { throw 'Portable executable differs from build' }
        Write-Output "PASS: installed and portable executables match (upgrade: $UpgradeFromUnsigned)."
    } else {
        $appPath = (Resolve-Path -LiteralPath $Application).Path
    }
    if (-not (Test-Path -LiteralPath $appPath -PathType Leaf)) {
        throw "Application not found: $appPath"
    }
    if ($SubtitleTest) {
        $registrations = @(Find-Installations $testAppId)
        if ($registrations.Count -ne 1 -or $registrations[0].DisplayName -cne $displayName -or
            @(Find-Installations $stableAppId).Count -ne 0 -or
            (Get-Item -LiteralPath $appPath).VersionInfo.ProductName -cne $product) {
            throw 'The installed subtitle build has an unexpected identity.'
        }
    }

    # Run before interactive startup, using only this runner's fresh profile.
    # These commands require no server credentials or source downloads.
    Test-HeadlessCommand 'cli-missing-command' @('--headless') `
        'No command provided for headless mode.'
    Test-HeadlessCommand 'cli-invalid-webdav' @('--headless', 'webdav', 'invalid') `
        'Invalid webdav command. Use "up" or "down".'
    Test-HeadlessCommand 'cli-webdav-up' @('--headless', 'webdav', 'up', '--ignore-disheadless-log') `
        'WebDAV sync is not configured.'
    Test-HeadlessCommand 'cli-webdav-down' @('--headless', 'webdav', 'down', '--ignore-disheadless-log') `
        'WebDAV sync is not configured.'
    # First initialization creates the default tracking folder with no comics.
    Test-HeadlessCommand 'cli-subscriptions' @('--headless', 'updatesubscribe', '--ignore-disheadless-log') `
        'Updated comics list.' 0 'success'

    $primary = Start-TestProcess $appPath 'primary' -Interactive
    Wait-ForCondition {
        $primary.Refresh()
        if ($primary.HasExited) { throw "First launch exited early: $($primary.ExitCode)" }
        return $primary.MainWindowHandle -ne [IntPtr]::Zero -and
            (Has-StartupEvent $primary.Id 'First Flutter frame rendered')
    } 'First launch did not produce a window and a Flutter frame.' 60
    if ($SubtitleTest) {
        $database = Join-Path $env:APPDATA "$relativeProfile\local.db"
        if ($primary.MainWindowTitle -cne $displayName -or
            -not (Test-Path -LiteralPath $database -PathType Leaf) -or
            (Test-Path -LiteralPath (Join-Path $env:APPDATA 'com.github.cyrilpeng\VeneraNext')) -or
            (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'com.github.cyrilpeng\VeneraNext'))) {
            throw 'The running subtitle build did not use its separate window and data profile.'
        }
        Write-Output 'PASS: separate install, window, cache and application data identity.'
    }
    foreach ($stage in @(
        'Runtime platform process=', 'COM initialized',
        'Preparing Flutter project', 'Reading entrypoint arguments',
        'Constructing Flutter window', 'Looking for existing window',
        'Registering window class', 'Locating display monitor',
        'Querying display DPI', 'Display DPI=', 'Creating native window',
        'Native window created', 'Initializing native window theme',
        'Creating Flutter engine and view', 'Native plugins registered'
    )) {
        if (-not (Has-StartupEvent $primary.Id $stage)) {
            throw "First launch did not record its startup stage: $stage"
        }
    }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($watch.Elapsed.TotalSeconds -lt 12) {
        if ($primary.HasExited) { throw 'The primary instance exited during the startup observation period.' }
        Start-Sleep -Milliseconds 200
    }
    Write-Output 'PASS: first launch rendered a frame and remained running for over 10 seconds.'

    $window = $primary.MainWindowHandle
    [StartupSmokeWindow]::ShowWindowAsync($window, 6) | Out-Null
    Wait-ForCondition { [StartupSmokeWindow]::IsIconic($window) } 'Could not minimize the primary window.'
    foreach ($attempt in 1..5) {
        $secondary = Start-TestProcess $appPath "secondary-$attempt" -Interactive
        Wait-ForExit $secondary 10 0
        if (-not (Has-StartupEvent $secondary.Id 'Existing instance handled; exiting successfully')) {
            throw 'Repeated launch did not report an existing-instance handoff.'
        }
        if ($primary.HasExited) { throw 'Repeated launch stopped the primary instance.' }
    }
    Wait-ForCondition { -not [StartupSmokeWindow]::IsIconic($window) } 'Repeated launch did not restore the window.'
    Write-Output 'PASS: five repeated launches returned 0 and restored the original window.'
    $primary.CloseMainWindow() | Out-Null
    Wait-ForExit $primary 15 0

    if ($PSCmdlet.ParameterSetName -eq 'Installer') {
        $portableProcess = Start-TestProcess $portableApp 'portable' @('--headless')
        Wait-ForExit $portableProcess 60 1
        $null = Assert-HeadlessOutput (Join-Path $testRoot 'portable.stdout.log') 'No command provided for headless mode.'
        Write-Output 'PASS: portable ZIP ran the headless command.'
    }

    # Copy binaries only: missing Flutter data must fail, not look like a handoff.
    $brokenDir = Join-Path $testRoot 'missing-data'
    New-Item -ItemType Directory -Path $brokenDir | Out-Null
    Get-ChildItem -LiteralPath (Split-Path -Parent $appPath) -File |
        Where-Object { $_.Extension -in '.exe', '.dll' } |
        ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $brokenDir }
    $broken = Start-TestProcess (Join-Path $brokenDir $exeName) 'missing-data'
    Wait-ForExit $broken 30 -ExpectFailure
    if (-not (Has-StartupEvent $broken.Id 'Creating Flutter engine and view')) {
        throw 'A failing startup did not leave native diagnostics.'
    }
    if ((Get-Item -LiteralPath $startupLog).Length -gt 131072) {
        throw 'The startup log exceeded its size limit.'
    }
    Write-Output 'PASS: missing Flutter data produced a nonzero exit and startup diagnostics.'
} finally {
    # Only stop handles started by this test, plus an installer-launched instance
    # whose executable path belongs to this fresh test installation.
    if ($uninstaller -and $appPath) {
        Get-Process -Name $product -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -eq $appPath } |
            ForEach-Object { $started.Add($_) }
    }
    foreach ($process in $started) {
        if (-not $process.HasExited) {
            $process.Kill()
            $process.WaitForExit(5000) | Out-Null
        }
        $process.Dispose()
    }
    foreach ($name in @(
        'windows-startup.log', 'windows-startup.previous.log',
        'windows-startup-crash.log', 'windows-startup-crash.previous.log'
    )) {
        $diagnostic = Join-Path (Split-Path -Parent $startupLog) $name
        if (Test-Path -LiteralPath $diagnostic -PathType Leaf) {
            Copy-Item -LiteralPath $diagnostic -Destination (Join-Path $testRoot $name)
        }
    }
    if ($uninstaller -and (Test-Path -LiteralPath $uninstaller)) {
        $cleanup = Start-Process -FilePath $uninstaller -WindowStyle Hidden -PassThru `
            -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'
        try {
            $null = $cleanup.Handle
            Wait-ForExit $cleanup 90 0
        } finally {
            if (-not $cleanup.HasExited) { $cleanup.Kill() }
            $cleanup.Dispose()
        }
    }
    Write-Output "Startup test diagnostics: $testRoot"
}
