# Windows Distribution

Chinese version: [windows.zh.md](windows.zh.md)

## Release Artifacts

Windows stable releases are built by `.github/workflows/main.yml` through the `完整构建` workflow:

- `VeneraNext-<version>-windows-installer.exe`: Inno Setup installer, suitable for winget.
- `VeneraNext-<version>-windows.zip`: portable package, suitable for manual download and extraction.

VeneraNext is officially available through winget with package ID `CyrilPeng.VeneraNext`. winget uses the installer and does not manage the portable zip package.

## Install And Upgrade With Winget

```powershell
winget install --id CyrilPeng.VeneraNext --exact
winget upgrade --id CyrilPeng.VeneraNext --exact
winget show --id CyrilPeng.VeneraNext --exact
```

After a GitHub Release is published, its new winget manifest still needs to pass review and the publishing pipeline in `microsoft/winget-pkgs`, so the version shown by winget may temporarily lag behind. Once publishing finishes, run `winget source update` before trying the upgrade again.

Portable zip installations are not registered as winget-managed applications and must still be updated manually. Installer builds use a stable `AppId`, which lets winget identify the installed application and its upgrade relationship.

## Generate Winget Manifest

For a stable tag, the main release workflow generates the `winget_manifest` artifact. Normal and recovered releases automatically submit the manifest through the shared channel workflow after verifying the public installer. You can also manually run `准备 Winget Manifest` for a published stable tag.

The manual workflow only generates the manifest artifact by default. To also create a PR to `microsoft/winget-pkgs`:

1. Configure `WINGET_PKGS_TOKEN` in repository secrets. The token needs enough permission to fork the repository and create a PR to `microsoft/winget-pkgs`.
2. Enable `submit_pr` when running the `准备 Winget Manifest` workflow.

The workflow uses `.github/scripts/submit_winget_manifest_pr.py` to create or reuse the version's PR through the GitHub API. Existing PRs retain manual corrections, and versions already merged upstream return their manifest directory. New manifests use the public release's installer, size, official SHA-256 and publication date, and include both user and machine installation scopes.

Local generation command:

```powershell
$version = "1.13.0"
python .github\scripts\generate_winget_manifest.py `
  --version $version `
  --installer "build\windows\VeneraNext-$version-windows-installer.exe" `
  --output build\winget `
  --print-path
```

The generated directory follows the winget-pkgs layout:

```text
build/winget/manifests/c/CyrilPeng/VeneraNext/<version>/
```

## Submit To winget-pkgs

