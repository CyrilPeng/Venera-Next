# Windows 桌面字幕制作工具

[English quick start](#english-quick-start) · [在阅读器中试读《山路》](../../doc/user/comic_subtitles.zh.md)

只想看字幕时，无需安装本工具。Windows 阅读器的安装版和便携版都不含制作工具。

Python 3.11、Pillow 和 RapidOCR 在本机处理一章图片或 CBZ。使用带 Tk 的 Python 可打开校对窗口。文字检测与识别统一使用 [PP-OCRv6](https://github.com/PaddlePaddle/PaddleOCR/blob/main/docs/version3.x/algorithm/PP-OCRv6/PP-OCRv6.md)，默认 Small 随 `rapidocr==3.10.1` 安装，准备好依赖后可断网使用。阅读器不需要这些依赖或权重。将自己的原图、模型和工程保存在仓库之外。

## 从桌面窗口开始

安装带 Tk 的 Python 3.11。从[最新正式版](https://github.com/CyrilPeng/Venera-Next/releases/latest)的附件下载 **Source code (zip)** 并解压，或者检出对应标签。在能看到 `tool` 目录的仓库根目录打开 PowerShell，执行以下三行命令。前两行只需在首次安装或更新依赖时运行，以后在同一目录运行第三行即可。

```powershell
py -3.11 -m venv .venv
.venv\Scripts\python -m pip install -r tool/comic_subtitles/requirements.txt
.venv\Scripts\python tool/comic_subtitles/desktop.py
```

## English quick start

The editor is a separate Windows program with a Chinese interface. To read existing subtitles, use the [reader guide](../../doc/user/comic_subtitles.en.md) instead. Install Python 3.11 with Tk and extract **Source code (zip)** from the [latest release](https://github.com/CyrilPeng/Venera-Next/releases/latest). Open PowerShell in the folder containing `tool` and run the three commands above. Only the last command is needed to reopen the editor.

Start with images or a single-chapter CBZ, or choose **导入 CBZ 内已有字幕** to open the [subtitled sample](../../spec/comic-subtitles/fixtures/mountain-path-0.1.cbz). **本地识字** runs OCR locally. Proofread the text, then choose **导出** to export subtitles or a CBZ. Translation is optional. Review the text and any context before sending them to a service you configure. Images are not sent to the translation service.

## 识字、校对和导出

1. 选原文语言，从图片目录或单章 CBZ 新建工程。若要继续已有工作，选择「打开本机工程」；对已发布的双文件字幕 CBZ，选择「导入 CBZ 内已有字幕」。新建与导入不同：新建会把图片作为新任务，不读取旧字幕。
2. 进入「本地识字」，首次直接用 Small。日漫可选「日文竖列归组」，只利用已有识别框，不另装模型。每页处理后单独保存，随时可以停止，继续时跳过已完成页。可选「本章重点复识」，需先准备 Medium 模型目录。
3. 按 F8 看重点，点局部图放大，再按 Enter 校对。用 Ctrl 多选并「确认所选原文」只确认已经核对的句子。颜色标记和去注音建议不能代替逐页检查。
4. 打开「模型翻译」，选接口，填实际模型 ID、基础地址或完整请求地址与可选密钥。有选中对白时默认只翻译所选句子，否则默认本页。默认仅处理已校对原文、不带前后文或画面备注。先点「预览请求」，逐批核对地址和正文，再点「发送翻译…」并确认。**发送至第三方服务可能产生费用**。关闭会清空密钥；本次校对期间可复用上次预览的接口、地址、模型、目标语言和批大小，不会自动重发。
5. 按 F9 查下一条待审译文，Ctrl+F9 只查**各语言最新候选**中有本地提醒的句子。按 Ctrl+Enter 或点「审校选中对白的译文」。弹窗里 Enter 换行、Ctrl+Enter 确认、Esc 取消。核对数字、术语、照抄原文等提示；日译中还会提示称谓、金额与付款人、禁止或请求许可的语气、额外英文。提醒只做字面匹配，既可能漏报，也可能把「100 万」译成「一百万」标为需核对。没有提醒不表示已审。
6. 「导出」选择新目录保存外挂字幕，或保存为新的带字幕 CBZ。无需翻译也能导出原文。未审原文会随字幕发布；未确认译文和未采用复识候选不发布。建议先核对原文和译文再分享。

**只改一两句：** 选中一句，点「手工译修…」，填目标语言。可直接补译、修改已确认稿，或审校这门语言的待审候选。确认后保存为已审译文，保留旧确认记录；取消不会写入。全程无需联网。若想换模型重译，按 Ctrl 多选本页对白，再打开「模型翻译」，核对范围是「所选」，将「待译及补缺」切换为「重新翻译」。保持前后文为 0，未选句子不会随请求发送。

**找回缺句：** 点击「本章需补译」或按 Shift+F9 跨页查看语言和原因。按翻译范围选择处理方式：

- 「待译及补缺」是默认值，包含从未翻译过的对白和已知缺口，跳过已有候选或确认稿的正常句子。
- 「仅补缺」只补目标语言的已知缺口，例如漏回、重复 ID、无效修订或文本、改原文和拆并后的失效译文。不会把未选过的句子也送出翻译。重译漏句也可用「手工译修」重新确认旧译。
- 「重新翻译」为所选范围内符合条件的原文另取候选，不会替换当前确认稿。上述三种方式都受范围和「仅已校对原文」限制。开启前后文仍可能附带邻句；未知 ID 只计数，不会新增对白。

**中途停止或报错时**，重开工程后填写接口和模型，点「预览续译」。窗口通过预检后、首次发送前就保存清单，首批失败也能恢复。停止只在当前批结束后生效；遇到超时，服务端可能仍在处理，先核对请求记录再决定是否重发。

- 续译沿用保存的范围、目标语言和术语，按当前读序重建前后文，跳过已接收、已拆并或原文、译稿、备注已变化的对白。旧批次在新读序下交错，或开启上下文时两句不连续，都会拆批，请重新检查批数、地址和正文。改动过的句子需另行准备。不会自动扩大到当前页。
- 之前带过画面备注的任务，重新打开窗口后也需要再次勾选才会发送。续译只沿用原清单中仍有效的备注，不会自动加上新备注。预览和发送确认会显示实际附带的备注数量。
- 新任务会在首次发送前替换旧清单。「清除续译清单」会同时取消当前预览，不删除已保存的候选或确认稿。请勿用「重新翻译」代替续译，否则已完成的句子也会再次送出。

**不填密钥试用：** 选择「导入 CBZ 内已有字幕」，打开[《山路》样章](../../spec/comic-subtitles/fixtures/mountain-path-0.1.cbz)，将新工程保存在本地。进入「模型翻译」，选择「整章」、`zh-Hans`，保留「仅已校对原文」和「待译及补缺」。填一个演示模型名，如 `demo`，**只点「预览请求」，不要点「发送翻译」**。前两页各有一句已校对日文，应显示 2 批共 2 句；第三页原文尚未校对。样章已有的 `zh` 和 `zh-Hans` 是不同语言标签，改选 `zh` 不会产生待译批次。切换接口后重新点「预览请求」即可比较四种格式，关闭窗口结束试用。无需模型、密钥或服务。若要从头测试识字，改选「从 CBZ 新建」，不要覆盖原有工程。

## 命令行入门

完成相同的依赖安装后，也可以从命令行运行。编辑器打开期间会锁定本机工程，切回命令行操作同一工程前请先退出编辑器。

```powershell
.venv\Scripts\python tool/comic_subtitles/author.py my-chapter.json init chapter.cbz --language ja
.venv\Scripts\python tool/comic_subtitles/author.py my-chapter.json ocr
.venv\Scripts\python tool/comic_subtitles/author.py my-chapter.json editor
.venv\Scripts\python tool/comic_subtitles/author.py my-chapter.json export revision-1
```

`init` 记录自然排序、页 ID、原始字节摘要及应用 EXIF 后的尺寸。`ocr` 每处理一页便保存工程，重新运行会继续待处理和失败页。用 `ocr --page 2` 重试第二页。`show 2` 显示耗时、状态、方向、置信度和逐框原始文字。无字页也可手工加句。OCR 的输入至多为 2048 × 2048，原始四边形已换算回正向原图。主方向是根据识别框宽高给出的初值。

### 选择 PP-OCRv6 档位

| `ocr --profile` | 检测与识别 ONNX 合计 | 适用情况 |
| --- | ---: | --- |
| `tiny` | 6.32 MB | 资源较紧的中文等任务。**不支持日文**，若选中的待处理页包含日文，整批在开始前中止。 |
| `small`（默认） | 31.16 MB | 中、日文等整章初识。未指定 `--model-dir` 时使用包内模型。 |
| `medium` | 138.75 MB | 重点页或单页复识，支持日文。较慢，结果不一定优于 Small。 |

体积按十进制 MB 计算，不是运行内存。`--language` 标记原文语言，不会自动换模型。对于 RapidOCR 未列出的语言代码，工具会提示核对。旧工程可继续打开，升级时建议重建虚拟环境；不再使用 `--rec-model` 单独替换识别权重。

以下命令联网准备模型，按需选择一条。下载来自 [RapidAI/RapidOCR 的 v3.10.0 ONNX 文件](https://www.modelscope.cn/models/RapidAI/RapidOCR/files)，[ppocr.py](ppocr.py) 固定文件名和 SHA-256。已有文件会先校验，缺失的文件下载到临时位置，通过校验才安装；下载中断后重跑会复用已校验的完整文件。若已有文件摘要不符，请先移走该文件再重试。

```powershell
.venv\Scripts\python tool/comic_subtitles/ppocr.py medium --model-dir models
.venv\Scripts\python tool/comic_subtitles/ppocr.py tiny --model-dir models
```

也可离线复制 `PP-OCRv6_det_medium.onnx` 和 `PP-OCRv6_rec_medium.onnx` 到同一目录，其他档位替换文件名末尾的 `medium`。`ocr` 使用内嵌字典，不调用其他方向分类模型，不联网补文件，不混用档位。工程按页记录所用权重的摘要。

### 日漫分组与重点复识

默认保留逐框结果。日漫先试 `--vertical-groups`：把起点、宽度、重叠和间距都合适的相邻竖列从右向左拼接。邻接有歧义、列间有其他文字或合并区会包住另一处候选时，不强行合并。混合章节只对日文页生效。**这不是分镜排序**，组放在最早一列原来的列表位置，仍需看图复核读序、注音和跨格对白。

下例接在 `init` 之后，替代入门示例中的 `ocr`。第二行需要先准备 Medium；初识和复识建议使用相同分组方式。

```powershell
.venv\Scripts\python tool/comic_subtitles/author.py my-chapter.json ocr --vertical-groups
.venv\Scripts\python tool/comic_subtitles/author.py my-chapter.json ocr --recheck --model-dir models --vertical-groups
```

**误并时**，在本机初识工程选中未审、无译文的归组草稿，不拖框，点「拆分对白」确认拆回原列。也可以执行 `edit` 操作 `{"op":"ungroup","id":"原对白ID"}`。各列恢复各自的区域、原文和识别框引用，保留拆分记录，仍须分别校对。已校对或有译文的对白用常规拖框拆分。归组选择不写入交换标准。

如已自行准备并核实授权的 RT-DETR 漫画区域分组器，可改用 `--comic-detector 路径.onnx`，不能同时开启竖列归组。它只估计区域，不参与文字识别。仅当原始框至少 60% 落入唯一一个区域才归组。无需为默认流程安装或下载此模型。

`--recheck` 默认用 Medium，仅对有未校对重点的页生成独立候选。数字、任一框置信度低于 0.85 或竖排疑似注音都会提示。初识与复识只有在区域双向覆盖率都至少 60% 且唯一匹配时，才会显示「复识数字或单位不一致」；比较数字顺序、数量级和常见金额、百分比、年龄、时间、剂量单位，忽略全半角、规范千分位和万／萬等形式差异。金额等值改写、漏检单位和数字以汉字写出仍需人工看图。重复执行时仅补缺和重试失败页，跳过已有候选（含未检出文字），不会改写原稿。要主动更新某页候选，用 `--page 2 --redo` 替换 `--recheck` 并保留模型参数。单页复识失败时保留此前成功的候选，失败原因保存在 `ocrCandidateError`。未采用的复识候选不会导出。

### 原文校对

校对窗口以橙框显示识别结果、蓝框标出对白和读序。点击气泡或列表可定位到原图局部，对照原文、复识和译文。按 F8 跨页跳到下一处重点，双击或按 Enter 校对。复识框与选中区域互相覆盖至少 60% 且只有一个匹配时，窗口预选该候选，仍需手动确认。重点提示不代替通读，尤其注意漏字和气泡顺序。

「去注音建议」只针对日文竖排的首版未校对原文。独立假名框须比正文窄、字距更小，且只能对应紧邻的一个汉字列。点按后对照原图，修改或取消建议，确认后才更新本句。原始识别框不会删除。

拖框可加句、调整区域或指定拆分边界。切换选中项、翻页或按 Esc 会清除草稿框。按 Ctrl 选择多句后可合并，修改文字会沿用对白 ID。每次保存同步保留原始框、原文修订以及拆并前的对白。

把开关、网点等误识别加入「排除未校对误识别」，或使用 `{"op":"ignore","ids":["误识别ID"]}`。只允许排除未校对、没有译文和拆并历史的初始候选。已排除的候选不参与翻译、搜索和显示，原始框仍在公开清单中。本地工程用「恢复上次排除」或 `{"op":"restore"}` 逐组撤销，重新导入发布包不能恢复排除操作。

也可以用 `edit 1 operations.json` 一次应用一页的操作，文件内容为 JSON 数组。`show 1` 可查实际 ID。

在已校对的页上运行 `ocr --page 1 --redo` 可生成一次新的识字候选。窗口中选中原对白及候选，点击「采用识字候选」并确认后，修改会沿用原 ID 和原区域。未选对白时可采用候选作为新增对白。`show 1` 可查看本次重识别的模型、耗时、原始框或失败原因。

```json
[
  {"op":"edit","id":"原对白ID","text":"山の","direction":"vertical-rl"},
  {"op":"merge","ids":["原对白ID","下一句ID"],"text":"山の下"}
]
```

`order` 的 `ids` 列出全页读序。`split` 的 `id` 为原对白，`parts` 逐项提供 `text` 与 `[左,上,右,下]` 的 `area`。`add` 同样接受文字和区域。混合语言章可用 `{"op":"language","language":"zh"}` 调整单页原文语言。

每次 `export` 使用新目录，发布完整的 `book.acbf` 和 `book.pages.json` 后再切换手机上的挂载。修订目录可独立发送，作者继续在本机工程中校对。

## 翻译与审校

### 模型与接入地址

翻译只对接外部文本服务，不下载或运行本地翻译大模型。`--model` 填实际模型 ID。`--base-url` 填带版本的基础地址，例如 `https://gateway.example/v1`，工具会按协议补上路径；`--endpoint` 则直接填完整 POST 地址，两者互斥。省略时使用下表默认地址。仅支持 HTTPS 或回环地址的 HTTP，拒绝 URL 用户信息、查询串、片段及重定向。不支持流式回包。服务需能按要求返回带批次及逐句 ID 的 JSON。

| `--provider` | 接口与默认地址 | 仅官方地址默认读取的密钥变量 | 鉴权 |
| --- | --- | --- | --- |
| `openai`（默认） | [Chat Completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create) · `https://api.openai.com/v1/chat/completions` | `SUBTITLE_TRANSLATION_KEY` | Bearer |
| `responses` | [OpenAI Responses](https://developers.openai.com/api/reference/resources/responses/methods/create) · `https://api.openai.com/v1/responses` | `SUBTITLE_RESPONSES_KEY` | Bearer |
| `anthropic` | [Anthropic Messages](https://platform.claude.com/docs/en/api/messages/create) · `https://api.anthropic.com/v1/messages` | `SUBTITLE_ANTHROPIC_KEY` | `x-api-key`；版本 `2023-06-01` |
| `gemini` | [Gemini generateContent](https://ai.google.dev/api/generate-content) · `https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent` | `SUBTITLE_GEMINI_KEY` | `x-goog-api-key` |

Gemini 的模型名不含 `models/` 前缀。地址中的 `{model}` 会在预览前替换，也可直接填写以 `/实际模型名:generateContent` 结尾的地址。授权时使用预览里已替换的完整地址。Responses 请求设置 `store: false`，服务商的数据留存政策仍需另行确认。

密钥只放在请求头，界面不读取环境变量。切换协议、地址或地址类型会清空密钥、撤销备注授权和待发送预览。切换协议时，自定义基础地址保留并按新协议补路径，自定义完整地址清空，请重新核对。

命令行只在最终地址与该协议官方默认地址完全相同时默认读取上表变量。自定义网关默认不带密钥；需要时用 `--key-env 变量名` 指定专用环境变量，或用 `--no-key` 显式禁止读取和发送密钥。**密钥值不要填在命令行、模型名、地址或工程中。**

### 网关试译与用量

选择 OpenAI 兼容接口，地址类型选「基础地址」，填已有网关的地址和模型名。仅当网关明确允许无密钥请求时才留空。**回环网关也可能向上游转发文字或产生费用。** 建议先试 2～4 句，预览实际地址和正文。网络操作超时默认 90 秒，窗口和 CLI `--timeout` 可设为 10～900 秒。超时或截断后先查网关记录，再考虑调长超时或减小批次，避免重复发送。

「紧凑模式」（CLI：预览与发送时都加 `--compact`）减少内层 JSON 空白，用 `L1`、`L2` 等批内短编号代替对白 ID；若与原 ID 撞名就增加前缀。32 位十六进制批次号按标准 UUID 分组，保留全部位数。只接受与请求完全相同的批次号，按编号还原原始 ID 后再核对修订，绝不按回包顺序猜测。该开关只影响模型请求，不改工程中的对白身份、译者使用的请求文件或发布格式。切换后必须重新预览，窗口有未完成批次时会记住上次发送的模式。

「仅本批命中词」（CLI：`prepare --glossary terms.json --matching-terms`）只带出在本批待译原句中出现的词条。按完整字串区分大小写，不自动处理异体字或变形。只出现在前后文或其他批次的术语不会作为词条发送；开启前后文仍会发出相应的上下文文字。续译沿用准备时的词条。关闭时使用整份术语表。筛选能减少无关词条，但不能防止模型凭空补名；日译中审校遇到可疑的新增称谓时会提示核对。

「画面备注」由作者在原图旁对**当前已确认原文**写下可核实的说话对象、动作或不确定事实。最多 256 字，清空并确认可移除。改原文、改框、拆分或合并后备注失效。命令行可用 `{"op":"note","id":"对白ID","revision":1,"text":"护士在请医生帮忙"}`，修订号以 `show` 为准。不要把推测写成事实，仍须对照原图审校。

默认不发送备注。勾选「附带画面备注」后，备注只附在对应待译行的 `note` 字段，不放入相邻句的上下文。**模型能看到同一批次中的所有文字**，要求严格隔离时请单句发送并关闭上下文。关闭窗口或切换地址后需要重新勾选。已准备的请求文件、本机批次与断点可能包含旧备注，移除当前备注不会清除已发送的记录。外挂字幕和双语审校表不包含备注字段。

任务结束时，窗口显示**本次已保存批次**的耗时、服务返回的输入和输出 token 数。运行 `python tool/comic_subtitles/author.py my-chapter.json usage` 可按协议和模型汇总本机工程；同一协议下的同名模型会合并，不按服务地址区分。`reportedBatches / savedBatches` 是有用量记录的批次占比；没有报告不代表免费。命令只读本机记录，不联网。

- `inputTokens`、`outputTokens` 已包含相应子项。`cachedInputTokens`、`cacheWriteTokens`、`reasoningTokens` 是其中的缓存命中、缓存写入、推理用量，不能再加一遍。子项仅在有用量的各批都报告时汇总。
- 计费按提供方的具体单价和规则计算。不考虑缓存优惠和阶梯价时，估算额 =（输入 token × 每百万输入价 + 输出 token × 每百万输出价）÷ 1,000,000。模型拒答、错批次、网络中断或本机保存失败也可能计费；未保存的请求不计入工程汇总，若收到有效用量会在中断提示中单列。**统计不能代替账单。**

用量字段参考：[Chat Completions](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create/) · [Responses](https://developers.openai.com/api/reference/resources/responses/methods/retrieve) · [Anthropic 缓存口径](https://platform.claude.com/docs/en/api/rate-limits#cache-aware-itpm) · [Gemini UsageMetadata](https://ai.google.dev/api/generate-content#usagemetadata)。

### 逐批预览、发送与续跑

下面以现有的、信任本机回环且无需密钥的 Chat Completions 网关为例。请替换端口和模型名。以下准备、预览均不联网。

```powershell
$python = '.venv\Scripts\python.exe'
$author = 'tool/comic_subtitles/author.py'
$base = 'http://127.0.0.1:8000/v1'
$model = 'custom/example'
& $python $author my-chapter.json prepare zh-Hans requests.json --reviewed-only --batch-size 8 --context 2
& $python $author my-chapter.json send-file requests.json --model $model --base-url $base --no-key
```

核对接收方、正文和计费后才执行发送。`--allow-endpoint` 必须是预览的最终地址，不是基础地址：

```powershell
& $python $author my-chapter.json send-file requests.json --model $model --base-url $base --no-key --allow-endpoint "$base/chat/completions"
& $python $author my-chapter.json review-sheet zh-Hans review.json
```

同一个请求文件也可在发送前切换到其他接口预览，例如 `send-file requests.json --provider responses --model 实际模型名`。只发一个批次用 `send 批次ID` 替代 `send-file requests.json`。其余选项相同。所有命令接在 `python tool/comic_subtitles/author.py my-chapter.json` 后。

- `prepare` 按页和读序准备译稿。`--page 2` 指定单页，配合 `--dialogue 对白ID` 只处理指定的句子（可重复传入，ID 用 `show 2` 查看）。`--reviewed-only` 限已校对原文，`--batch-size` 取 1～24，默认 24；`--glossary terms.json` 附上术语表，例如 `{"山道":"山路"}`；`--include-notes` 只附带目标对白当前有效的画面备注。命令行默认包含未校对原文，窗口默认不含。
- `--context 2` 每批前后各取至多两句，允许 0～4，默认 0。最多各跨相邻一页且原文语言相同。只附已校对原文和本次原文修订的已确认译文，各最多 256 字符。即使指定单页，也可能带相邻页文字。不会给服务发送上下文 ID、页面路径、图片或坐标。
- `send-file` 只接受与本机工程匹配的请求，使用前不要修改。每批成功后保存，停止或服务中断后用同一文件重跑，跳过已收回的批次。原文、上下文或待译句的译文版本已变化时请重新准备请求；例如，另一份请求已收回第一页，旧文件会在发送前停止。目标语言按已有大小写拼写复用，`zh-Hans` 和 `zh-hans` 不会重复翻译。接口拒答、明确截断、回错批次或目标语言、整批无可用结果时停止，避免继续付费。**不会自动重试**；网络中断时服务端仍可能已计费。
- 部分回包有漏句、重复、未知或过期 ID 时，先保存其余有效候选并停止后续批次；续译预览会把仍需处理的行重建为新批次，显示已接收、原文变化、译稿变化或画面备注变化的跳过原因。只修复已知缺口用 `prepare zh-Hans 补缺.json --reviewed-only --gaps-only`。省略 `--gaps-only` 还会包含从未请求过的句子。`--redo` 为整个选定范围生成新候选，不能和 `--gaps-only` 合用。旧确认稿在新候选审校前仍有效。回包过长时减小每批句数。
- 也可以将 `prepare` 生成的 JSON 交给译者，用 `receive reply.json` 收回单批对象，保留 `batch`、`target`、`items`，每项保持 `id` 与整数 `revision`，把 `text` 改为译文，不要返回上下文。用 `approve 页码 对白ID 批次ID --text "审校后的译文"` 或下述审校表确认。

### 整章双语审校

1. 收到回包后用 `review-sheet zh-Hans review.json` 导出按页和读序排列的最新待审译文。`source` 是原文，`previous` 是本次修订已有的确认译文，`candidate` 是新候选。可加 `--hints-only` 仅导出触发本地提醒的行及 `hints` 理由；与 `--all-candidates` 同用时逐份筛选。没有提醒的句子也需审校。
2. 仅修改 `text`，逐行核对后将要采用的行设为 `"confirm": true`。不确认的行保持 `false`。不要改动其他字段。
3. `apply-review review.json` 校验所有勾选行，再一次保存。工程、修订、原文或候选不符，重复确认或空译文都会阻止写入。分次处理时重新导出新表，旧表不会覆盖已经确认的稿件。审校表不含图片或本机路径，不写进 CBZ。

### 比较候选和修稿量

同一原文可用不同模型依次重译：收到第一次候选后，选中原句，切换为「重新翻译」，切换模型并重新预览。待审期间仍发布现有确认稿。F9 定位待审句，Ctrl+Enter 默认审校最新候选；若要看全部译法，点「比较候选…」，核对各自的模型、批次、本句是否附带备注、复核提醒、原文和旧确认稿。选择一份、修改并确认后才关闭本句同语的其他候选。也可「保留已确认稿…」关闭本轮候选，不新增译文修订。

命令行用 `review-sheet zh-Hans all.json --all-candidates` 列出各候选及模型名，同一句最多勾选一行。新增候选后，旧表不能再确认该句，请重新导出。保留旧稿可用 `approve 页码 对白ID 最新待审批次ID --keep-previous`。 对已有部分模型回包的批次，用 `receive` 手工补交的行会标为手工补录，不计入模型采用量。

点「审校统计…」或运行 `review-stats`，按协议、模型、目标语言、是否紧凑、该批是否带过备注分组。原样采用（`unchanged`）与修改后采用（`edited`）逐字比较，哪怕只改标点也算修改。其余分为未选用（`notSelected`）和待审（`pending`）。只统计现存对白的当前原文修订中带模型记录的候选；同句多次重译可计多份，未收回、手工补译、导入的确认稿不计入。未选用不等于误译，数字不能当作准确率或人工耗时。

## 重新编辑与 CBZ

`pack chapter.cbz` 逐页复制原图并将 0.1 字幕放进归档。`pack clean.cbz --plain` 导出纯图片。建立新工程时使用 `python tool/comic_subtitles/author.py restored.json import chapter.cbz`。只有外挂文件时，把原图目录或 CBZ 作为输入并加 `--revision 字幕目录`。同语的不同译本可用 `en`、`en-x-poetic` 区分。发布清单包含原始识别框、校对文本、已确认的翻译修订和拆并记录，发送前可直接查看 JSON。

在应用内导入此单章 CBZ 后，从「本章字幕」→「管理本章字幕」点「载入归档内的字幕」并保存。在同一面板可将已核验的整章导出为带字幕 CBZ。书库的普通 CBZ 导出入口用于分享原图。

阅读时，译文按气泡大小换行，空间不足或跨中缝时显示标记。「显示字幕」旁的气泡按钮可在本次阅读中切换为「仅显示字幕标记」。点击对白区域可滚动查看完整文字，双语搜索和定位仍可用。

双向验证命令为 `python tool/comic_subtitles/interop.py`，运行前需安装 Pillow 并在项目根目录运行 `flutter pub get`。单独维护的格式正文与离线样例见[规范目录](../../spec/comic-subtitles/README.md)。
