# 发布流程

本页维护发布规则和验收入口。版本变化见[更新日志](../../CHANGELOG.md)，实现和验证细节见[工程更新记录](../../ENGINEERING_CHANGELOG.md)。平台环境见[构建指南](build.zh.md)，鸿蒙来源与设备政策见[鸿蒙发布指南](harmonyos_releases.zh.md)。

## 发布入口

- 当前正式版及安装包以[最新 Release](https://github.com/CyrilPeng/Venera-Next/releases/latest) 为准，来源和资产核验结果见对应标签的[完整构建](https://github.com/CyrilPeng/Venera-Next/actions/workflows/main.yml)。
- 构建后的上传或公开阶段恢复使用[复用原包完成发布](https://github.com/CyrilPeng/Venera-Next/actions/workflows/resume-release.yml)。
- 官网、AltStore 和 WinGet 的收尾及补跑使用[发布后渠道同步](https://github.com/CyrilPeng/Venera-Next/actions/workflows/release_channels.yml)。
- Issue 验收和设备反馈保留在对应 Issue、PR 和构建记录中。设备采集方法见[诊断指南](reader_diagnostics.md#设备复现与验收)。

## 准备同一来源

1. 完成改动与 CHANGELOG，核对干净、已提交的来源。应用版本、构建号、`release.json`、安装器及根锁保持一致。
   发布分支先演练并完成修正，按内容整理提交后合入主分支；最终标签重新执行同一套门禁与正式构建。已公开标签、来源和附件保持原样。
   Release 正文将版本摘要与 Windows 代码签名政策链接分节。鸿蒙安装指南从 README 和安装文档进入，应用按安装包类型单独提示签名与覆盖安装要求。使用 `main` 上的工具复核旧标签时，只接受原文或已登记的精确修订：去除旧工具生成的该标签完整双语安装尾注；`v1.22.0` 另允许调整原有两行寄语的位置与格式、改正字幕设置路径。其他正文和附件仍以原始构建为准。
2. 在发布前运行版本、结构、架构、依赖与测试清单检查。普通平台使用根 Flutter／Dart／Rust 锁，鸿蒙使用固定独立 SDK 和受控覆盖层。
   正式版打标签前用 `python .github/scripts/validate_release.py --tag vX.Y.Z` 核对发布信息。脚本会指出 `doc/api/` 中英文漫画源及 JS 文档里残留的「待发布」或 commit 测试包提示。已发布的能力改写为使用说明，尚未合入的能力保留在开发分支。分支构建和候选版不限制此类提示。
3. 标签必须与发布配置精确匹配。分支手动构建只生成验证产物；新版本从其标签重新构建，验收报告绑定准确源码与实际包。
4. **Windows 稳定版**：按 [SignPath 配置](../distribution/windows.zh.md#signpath) 核对正式证书指纹、CI 令牌和手动审批人。先用分支构建完成测试签名。正式证书未签发或未配置时，不推送稳定版标签；标签构建按顺序审批主程序和安装器。只复用已验证的原包恢复发布，不重新签名。
   仅 `v1.22.0` 在正式证书签发前沿用未签名 Windows 包。该标签不提交签名请求。分支演练与正式构建都核对主程序及安装器未签名，并从已校验 SHA-256 的 v1.21.0 覆盖安装。其他稳定标签仍要求正式签名。

```text
python .github/scripts/release_version.py --check
python .github/scripts/validate_release.py --build-only
python .github/scripts/release_preview.py --output build/release-preview.md
python .github/scripts/check_structure_imports.py
python .github/scripts/check_architecture_dependencies.py
dart tool/check_git_dependencies.dart
python .github/scripts/test_suites.py --strict-imports
```

## 更新说明与可选寄语

在 `CHANGELOG.md` 的版本标题下直接写分类摘要即可。如需寄语，按下例放在该版本的开头，标记后紧跟一或两行纯文本标题，每行最多 160 个字符，与正文之间留一空行。不要在工作流或 Release 编辑器里另写一份。

```markdown
## vX.Y.Z

<!-- VeneraNext: release greeting -->
# 新年快乐！
# Happy New Year!

### 改进

- 更新说明支持显示版本寄语。
```

GitHub 首屏显示寄语，生成器把版本定位行保留在注释里。旧客户端展开「更新内容」后可见，支持寄语的客户端直接显示并在随包日志中保留。AltStore 只取正式版的寄语和摘要，去掉专供 GitHub 的标记及 Windows 说明。没有寄语时保持普通版本标题和折叠正文。

在已运行 `flutter pub get --enforce-lockfile` 的仓库根目录生成预览，或打开「代码分析 → analyze」的任务摘要。预览使用 `release.json` 指定的版本，调用应用实际解析代码比对更新弹窗、安装后日志与原文，分别列出 GitHub、AltStore 和未发布草稿。文档清单按上一个正式版以来的改动提示需核对的入口；使用方式没变无需改写。五份 README 的字幕入口、工具与指南链接、官网各语言页面和样章由自动检查覆盖。

## 完整 CI 与资产核验

`.github/workflows/main.yml` 先验证元数据，再执行 Quality 和 Security；普通平台 Build 依赖两者，`Verify_Packages` 汇总平台回执，Release 等待全部必需结果。当前 `distribution: bundled` 要求 HarmonyOS 构建成功；历史 `independent_beta` 配置仅允许该任务明确跳过。普通平台或鸿蒙失败、元数据缺失或分发状态不符均不能公开。保留完整 Flutter 分片、覆盖率汇总、Windows／TV、JVM／Swift、原生 ABI／sanitizers、真实 Provider 及脚本门禁。

安全扫描使用固定 cargo-audit 与每次新拉取的 RustSec 数据库，先准备完整锁定依赖的 registry 索引，再冻结漏洞库执行扫描；依赖下载、索引查询或漏洞库查询失败直接阻止发布。报告记录原提交、锁文件摘要、数据库提交、漏洞计数和扫描时间，有效期为 24 小时；草稿等待或原包恢复超期时重新扫描原锁文件，通过后继续使用原包。PR 历史扫描通过不能替代本次发布门禁。

核对 Android 手机／TV 各 ABI、Windows、macOS、iOS、Linux x64／ARM64。资产名称、数量、大小、上传状态和 SHA-256 均与本次构建清单一致，另核验包内版本、包身份和 APK 签名／ABI。鸿蒙 HAP、manifest 和 SHA-256 随版上传，继续验证 ELF 导出、NOTICE 与准确来源摘要。设备模板单独保留在 Actions，不自动上传为验收报告。

普通安装包统一使用 `.github/scripts/release_assets.py`：各平台在可读取实际包的原生运行器上检查内容，再生成 `release-receipt-*`。Android 手机／TV 使用原签名清单；Windows 核对便携包并保留真实安装启动检查；macOS 挂载只读 DMG，iOS 读取 IPA；Linux 使用 libarchive 读取 zstd DEB、RPM、Arch，并解包 AppImage 的真实内容。版本与源码资源从准确 Git blob 读取，DEB 保持既有安装目录，ARM64 字体变换和编码路径逐项核验。回执绑定源码提交、版本、构建号、运行号及实际文件摘要；汇总必须包含配置推导的完整附件和全部平台回执，不能用当前目录里的文件反推“应有附件”。

发布源码 checkout 与输出目录分开，生成安装说明、解包或下载不污染受审查来源。通过鉴权列表查找已有草稿或公开版，避免依赖只返回公开版本的 tag 查询。新建草稿前核对远端标签，创建成功后直接按响应中的 Release ID 回读。草稿暂不可见、读取超时或服务端短暂出错时，按 1、2、4 秒间隔重试读取；创建、上传和公开请求不自动重发。复核及公开前比对回执中的 ID，标签、提交、正文或渠道不符时停止。公开前核验全部附件，公开后重新下载核验实际资产。

完整构建的手动 `mode=build` 完成全部构建与包核验，仅保留 Actions 产物；`mode=rehearsal` 使用 `rehearsal-<run_id>-<attempt>` 命名的内部草稿验证真实上传、GitHub 文件名转换和下载回读，始终禁止公开与渠道同步。开启 `rehearsal_interrupt` 后，第一个附件上传完成即返回约定的中断状态，由第二个进程读取绑定原提交、清单摘要及资产 ID 的回执恢复上传，确认已有资产未替换。最终按准确草稿 ID 清理，已公开、来源不符或不属于本次运行的 Release 不能被演练清理。

正式发布将 `release-verification.json` 随包上传，长期记录提交、版本、运行号、安全扫描和普通平台资产摘要；回执附件与配置推导的普通资产清单分别列出。缺失附件只能补传相同原构建文件，已有附件冲突立即停止。公开前及公开后都回读实际文件；已经公开但复核失败时只执行复核，不再次发布或替换资产。

## 发布后渠道同步

正常发布和原包恢复在公开资产复核成功后调用同一渠道动作，启动 `main` 上的 `release_channels.yml` 并等待结果。Pages 的现有部署环境允许 `main`，官网生成和 AltStore 数据也从 `main` 读取。同步首先确认指定标签已有公开 Release，随后并行处理三个渠道。

| 渠道 | 同步内容 | 收尾核对 |
| --- | --- | --- |
| 官网 | 复用现有主页与赞助名单生成、Pages 部署流程，刷新 `update-releases.json` | 回读线上清单，确认包含目标版本或已有较新的正式版，并核对 `latest` 和 `releases` 中目标版本的正文与 GitHub 一致 |
| AltStore | 读取目标正式版的 IPA 信息，更新源文件并创建或复用 PR | 报告源文件或 PR 链接，旧版补跑保留较新的源版本 |
| WinGet | 下载公开的 Windows 安装器，核对大小及官方 SHA-256，生成用户和全机两种安装范围的清单 | 创建或复用已有版本 PR，已合并的版本沿用上游目录 |

正式版自动启用 WinGet 提交。已有 PR 会被复用并保留人工修整，审核与公共源收录进度继续在微软 PR 中跟进。预发布的官网更新清单照常同步，稳定版渠道按预发布状态记录。

正常发布和恢复发布的摘要都包含同一份 `release-channel-report`，列出 Release、官网、AltStore 和 WinGet 的状态与入口。某个渠道失败会使渠道任务失败，并在报告中保留已完成的结果。渠道失败后可直接补跑共享流程。

```powershell
$tag = "v1.2.3"
gh workflow run release_channels.yml --ref main -f "tag=$tag"
```

正在执行的同标签同步会被复用。AltStore 使用 `ALTSTORE_PR_TOKEN`，未配置时沿用 `WINGET_PKGS_TOKEN`。WinGet 使用 `WINGET_PKGS_TOKEN`。执行动作需要 `actions: write`，具体生成及提交任务使用各自权限。渠道报告保留 30 天。

人工编辑公开说明时，`refresh_release_pages.yml` 仅通知 `main` 重新生成 Pages，不在标签上访问名单或部署。正常发布仍显式调用渠道同步，不依赖工作流令牌产生的事件。旧标签未触发新版流程或仅需补刷官网时，使用 `gh workflow run sponsors.yml --ref main -f dry_run=false`；检查线上 `update-releases.json` 与 GitHub 正文是否一致。已安装的客户端使用随包日志，不会因改写线上正文而变化。

## 设备报告与稳定渠道

当前按 `bundled` 和 `harmonyos` 渠道统一随版发布，真机报告采用 `runtime_acceptance: optional`；正式版和候选版都可在缺少报告时发布或恢复草稿。取消 Beta 分类后仍保留未签名及未完成真机验收标记，源码、版本、原生库和包体摘要核验继续强制执行。主动上传的失败或无效报告仍阻止通过。历史随版 `stable_required` 和 `required` 按原提交恢复，旧渠道和独立分发策略也继续保留。

独立设备模板最初全部为 `not_run`，绑定源码、版本、构建号和未签名原 HAP SHA-256。启动、来源／阅读、归档与目录导入、下载、备份导出／导入、同密钥覆盖升级、冷重启及 UI／能力按真实结果填写。报告不含账号、设备标识或签名材料，由有权限的维护者核验并上传；后续重跑保留原构建资产，未签装或未执行的项目不能填为通过。

鸿蒙与其他平台从公开 Release 下载，应用内按稳定／预发布渠道检查匹配安装包。修复提供可安装包后，72 小时无新失败反馈按约定接受；证据不足、没有可验收修复或有明确失败的问题不能套用超时通过。通知只对应本次实际交付，已有充分反馈不重复索取。

## 证据保留与恢复

单独修订说明无需恢复发布。正文校验接受已登记的修订，并不放宽原包恢复条件：`main` 相对标签的差异必须全部在 `resume_release.py` 允许的工具文件清单内，合入其他功能后不能直接恢复旧构建。

长期保留来源／版本、CI run、资产摘要、签名／来源核验、设备报告和通知回执。本地安装包副本、下载 SDK、编译缓存和临时工程可在验收完成后清理，报告先另存；普通安装包及平台核验回执的 CI artifacts 保留 30 天，测试日志按各工作流的保留策略清理。

`resume-release.yml` 先核实原标签运行，再扫描其准确原锁文件；新增必需任务从原提交的 `.github/release-policy.json` 读取，没有该文件的历史运行沿用原门禁，不要求当时不存在的核验任务。发布步骤与原发布按同一标签串行，使用原产物和原清单恢复。源码、依赖或实际打包输入发生变化时重新构建验证；上传和分发故障分别恢复对应阶段。每次运行的 Summary 分别报告门禁结果，详细交付与演练回执保留 30 天，日常规则只维护本页。

旧测试整理、依赖审计、Issue 快照、平台实验和历史操作的原始资料保存在 [v1.18.4-rc.3 文档树](https://github.com/CyrilPeng/Venera-Next/tree/v1.18.4-rc.3/doc)。冻结鸿蒙来源与恢复标签见[历史来源](harmonyos_releases.zh.md#历史来源与恢复)。代码回滚按普通 revert 恢复同组源码、配置与锁，独立安全修复保留；回退安装前另存备份并核对数据兼容与原签名身份。