The initial package submission has already been accepted. Later stable releases submit their version directory through the shared channel workflow using `WINGET_PKGS_TOKEN`. Retry channel failures with `发布后渠道同步` and the original tag. See the [release procedure](../development/release_readiness.md#发布后渠道同步). The separate `准备 Winget Manifest` workflow also retains its `submit_pr` option.

After the package is already accepted, WingetCreate can be used for updates:

```powershell
$version = "1.13.0"
wingetcreate update CyrilPeng.VeneraNext `
  -u "https://github.com/CyrilPeng/Venera-Next/releases/download/v$version/VeneraNext-$version-windows-installer.exe" `
  -v $version `
  -t <GitHub PAT> `
  --submit
```

Do not submit winget manifests for `-rc` prerelease versions. winget should follow stable releases only.

A merged PR is not immediately visible to clients; the winget publishing pipeline must also finish. After the PR reports `Publish-Pipeline-Succeeded`, maintainers should verify the public source with `winget search --id CyrilPeng.VeneraNext --exact`.

## Startup Validation And Diagnostics

Silent installation and upgrades do not launch the app automatically. Interactive setup still offers the option to run the app after installation. Launching the app again restores the existing window and exits the new process with code `0`. Real window or Flutter initialization failures still return a nonzero exit code.

Native startup logging begins before Dart initialization:

```text
%LOCALAPPDATA%\com.github.cyrilpeng\VeneraNext\logs\windows-startup.log
```

The log records UTC timestamps, process IDs, startup stages, and applicable Windows error codes. It does not record comic content, accounts, or command-line arguments. Each log is limited to 128 KiB, with at most one rotated `windows-startup.previous.log`. An unwritable directory or a locked log does not prevent startup. Loader failures before the application entry point, such as missing DLLs, may occur before a log can be created; also inspect the Windows error message in those cases.

Stages distinguish COM, Flutter project and argument preparation, existing windows, window classes, monitor and DPI queries, native windows, the Flutter engine, and plugin registration. The log also records the app version, process and native architectures, Windows build, and SSE instruction support to investigate device-specific compatibility failures. These fields contain no device identifier.

When a native main-thread exception escapes the entry point, the app attempts to write `windows-startup-crash.log` in the same directory with the last stage, exception code, module filename, and module-relative offset. Absolute module paths are omitted. This log is also limited to 128 KiB with at most one `windows-startup-crash.previous.log`. Recording uses a file handle prepared before the fault; it neither turns a failure into success nor suppresses Windows Error Reporting. Exceptions handled elsewhere, forced termination, and faults before the entry point still require Event Viewer evidence. Keep existing data and provide startup and exception entries near the failed launch time; if no exception log is available, provide the fault module and code from Application Error or Windows Error Reporting.

`Validation-Executable-Error` means that the post-installation execution check needs investigation, not necessarily that installation failed. Check the installation result, exit code, and startup diagnostics first. Do not add real failure codes to `InstallerSuccessCodes` to bypass validation.

Windows PR CI runs native regression tests and checks first-frame rendering, continued execution for more than 10 seconds, repeated launches and minimized-window restoration, and failure diagnostics when Flutter resources are missing. Release builds also install silently into a temporary directory, verify that setup does not launch the app, and run the same execution checks. Logs are retained as short-lived Actions artifacts.

Run the native regression tests locally without loading Dart or everyday comic data:

```powershell
flutter build windows --debug
cmake -S windows/tests -B build/windows/startup_tests -A x64
cmake --build build/windows/startup_tests --config Debug
ctest --test-dir build/windows/startup_tests -C Debug --output-on-failure
```

`.github/scripts/test_windows_startup.ps1` installs or runs the real app. It only permits disposable GitHub Actions Windows runners and refuses to continue when an existing installation, process, or app data is detected. Do not bypass this restriction in your everyday account. Do not replace published installers when investigating older versions; ship the fix in a new patch release.

## SignPath

The project has been accepted into the SignPath Foundation program. A self-signed test build is not a trusted public release. See the [code signing policy](https://cyrilpeng.github.io/Venera-Next/en/code-signing/).

For `v1.21.0` only, the Windows app and installer remain unsigned while the production certificate is pending. The workflow verifies both files are unsigned and tests upgrading from v1.20.2. Subsequent stable tags still require production signing.

The repository owner must also install the [SignPath GitHub App](https://github.com/apps/signpath) for `CyrilPeng/Venera-Next` only. If the connector reports `Failed to retrieve GitHub App token`, check the installation, suspension status and repository selection before considering any CI token changes.

- Link the GitHub.com build system and this repository to the SignPath project `Venera-Next`. Store the CI builds token in the Actions secret `SIGNPATH_API_TOKEN`. Use the [two ZIP configurations](windows.zh.md#signpath) for `windows-app` (VeneraNext.exe) and `windows-installer` (VeneraNext-installer.exe). Each request uploads one executable, never the bundled libraries.
- To test, dispatch `build.yml` on a reviewed branch with only Windows and `signpath_test` enabled. The hosted runner verifies both signatures against the pinned test certificate, checks installation over the unsigned v1.20.2 release and runs the portable package. The job summary links both requests. Never publish `windows-test-signed`.
- Before pushing a stable tag, obtain the production certificate from SignPath and set the Actions variable `SIGNPATH_RELEASE_CERT_SHA256` to its SHA-256 fingerprint (64 hex digits of the DER certificate, not the installer digest). After checking the repository, tag, commit, workflow and file, Cyril Peng must approve the app and installer requests separately. Each approval expires in the workflow after 60 minutes. Missing certificates, invalid signatures or missing production timestamps stop publication. PRs and release candidates do not use production certificates.

Both packages contain the same signed executable. The installer is signed after packaging. Compiler receipts and WinGet manifests refer to the final bytes.

## Notes

- Do not casually change the `AppId` in `windows/build.iss`; it affects how winget identifies installed apps.
- The installer filename must remain `VeneraNext-<version>-windows-installer.exe`; the manifest script validates this naming.
- If Windows ARM64 stable releases are added later, the winget installer manifest needs an `arm64` installer entry.
- Signing verifies publisher identity but does not guarantee immediate SmartScreen reputation for new files.
