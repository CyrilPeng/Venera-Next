# 文档索引

English index: [README.en.md](README.en.md)

本文档是 `doc/` 目录的默认中文入口。新增文档时优先按类型放入子目录，并使用 `topic.zh.md` / `topic.en.md` 维护语言版本。`experiments/` 目录例外，实验设计和任务跟踪文档只要求中文。

## 目录约定

| 目录 | 类型 | 语言约定 |
|---|---|---|
| `api/` | 开发 API、扩展接口、脚本接口 | 中英文双版本 |
| `examples/` | 配套代码模板 | 中英文指南共用，接口说明在指南中维护 |
| `development/` | 本地开发、构建、测试和开发故障排查 | 中英文双版本，中文为默认维护入口 |
| `distribution/` | 发布、分发、包管理器和工作流维护 | 中英文双版本，中文为默认维护入口 |
| `user/` | 用户使用说明、导入格式、命令行用法 | 中英文双版本 |
| `experiments/` | 实验设计、任务跟踪、技术预研 | 中文即可，不作为正式路线图承诺 |

## 开发 API

第三方源开发者建议按“[编写指南](api/comic_source.zh.md) → [最小模板](examples/minimal_source.js) → [API 参考](api/js.zh.md) → [本地调试](development/source_debugging.zh.md) → [发布脚本与源仓库](api/comic_source.zh.md#7-发布脚本与源仓库)”阅读。

- [漫画源开发说明](api/comic_source.zh.md) / [Comic Source Guide](api/comic_source.en.md)
- [JavaScript API](api/js.zh.md) / [JavaScript API](api/js.en.md)

## 开发和构建

- [构建与开发](development/build.zh.md) / [Build and Development](development/build.en.md)
- [测试执行与维护](development/testing.zh.md) / [Running and Maintaining Tests](development/testing.en.md)
- [双渠道赞助名单维护](development/sponsors.zh.md) / [Sponsor maintenance](development/sponsors.en.md)
- [漫画源本地调试](development/source_debugging.zh.md) / [Local Source Debugging](development/source_debugging.en.md)
- [磁盘日志](development/logging.zh.md) / [Disk logs](development/logging.en.md)
- [依赖治理](development/dependencies.zh.md) / [Dependency Governance](development/dependencies.en.md)
- [当前依赖来源与替换条件](development/dependency_audit.zh.md)
- [阅读诊断与性能排查](development/reader_diagnostics.md)
- [Windows WebView 代理排障](development/windows_webview_proxy.md)
- [发布流程与当前验收](development/release_readiness.md)

## 分发和发布

- [Android TV 安装与分发](distribution/android_tv.zh.md) / [Android TV Distribution](distribution/android_tv.en.md)
- [Windows 分发](distribution/windows.zh.md) / [Windows Distribution](distribution/windows.en.md)
- [鸿蒙测试版安装与升级](distribution/harmonyos-reader.zh.md) / [HarmonyOS Beta Installation](distribution/harmonyos-reader.en.md)
- [鸿蒙随版构建](development/harmonyos_releases.zh.md) / [HarmonyOS Release Builds](development/harmonyos_releases.en.md)
- [Linux 安装与分发](distribution/linux.zh.md) / [Linux Installation and Distribution](distribution/linux.en.md)

## 用户和命令行

- [Issue 分类与诊断采集](user/issue_reporting.zh.md) / [Issue reporting and diagnostics](user/issue_reporting.en.md)
- [应用数据同步](user/data_sync.zh.md) / [App-data synchronization](user/data_sync.en.md)
- [两级本地收藏目录与批量管理](user/favorite_folders.zh.md) / [Two-Level Local Favorite Folders](user/favorite_folders.en.md)
- [自动选择阅读模式](user/automatic_reader_mode.zh.md) / [Automatic Reader Mode](user/automatic_reader_mode.en.md)
- [自动阅读与不可用图片处理](user/automatic_reading.zh.md)
- [阅读菜单锁与小锁定位](user/reader_menu_lock.zh.md) / [Reader menu lock](user/reader_menu_lock.en.md)
- [条漫左右边距](user/reader_width.zh.md) / [Reader side margins](user/reader_width.en.md)
- [漫画源与源仓库](user/source_repositories.zh.md) / [Source repositories](user/source_repositories.en.md)
- [本地漫画导入](user/import_comic.zh.md) / [Import Comic](user/import_comic.en.md)
- [本地漫画外挂字幕](user/comic_subtitles.zh.md) / [Local Comic Subtitles](user/comic_subtitles.en.md)
- [Windows 字幕制作工具 / Windows subtitle editor](../tool/comic_subtitles/README.md) · [《山路》三页样章 / Mountain Path](../spec/comic-subtitles/fixtures/mountain-path-0.1.cbz)
- [无头命令模式](user/headless.zh.md) / [Headless Mode](user/headless.en.md)

## 实验和任务跟踪

- [图片增强实验](experiments/image_enhancement.zh.md)
- [去混淆像素复制优化](experiments/image_descrambling.zh.md)
- [AVIF 格式识别与解码评估](experiments/avif_decoder.zh.md)
- [图片 HTTP/3 回退与原生探针](experiments/http3_image_fallback.zh.md)

## 维护原则

- README 只保留用户最需要的入口，不承载长篇开发文档。
- 除 `experiments/` 外，新增文档应同时提供中文和英文版本。
- 中文文档是默认入口；当中英文内容无法完全同步时，应优先保证中文版本完整准确。
- `experiments/` 文档用于记录判断、风险和任务，不在功能稳定前写进 README 的功能宣传。
- 源相关文档只描述扩展接口和运行时契约，不提供、推荐、维护或验证任何第三方漫画源。

已完成过程与原始比对从 [v1.18.4-rc.3 文档树](https://github.com/CyrilPeng/Venera-Next/tree/v1.18.4-rc.3/doc)检索。长期规则维护在当前指南；新研究保留用途、复现方法和退出条件。
