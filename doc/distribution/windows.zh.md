# Windows 分发

## 发布产物

Windows 正式发布由 `.github/workflows/main.yml`（`完整构建` 工作流）构建：

- `VeneraNext-<version>-windows-installer.exe`：Inno Setup 安装器，适合 winget。
- `VeneraNext-<version>-windows.zip`：便携包，适合手动下载解压。

VeneraNext 已正式收录到 winget，包 ID 为 `CyrilPeng.VeneraNext`。winget 默认使用安装器，不管理 zip 便携包。

## 使用 winget 安装和更新

```powershell
winget install --id CyrilPeng.VeneraNext --exact
winget upgrade --id CyrilPeng.VeneraNext --exact
winget show --id CyrilPeng.VeneraNext --exact
```

GitHub Release 发布后，新的 winget manifest 仍需经过 `microsoft/winget-pkgs` 审核和发布流水线，因此 winget 中显示的版本可能暂时落后。审核完成后可以执行 `winget source update` 刷新本地索引，再运行升级命令。

通过 zip 便携包运行的版本不会注册为 winget 管理的软件，需要继续手动覆盖更新。安装器版会注册固定的 `AppId`，这是 winget 识别安装和升级关系的依据。

## 生成 winget manifest

正式版 tag 发布时，主发布工作流生成 `winget_manifest` 工件。正常发布和恢复发布在公开安装包复核后，通过统一渠道流程自动向 `microsoft/winget-pkgs` 提交清单。也可以手动运行 `准备 Winget Manifest` 工作流，输入已公开的稳定版 tag。

手动工作流默认只生成 manifest 工件。如果需要同时向 `microsoft/winget-pkgs` 创建 PR：

1. 在仓库 secrets 中配置 `WINGET_PKGS_TOKEN`，令牌需要能够 fork 仓库并向 `microsoft/winget-pkgs` 创建 PR。
2. 运行 `准备 Winget Manifest` 工作流时启用 `submit_pr`。

该工作流使用 `.github/scripts/submit_winget_manifest_pr.py`，直接通过 GitHub API 创建或复用对应版本的 PR。已有 PR 保留人工修整，上游已合并的版本返回其目录。新清单绑定正式 Release 的安装器、文件大小、官方 SHA-256 和发布日期，包含当前用户与全机两种安装范围。

本地生成命令：

```powershell
$version = "1.13.0"
python .github\scripts\generate_winget_manifest.py `
  --version $version `
  --installer "build\windows\VeneraNext-$version-windows-installer.exe" `
  --output build\winget `
  --print-path
```

生成目录遵循 winget-pkgs 结构：

```text
build/winget/manifests/c/CyrilPeng/VeneraNext/<version>/
```

## 提交到 winget-pkgs

