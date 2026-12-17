# 外挂漫画字幕候选版试用记录

## 1.20.1 基线的共存测试包

本轮同步主线 `3b54a7d6`（`1.20.1+258`）。从 1.18.6 字幕试用包升级时沿用测试书库。可在连续阅读中设置不等宽的左右裁边，开启双页拆分并切换先读方向，核对跨中缝的字幕是否跟随原图。在桌面端按 M 打开阅读菜单，确认字幕入口和小锁均可用。

2026-12-17，提交 `fc14f86b` 使用《山路》在 Windows 和两档 Android 14 模拟器（1536 MiB、3072 MiB）各试读 6 轮。每档开启和关闭字幕各 3 轮，三页原图摘要一致，应用 HTTP 请求数为零。两档 Android 均开启飞行模式。[设备试读记录](https://github.com/CyrilPeng/Venera-Next/actions/runs/50000951114)

在 GitHub Actions 的「构建」工作流选择 `test/comic-subtitles`，填入该分支要构建的完整 `subtitle_commit`，选择 Android 和 Windows。运行结果提供签名 APK、Windows 安装包和便携 ZIP，以及含提交与 SHA-256 的核验清单。「关于」显示 `Subtitle Test` 与对应提交的前 12 位。

| 平台 | 安装标识 | Actions 下载件 |
| --- | --- | --- |
| Android 手机 | `com.github.cyrilpeng.veneranext.subtitles` | `subtitle-test-apk-arm64-v8a` 或 `subtitle-test-apk-universal` |
| Android TV | `com.github.cyrilpeng.veneranext.subtitles.tv` | `subtitle-test-tv-apk-arm64-v8a` 或 `subtitle-test-tv-apk-universal` |
| Windows x64 | `VeneraNext Subtitle Test`，程序为 `VeneraNextSubtitleTest.exe` | `subtitle-test-windows` |

试用包会创建独立书库。保留已安装的正式版，打开试用包后重新导入《山路》进行试读。Windows 试用版的设置与漫画数据写入 `%APPDATA%\com.github.cyrilpeng\VeneraNextSubtitleTest`。两套应用可各自启动。带字幕 CBZ 可以作为可移植样本交给试用包。

## 1.18.5 基线的试用结果

2026-11-28 · `test/comic-subtitles` · 提交 `738754c7` · 《山路》0.1 校对版

## 可复查的测试包

GitHub Actions 从 `738754c777606e92f511d1296225a6c1486ee727` 构建了 1.18.5+254 的三个候选包，并校验包内平台、版本和内容。手机版与 TV 版均提供 arm64、armeabi-v7a、x86_64 和通用 APK。表内摘要对应解开 Actions 下载件后得到的文件。[构建和校验回执](https://github.com/CyrilPeng/Venera-Next/actions/runs/46122923517)

| 平台 | 下载 | 文件 SHA-256 |
| --- | --- | --- |
| Android 手机 arm64 | [APK](https://github.com/CyrilPeng/Venera-Next/actions/runs/46122923517/artifacts/15255517846) | `89bb3a1d51041ac42637028e3a406bcdb949e2d695c86064db4c4048110812ec` |
| Android TV arm64 | [APK](https://github.com/CyrilPeng/Venera-Next/actions/runs/46122923517/artifacts/15255715128) | `c63247ee0ac76465bcb3d3a4754d21c727c784f41f402d40003f1a5c6418e1bd` |
| Windows x64 | [安装包和便携包](https://github.com/CyrilPeng/Venera-Next/actions/runs/46122923517/artifacts/15254664630) | 安装包 `4dda08812c47d01bf4f1ed6443b2d0eb4282c42d536c2b972cbf848e71800fe3`，便携 ZIP `ce0bd115d7c18112c06d88c855432bf7f95e52d2a8aafea53373b21f6087ac36` |

样章包含三张原创 PNG、四句校对原文、十处语言区域和三次拆并记录。CBZ 的 SHA-256 为 `b8315eec00285a1d6c79b9b8dc18c3f85b3b8bf4797dba96d5ae29d6a3c5f6b4`。[下载《山路》CBZ](../../spec/comic-subtitles/fixtures/mountain-path-0.1.cbz)

## 阅读器测量方法

试用入口使用正式应用的启动流程、CBZ 导入器、SQLite 挂载、图片组件、搜索索引和连续阅读视口。每台设备在同一进程内开启、关闭字幕各三轮，按「关、开／开、关／关、开」交错执行。每轮进入前清空 Flutter 图片缓存和阅读器图片尺寸缓存，保留操作系统文件缓存。首图耗时从打开阅读页计至首次观测到已解码原图，轮询间隔为 16 ms。首轮还包含本进程首次进入阅读器的成本。

每轮在连续阅读模式往返滚动，单程 1.1 秒。滚动 P95 取该段引擎帧的总耗时。RSS 峰值每 32 ms 采样一次，覆盖开页、滚动和搜句。HTTP 请求数取同期主 isolate 的 `AppDio` 请求日志，涵盖成功和失败的请求。Android 试用开始前关闭 Wi-Fi 和移动数据并核对飞行模式。[试用入口](../../tool/comic_subtitles/device_trial.dart) · [主机采集](../../tool/comic_subtitles/run_trial.py)

## Windows 与 Android 自动试用

试用和安装包来自同一个提交。Windows 发布模式试用在 Windows Server 2025（Build 26100）托管运行器上执行。两档 Android 模拟器均为 Android 14 API 34、x86_64、320 × 640、SwiftShader，系统镜像构建为 UE1A.230829.050 / 12077443。以下为各组三轮中位数，括号内为最小至最大值。[工作流](https://github.com/CyrilPeng/Venera-Next/actions/runs/46122464804)

| 配置与字幕 | 首图 ms | 滚动帧 P95 ms | RSS 峰值 MiB |
| --- | ---: | ---: | ---: |
| Windows x64 · 关 | 54.1（53.4–55.4） | 3.1（2.8–3.4） | 135.0（130.8–137.1） |
| Windows x64 · 开 | 56.0（53.3–58.1） | 3.6（3.2–4.2） | 133.3（132.4–136.8） |
| Android 1536 MiB · 关 | 98.0（63.5–832.2） | 25.7（10.5–40.9） | 109.0（87.6–151.6） |
| Android 1536 MiB · 开 | 159.0（100.4–212.1） | 29.0（21.0–32.1） | 122.7（87.5–125.1） |
| Android 3072 MiB · 关 | 58.0（52.8–479.6） | 22.3（8.7–29.3） | 221.3（215.9–221.3） |
| Android 3072 MiB · 开 | 109.2（52.8–230.3） | 22.5（20.2–23.0） | 218.5（210.7–221.4） |

三组共 18 轮全部通过。开启字幕的轮次均能在中文和英文译本中定位第一页的日文对白，并把「日出」滚入第三页视口。三组报告的原图摘要与样章中的三张图片逐一一致，Android 飞行模式的 12 轮应用 HTTP 请求计数均为零。[Windows 逐轮记录](https://github.com/CyrilPeng/Venera-Next/actions/runs/46122464804/artifacts/15255091225) · [Android 1536 MiB 逐轮记录](https://github.com/CyrilPeng/Venera-Next/actions/runs/46122464804/artifacts/15254772107) · [Android 3072 MiB 逐轮记录](https://github.com/CyrilPeng/Venera-Next/actions/runs/46122464804/artifacts/15254359078)

两档模拟器实际报告的 `MemTotal` 分别为 1,505,432 和 3,050,644 KiB。1536 MiB 档开启字幕后，RSS 峰值的三轮中位数增加了 13.7 MiB，开页和滚动耗时有波动。实体手机的持续阅读和内存预算待同机对照。

## 本地合成样章重开

在修复工作区的 Windows Flutter 宿主测试中，使用已注册的本地漫画和 100 张合成 PNG，每张 1 MiB。首次调用正式章节字幕加载入口、计算原图指纹并建立检索索引，用时 2317 ms。在路径、大小和文件时间戳一致时重开同一章，三次用时 103、91、99 ms，每次均可检索到 100 句对白。这组数据衡量章节字幕加载。真机的首图、滚动和内存继续按上述设备试用方法采集。

## 输入回归与实体试读

TV flavor 的阅读器回归从阅读画面用方向键和确认键打开字幕面板，返回后核对页码。桌面布局回归在 720 × 560、1040 × 680 两种逻辑窗口中，将第一页译文中心与原图对白框逐一比对，误差均小于 1 个逻辑像素。[阅读器集成回归](../../test/features/reader/subtitle_reader_integration_test.dart) · [本提交的 Flutter 回归](https://github.com/CyrilPeng/Venera-Next/actions/runs/46122469035)

导入样章，在阅读设置中开启「外挂漫画字幕（实验）」。打开样章，依次选择「本章字幕」→「管理本章字幕」→「载入归档内的字幕」并保存。选中文时，搜「山の下」与「脚下」都应定位第一页同一气泡。选英文后可搜「Mountain foot」。回到中文并搜「日出」，第三页底部的气泡应进入视口。

| 待试读设备 | 操作与预期结果 |
| --- | --- |
| Android 手机 | 飞行模式下翻页、双指缩放和平移，字幕随气泡移动。退到后台再返回，撤下字幕后可以继续读原图。低内存机型另记录持续阅读中的内存与滚动表现。 |
| Android TV | 用实体遥控器的方向键和确认键打开字幕面板，切换译本、选择搜句结果，再用返回键回到阅读画面。焦点回到阅读器，目标气泡及当前页码正确。 |

保存原图后核对 SHA-256。反馈附设备型号、系统版本、候选包回执、命中的页码及复现步骤。实体手机与 TV 的结果待补。