包已经完成首次接入。后续正式版更新由统一渠道流程提交新版本目录，使用已配置的 `WINGET_PKGS_TOKEN`。渠道故障时用 `发布后渠道同步` 按原标签补跑，操作见[发布流程](../development/release_readiness.md#发布后渠道同步)。单独的 `准备 Winget Manifest` 工作流保留 `submit_pr` 选项。

后续已有包条目后，可以使用 WingetCreate 更新：

```powershell
$version = "1.13.0"
wingetcreate update CyrilPeng.VeneraNext `
  -u "https://github.com/CyrilPeng/Venera-Next/releases/download/v$version/VeneraNext-$version-windows-installer.exe" `
  -v $version `
  -t <GitHub PAT> `
  --submit
```

不要为 `-rc` 预发布版本提交 winget manifest。winget 应只跟随正式稳定版。

PR 合并不代表客户端会立即看到新版本；还需要等待 winget 发布流水线完成。维护者应在 PR 出现 `Publish-Pipeline-Succeeded` 后，再通过 `winget search --id CyrilPeng.VeneraNext --exact` 核对公共源版本。

## 启动验证与诊断

Windows 安装器在静默安装或升级时不会自动启动应用，交互安装仍可勾选安装后运行。重复启动时，新的进程会恢复已有窗口并以 `0` 退出，不再将单实例交接误报为启动失败；真正的窗口或 Flutter 初始化失败仍返回非零退出码。

原生启动日志在 Dart 初始化之前开始记录，位置为：

```text
%LOCALAPPDATA%\com.github.cyrilpeng\VeneraNext\logs\windows-startup.log
```

日志记录 UTC 时间、进程 ID、启动阶段和适用的 Windows 错误码，不记录漫画内容、账号或命令行参数。单个日志上限为 128 KiB，轮转后最多保留一份 `windows-startup.previous.log`。日志目录不可写或文件被占用时，不会阻止应用启动。加载程序在进入应用入口前因缺少 DLL 等原因失败时，可能还来不及生成该日志，需要结合 Windows 错误提示检查。

启动阶段进一步区分 COM、Flutter 工程与参数准备、窗口实例、窗口类、显示器与 DPI、原生窗口、Flutter 引擎和插件注册。日志还记录应用版本、进程／系统架构、Windows 内部版本及 SSE 指令支持，用于定位特定设备上的兼容故障；这些字段不包含设备标识。

主线程原生异常逃出入口时，会尽力写入同目录的 `windows-startup-crash.log`，记录最后阶段、异常代码、故障模块文件名和模块内偏移，不写绝对模块路径。该日志同样限制为 128 KiB，最多保留一份 `windows-startup-crash.previous.log`。记录使用提前准备的文件句柄，不会把异常转换成成功或阻止 Windows 错误报告；被其他代码处理的异常、系统强制终止和入口前的故障仍需结合事件查看器。无法启动时，保留数据，提供本次失败时间附近的启动及异常日志；没有异常日志时提供 Application Error／Windows Error Reporting 的故障模块与代码。

`Validation-Executable-Error` 表示安装后的运行检查需要进一步核实，不等同于安装失败。应先检查 Winget 验证日志中的安装结果、退出码和启动日志，不要将真实失败码加入 `InstallerSuccessCodes` 来绕过验证。

PR 的 Windows CI 会运行原生回归测试，并检查首次渲染、持续运行超过 10 秒、重复启动与最小化恢复、缺少 Flutter 资源时的失败诊断。发布构建还会在临时目录静默安装，确认没有自动启动，并执行相同的运行检查。日志以短期 Actions 工件保留。

不加载 Dart 或日常漫画数据的原生回归测试可在本地运行：

```powershell
flutter build windows --debug
cmake -S windows/tests -B build/windows/startup_tests -A x64
cmake --build build/windows/startup_tests --config Debug
ctest --test-dir build/windows/startup_tests -C Debug --output-on-failure
```

`.github/scripts/test_windows_startup.ps1` 会真实安装或运行应用，只允许在一次性的 GitHub Actions Windows 运行器中执行，并在检测到已有安装、进程或应用数据时拒绝继续。不要在日常使用的账户中绕过这个限制。排查旧版本时，不覆盖已发布安装包；修复应随新的补丁版本发布。

## SignPath

项目已通过基金会资格审核。测试证书只用于验证流程，不代表 Windows 已信任发布者。公开说明见[代码签名政策](https://cyrilpeng.github.io/Venera-Next/code-signing/)。

`v1.21.0` 在正式证书签发前沿用未签名的 Windows 主程序和安装器，构建时核对两者未签名，并从 v1.20.2 覆盖安装。此例外只适用于该标签；后续稳定版仍按下方流程签名。

首次接入时，仓库所有者还需在 GitHub 端安装 [SignPath GitHub App](https://github.com/apps/signpath)，仅选择 `CyrilPeng/Venera-Next`。SignPath 后台关联 GitHub.com、CI 令牌和 GitHub App 授权是三个独立步骤。若签名请求提示 `Failed to retrieve GitHub App token`，先检查应用是否暂停及授权仓库范围，不要因此重新生成 CI 令牌。

1. 在 SignPath 项目 `Venera-Next` 关联 GitHub.com 和本仓库。将 CI builds 的令牌存入 Actions 机密 `SIGNPATH_API_TOKEN`。将下列 XML 分别保存为 `windows-app` 和 `windows-installer`；后者仅把路径替换为 `VeneraNext-installer.exe`。上传时使用固定名称，返回后恢复公开文件名。每次上传只包含一个 EXE，GitHub Actions 自动封装 ZIP，不签第三方 DLL。

```xml
<artifact-configuration xmlns="http://signpath.io/artifact-configuration/v1">
  <parameters>
    <parameter name="version" required="true" />
  </parameters>
  <zip-file>
    <pe-file path="VeneraNext.exe" product-name="VeneraNext" product-version="${version}">
      <authenticode-sign />
    </pe-file>
  </zip-file>
</artifact-configuration>
```

2. **验证接入**：在「构建」工作流选择待验证分支，仅勾选 Windows 和 `signpath_test`。GitHub 托管的 Windows 运行器通过 `test-signing` 申请两次签名，核对测试证书指纹、版本、安装和便携包。测试会先校验并安装未签名的 v1.20.2，再覆盖安装新包。核对运行摘要里的两个请求链接，测试附件 `windows-test-signed` 不进入 Release。证书轮换时从 SignPath 证书详情独立核对新指纹后再更新校验脚本。
3. **稳定版**：基金会导入正式证书后，核对证书详情，将正式证书本身的 SHA-256（DER 格式，64 位十六进制，无分隔符）写入 Actions 变量 `SIGNPATH_RELEASE_CERT_SHA256`。它不是安装器的摘要，也不是页面上的 SHA-1 指纹。正式标签触发 `release-signing`，Cyril Peng 核对仓库、标签、提交、工作流和文件后分别批准主程序与安装器，每次等待最多 60 分钟。缺少证书、审批超时、签名或时间戳异常都会阻止发布。普通分支、PR 和候选版不使用正式证书。

两次签名之间用同一份主程序生成 ZIP 和 Inno Setup 安装器。核对安装后的程序和 ZIP 中的程序与签名结果逐字节一致，再生成发布回执和 WinGet 清单。签名不会改变安装器 AppId。

## 注意事项

- `windows/build.iss` 中的 `AppId` 不要随意改动，它会影响 winget 对已安装应用的识别。
- 安装器文件名必须保持 `VeneraNext-<version>-windows-installer.exe`，manifest 脚本会校验这个命名。
- 如果以后增加 Windows ARM64 正式发布，需要给 winget installer manifest 增加 `arm64` installer 节点。
- 正式签名可以验证发布者身份，不能保证新文件立即获得 SmartScreen 信誉。
