# 漫画源编写指南

[English](comic_source.en.md) · [JavaScript API](js.zh.md) · [本地调试](../development/source_debugging.zh.md) · [返回 README](../../README.md#漫画源开发)

本文以当前仓库中的 [JS 运行时](../../assets/init.js)、[源解析器](../../lib/features/comic_source/parser.dart) 和[数据模型](../../lib/features/comic_source/models.dart)为准，说明怎样编写、调试和发布一个源。示例只使用虚构地址，不是可用的漫画源或源推荐。

VeneraNext 保留 Venera 的扩展接口；不同版本的管理界面和运行时细节可能有差异。多仓库、统一“添加来源”和新的重载流程已随 v1.17.0 发布；旧版本入口以对应标签文档为准。

## 阅读路线

1. 先运行最小结构，打通搜索 → 详情 → 章节图片。
2. 核对 ID、返回类型、章节顺序和图片请求。
3. 按需加入探索、分类、账号、网络收藏、评论与设置。
4. 用本地调试验证，再通过脚本链接或仓库目录分发。

## 1. 脚本与最小示例

扩展是一个 UTF-8 `.js` 文件，声明一个继承 `ComicSource` 的入口类。使用类字段与箭头函数定义回调，可在回调中通过 `this` 访问源实例。不要使用 `import`、`export`、`require` 或依赖浏览器页面的全局变量；这不是 Node.js 或完整浏览器环境。

| 字段 | 规则 |
|---|---|
| `name` | 非空展示名称 |
| `key` | 稳定且唯一；匹配 `^[a-zA-Z_][a-zA-Z0-9_]*$`，发布后不要随意更改 |
| `version` | 源版本字符串，使用三段数字，如 `1.0.0`；后缀比较规则见发布章节 |
| `minAppVersion` | 显式填写实际验证过的最低应用版本，如 `1.16.0`；基类默认空字符串不是有效版本 |
| `url` | 源脚本的原始 HTTP(S) 下载地址；没有分发地址时可留空，不能填写 GitHub 文件展示页或源列表地址 |
| `init()` | 可选初始化；保持简短，不在这里加载整站内容 |

入口类至少声明有效的基本信息；要让用户能打开和阅读漫画，还需实现 `comic.loadInfo`、`comic.loadEp`，并提供搜索、探索、分类或链接等访问入口。未实现的可选能力应省略，不要保留空函数伪装成支持。

完整模板：[minimal_source.js](../examples/minimal_source.js)。它使用虚构 JSON 服务演示请求、搜索、详情、章节、图片请求头和标签跳转。原样导入只能检查脚本结构，真实内容加载需替换域名、路径与字段映射。其示例接口约定是：

| 请求 | 示例响应形状 |
|---|---|
| `GET /api/search?q=...&page=1` | `{items: [{id, title, author, cover, tags}], totalPages: 1}` |
| `GET /api/comics/demo` | `{title, author, cover, description, updatedOn: "2026-09-01", chapters: [{id: "1", title: "第 1 章"}]}` |
| `GET /api/comics/demo/chapters/1` | `{images: ["https://example.invalid/images/1.jpg"]}` |

最核心的结构如下（静态数据用于说明返回契约）：

```javascript
class MinimalSource extends ComicSource {
    name = "Minimal Example";
    key = "minimal_example";
    version = "1.0.0";
    minAppVersion = "1.16.0";
    url = "";

    search = {
        optionList: [],
        load: async (keyword, options, page) => ({
            comics: page === 1 ? [
                new Comic({
                    id: "demo",
                    title: "Demo",
                    cover: "https://example.invalid/cover.jpg"
                })
            ] : [],
            maxPage: 1
        })
    };

    comic = {
        loadInfo: async id => new ComicDetails({
            title: "Demo",
            cover: "https://example.invalid/cover.jpg",
            tags: { author: ["Example Author"] },
            chapters: { ep_1: "Chapter 1", ep_2: "Chapter 2" },
            updateTime: "2026-09-01"
        }),
        loadEp: async (comicId, epId) => ({
            images: ["https://example.invalid/" + epId + "/1.jpg"]
        })
    };
}
```

无需自己注册 `ComicSource.sources`，应用会在安装/加载时完成注册。

## 2. 数据与章节规则

### 漫画列表和详情

可使用 `new Comic({...})`、`new ComicDetails({...})`，或返回同形状的普通对象。使用字符串键、数组和明确的基本类型；不要依赖 JS 原生 `Map`/`Set` 或任意类实例跨桥接转换。

| 数据 | 主要字段 |
|---|---|
| `Comic` 列表项 | `id: string`、`title: string`、`cover: string`；可选 `subtitle`、`tags: string[]`、`description`、`language`、`stars`、`maxPage`、`favoriteId` |
| `ComicDetails` 详情 | 必填 `title: string`、`cover: string`、`tags: {命名空间: string[]}`，没有标签时用 `{}`；`chapters` 可为 null，可选 `subtitle`、`description`、`updateTime`、`uploadTime`、`url` |
| 详情中的可选能力数据 | `thumbnails: string[]`、`recommend: Comic[]`、`comments: Comment[]`、`isFavorite`、`isLiked`、`likesCount`、`commentCount`、`subId`、`uploader`、`stars`、`maxPage` |
| 章节图片 | `comic.loadEp(comicId, epId)` 返回 `{images: string[]}`，不能直接返回数组或 `{images: [{url: ...}]}` |

`Comic.tags` 是数组，`ComicDetails.tags` 是按命名空间分组的对象。列表和详情的 `stars` 都是 0～5；`comic.starRating` 收到的评分参数则是 0～10。统一使用 `subtitle`：列表和 `new ComicDetails(...)` 构造函数兼容 `subTitle` 别名，但直接返回详情普通对象时不转换该别名。详情的漫画 ID 和源标识由调用参数补入。

ID 应在搜索、详情、收藏、下载和历史中保持一致。URL 签名或访问令牌变化不应导致漫画 ID、章节 ID 随之改变。

### 章节与阅读顺序

无分章作品使用 `chapters: null`，`loadEp` 应能处理 `epId == null`。空对象或空数组表示空目录，不代表无分章作品。

宿主保留源给出的组顺序、章节顺序和稳定 ID，不按标题或 ID 猜测排序。普通目录可以直接传入：

```javascript
chapters: [
    { id: "20", title: "开篇" },
    { id: "3", title: "续篇" }
]
```

分组目录使用组名和有序章节数组：

```javascript
chapters: [
    { title: "正篇", chapters: [
        { id: "20", title: "开篇" },
        { id: "3", title: "续篇" }
    ] },
    { title: "番外", chapters: [
        { id: "extra", title: "番外" }
    ] }
]
```

- `id` 是非空字符串，`title` 是字符串；组名须非空且互不重复，同一组内章节 ID 不可重复。一个 ID 应稳定地指向同一章，不能随目录位置或签名 URL 改变。
- 不混用普通章节条目与分组条目。总章节数最多 100,000，组数最多 10,000；ID 长度最多 8,192，章节标题和组名长度最多 65,536，均按 JavaScript `String.length` 计数。无效条目会使本次读取失败，宿主不静默丢弃或重排。
- 数组的顺序也会保留在本地目录序列化中。整数形式的 ID 无需加前缀或重新编号；旧的 `{id: title}` 和 `{group: {id: title}}` 对象格式继续兼容，但整数对象键会先被 JavaScript 按数值枚举，宿主无法还原此前的插入顺序。
- 阅读器按源的顺序执行上一章、下一章、自动跨章和瀑布流衔接。目录的正序／倒序选择只反转展示，不改变底层阅读顺序；源不必配合这个显示偏好反转数据。
- 图片数组同样由源给出阅读顺序；`loadEp` 仅返回当前章，不把下一章图片混入当前章。
- 请求可能并发执行。使用回调的 `comicId`、`epId`，不以“当前漫画／当前章节”的全局变量传递请求状态。

既有源改为数组时保留原来的章节 ID，并核对已保存的历史续读和离线下载。源负责选择正确的阅读序列，宿主不无条件反转站点数据，也不按章节标题重新编号。

双页拆分、夜间调光、墨水屏刷新和自动阅读由阅读器负责；原图比例识别无需源声明阅读模式。

### 追更日期与作者标签

追更调用 `comic.loadInfo`，读取 `updateTime`，或在该字段缺失时读取 `更新`、`最後更新`、`最后更新`、`update`、`last update` 命名空间的首个标签。

日期请返回 `YYYY-MM-DD`，也接受日期后接空格与时间；不要返回时间戳、相对时间或带 `T` 的 ISO 时间字符串。当前逻辑按日期比较，因此同一天内多次更新不能靠不同时间区分。不要用“本次请求时间”伪造更新日期；没有可靠日期时省略，单纯章节数量变化不会自动代替日期判断。

作者标签可使用 `author`、`authors`、`artist`、`artists`、`作者` 或 `画师`。配合 `comic.onClickTag`，用户可把作者/标签搜索保存为快捷方式。

## 3. 搜索、探索与分类

### 分页契约

下面的参数顺序是 **JavaScript 扩展接口**，不要照抄 Dart 内部类型的参数顺序。

| 回调 | 返回值 |
|---|---|
| `search.load(keyword, options, page)` | `{comics: Comic[], maxPage: number}` |
| `search.loadNext(keyword, options, next)` | `{comics: Comic[], next: string或null}` |
| `explore[i].load(page)`，类型为 `multiPageComicList` | `{comics: Comic[], maxPage: number}` |
| `explore[i].loadNext(next)`，同上 | `{comics: Comic[], next: string或null}` |
| `categoryComics.load(category, param, options, page)` | `{comics: Comic[], maxPage: number}` |
| `categoryComics.ranking.load(option, page)` | `{comics: Comic[], maxPage: number}` |
| `categoryComics.ranking.loadWithNext(option, next)` | `{comics: Comic[], next: string或null}` |

页码从 1 开始；游标首次为 `null`，没有下一页时也返回 `next: null`。不要把游标接口写成返回 `maxPage`。搜索、分页探索与排行同时实现两种方式时，页码回调优先；一般只实现一种。

`search.optionList` 中每项使用 `{label, type, options, default}`，选项文本为 `"值-显示名称"`。类型为 `select`、`multi-select` 或 `dropdown`；多选传入 JSON 数组字符串，未选中的下拉项可为 `null`。

源需要按自己的接口筛选标签时，可以显式声明一个自由输入项：

```javascript
{ label: "标签", type: "tag-input", field: "tags", default: "" }
```

`field` 是该漫画源内部稳定且唯一的非空字段名。输入值默认为空，或使用源声明的字符串 `default`。提交单源搜索后，应用在本机按源编号和字段名记住输入。聚合搜索及其展开页初始使用源的默认值。确认筛选时只保存用户改动过的标签（包括主动清空），取消或只调整其他选项不会覆盖已保存的标签。缺少标签名、字段名或字段名重复的输入项不显示，对应参数保留为空字符串，其他选项的位置不变。

应用只把用户输入的原字符串按该项位置传给 `search.load`／`search.loadNext`，不会内置标签、翻译标签或根据已加载结果做本地假过滤；没有 `tag-input` 和 `field` 声明的源不会显示标签输入框。多个标签的分隔符、命名空间和匹配规则均由源定义。标签建议功能仍可通过 `search.enableTagsSuggestions` 与同步回调 `onTagSuggestionSelected(namespace, tag)` 单独提供。

### 探索页

`explore` 是数组，每项的 `title` 应唯一：

- `multiPageComicList`：使用上表的页码或游标接口。
- `multiPartPage`：`load()` 返回 `[{title, comics: Comic[], viewMore}]`；`viewMore` 使用下文的跳转目标。
- `mixed`：`load(index)` 从 0 开始，返回 `{data: [...], maxPage?}`；`data` 中可放漫画数组或 `{title, comics}` 分块。当前混合页不会把 `viewMore` 对象转换为跳转目标，请省略该字段；需要“更多”跳转时使用 `multiPartPage`。
- 旧的 `singlePageWithMultiPart` 仍支持，返回 `{分区名: Comic[]}`；新扩展建议用 `multiPartPage`。

### 分类与跳转

`category` 使用 `title`、`parts` 与可选 `enableRankingPage`。静态分类示例：

```javascript
category = {
    title: "Example categories",
    parts: [{
        name: "Genres",
        type: "fixed",
        categories: [{
            label: "Adventure",
            target: {
                page: "category",
                attributes: { category: "Adventure", param: "adventure" }
            }
        }]
    }],
    enableRankingPage: false
};
```

将这个字段放进源类中。分类分块支持 `fixed`、`random`（带 `randomNumber`）、`dynamic`（用同步 `loader()` 返回 `[{label, target}]`）。旧格式的字符串 `categories` 搭配 `itemType`、`categoryParams` 或 `groupParam` 仍支持。不要给静态分块返回空 `categories` 数组。

`categoryComics.optionList` 提供筛选；也可通过异步 `optionLoader(category, param)` 返回筛选项。每项包含 `label`、`options: ["值-显示名称"]`，可用 `showWhen`/`notShowWhen` 按分类名称控制显示。排行还需配置 `categoryComics.ranking.options`。

推荐跳转格式：

```javascript
({ page: "search", attributes: { text: "author:Example", options: [] } });
({ page: "category", attributes: { category: "Adventure", param: "adventure" } });
```

`comic.onClickTag(namespace, tag)` 必须同步返回目标对象或 `null`。旧的 `{action, keyword, param}` 仍兼容。链接识别使用 `comic.link = {domains: ["example.invalid"], linkToId: url => ...}`，其中 `linkToId` 同步返回 ID 或 `null`；`comic.idMatch` 是可选的正则字符串。

## 4. 图片加载

`loadEp` 的每个字符串可以是图片 URL，也可以是由 `onImageLoad` 解析的稳定 image key。默认按 GET 下载；需额外请求头或签名地址时返回普通配置对象：

```javascript
onImageLoad: (imageKey, comicId, epId) => ({
    url: imageKey,
    headers: { "Referer": "https://example.invalid/" }
})
```

此片段放入 `comic` 对象。配置支持 `url`、`method`、`data`、`headers`、`onResponse`、`modifyImage`、`onLoadFailed`，完整契约见 [JavaScript API](js.zh.md#图片处理)。

- `comic.onImageLoad` 可以异步返回配置；**`comic.onThumbnailLoad` 当前必须同步返回配置**，不能声明为 `async`。
- 封面/缩略图不自动继承正文请求头，需单独实现 `onThumbnailLoad`。
- `onResponse(bytes)` 处理响应字节；`modifyImage` 是另一个引擎中执行的图片处理脚本字符串。
- `onLoadFailed()` 用于正文图片与缩略图的有限失败恢复，返回新的加载配置；缩略图不支持 `modifyImage`。
- 每次缩略图下载或封面刷新最多追加两次恢复；返回新配置时可继续带上 `onLoadFailed`，返回 `null` 或非配置结果则停止本轮恢复。它处理下载及 `onResponse` 阶段的失败，不包含后续 Flutter 解码错误。取消、资源收尾及缓存写入失败不调用此钩子。
- `comic.loadThumbnails(id, next)` 返回 `{thumbnails: string[], next}`，与负责请求配置的 `onThumbnailLoad` 不是同一个接口。裁剪缩略图可使用 `url@x=起点-终点&y=起点-终点`。

扩展只提供图片信息，让应用负责下载、缓存和预加载；不要在详情加载时把整本漫画下载进内存。

## 5. 账号、网络收藏与互动

### 账号

当前版本会等待 `login`、`logout` 和 `loginWithWebview.onLoginSuccess` 返回的 Promise 真正完成，忽略并释放普通返回值；失败应抛错或拒绝 Promise。登录 UI 等待凭据保存，认证成功后的文件保存重试不会重新认证。网页登录捕获 Cookie/localStorage 后再保存并等待成功回调，保存重试复用该次捕获；替换或卸载后的旧实例不能继续修改新源。

`account` 可按需包含：

| 成员 | 契约 |
|---|---|
| `login(account, password)` | 异步登录；失败必须抛出错误，普通返回值（包括 false）不会自动视为失败 |
| `logout()` | 清理源自己的登录数据和 Cookie |
| `loginWithWebview` | `{url, checkStatus(url, title), onLoginSuccess?}`；状态判断与成功回调为同步函数 |
| `loginWithCookies` | `{fields: string[], validate(values)}`；按字段顺序接收值，校验前由源设置 Cookie，返回布尔值或 Promise |
| `registerWebsite` | 可选注册页 URL |

同时提供 `login` 和 Cookie 登录时，账号密码登录优先。源数据通过 `this.loadData/saveData/deleteData` 保存，设置通过 `this.loadSetting` 读取；不要把真实账号或 Cookie 写进分发脚本。

### 网络收藏

本地收藏、稍后阅读和追更由应用维护。只有站点提供账号收藏时才实现 `favorites`：

| 成员 | 契约 |
|---|---|
| `multiFolder` | 必填布尔值，是否支持多个网络收藏夹 |
| `addOrDelFavorite(comicId, folderId, isAdding)` | 添加/移除收藏；当前桥接只传这三个参数，不传旧文档中的第四个 `favoriteId` |
| `loadComics(page, folder)` | 返回 `{comics, maxPage}`；单收藏夹的 `folder` 可为 null |
| `loadNext(next, folder)` | 游标方式，返回 `{comics, next}`；建议与页码方式二选一 |
| `loadFolders(comicId)` | 多收藏夹时返回 `{folders: {id: name}, favorited: string[]}`；传入漫画 ID 时标出其所在收藏夹 |
| `addFolder(name)`、`deleteFolder(folderId)` | 可选，异步完成操作，失败抛出错误 |
| `isOldToNewSort`、`singleFolderForSingleComic` | 可选布尔值，声明排序方向及单漫画是否限一个收藏夹 |

收藏请求需处于已登录状态。抛出包含 `Login expired` 的错误会触发应用尝试重新登录并重做一次相应操作；其他错误直接显示失败。

### 评论、评分与归档

以下成员均放在 `comic` 中，加载/提交函数可以返回 Promise：

| 回调 | 返回值或含义 |
|---|---|
| `loadComments(comicId, subId, page, replyTo)` | `{comments: Comment[], maxPage?}` |
| `sendComment(comicId, subId, content, replyTo)` | 提交评论或回复，失败抛错 |
| `loadChapterComments(comicId, epId, page, replyTo)` | `{comments: Comment[], maxPage?}`；章节评论用于阅读器 |
| `sendChapterComment(comicId, epId, content, replyTo)` | 提交章节评论或回复 |
| `likeComic(id, isLike)`、`likeComment(comicId, subId, commentId, isLike)` | 点赞/取消点赞 |
| `voteComment(id, subId, commentId, isUp, isCancel)` | 返回新的数值分数 |
| `starRating(id, rating)` | 接收 0～10 的评分；详情展示的 `stars` 为 0～5 |
| `archive.getArchives(comicId)` | `[{id: string, title: string, description: string}]` |
| `archive.getDownloadUrl(comicId, archiveId)` | 返回非空下载 URL 字符串，不是 `{url: ...}` |

`Comment` 提供 `userName`、`content`，可选 `avatar`、`time`、`id`、`replyCount`、`isLiked`、`score`、`voteStatus`（1/0/-1）。章节评论回复按钮需同时有 `id` 和 `replyCount`。发送评论接口的 `content` 参数仍是用户输入的字符串。

`content` 可以继续传旧字符串，也可使用以下有序内容块。

```javascript
new Comment({
    userName: "Reader",
    content: [
        { type: "text", text: "前一段文字" },
        { type: "image", url: "https://example.invalid/comment.png", alt: "评论配图" },
        { type: "text", text: "后一段文字" },
        { type: "break" },
        { type: "text", text: "来源", link: "https://example.invalid/book" },
        { type: "spoiler", children: [
            { type: "text", text: "剧透内容" }
        ] }
    ]
})
```

| 类型 | 字段与呈现 |
| --- | --- |
| `text` | 必填字符串 `text`，可选 `link`；文字原样显示，相邻文本片段连在一起，不自动解析 HTML 或链接。 |
| `image` | 必填 `url`，可选 `alt`、`link`；图片在原位置单独展示。有 `link` 时打开目标链接，否则进入可关闭、可缩放的图片预览。 |
| `break` | 插入换行，不需要其他字段。 |
| `spoiler` | 必填内容块数组 `children`；可选布尔 `inline`、`mask`（默认均为 `false`）。默认按块级折叠，用户主动展开后才渲染其中的文字和图片；`inline: true` 且 `children` 为单行非空白纯文本时改为段落流内的行内遮罩，`mask: true` 且 `children` 为单张图片（可夹无链接的空白文本）时改为原位占位遮罩（见下文）。 |

源只决定内容、顺序和链接目标；App 统一字体、主题、间距、图片尺寸及交互。详情卡片预览继续省略图片，剧透仍默认折叠。用户的关键词屏蔽读取文本内容，包含剧透文字，不把图片 URL 当作评论文字。

每条结构化评论最多 1,000 个内容块、64 张图片、8 层剧透嵌套，计数包括隐藏子项；`text`、`url`、`link`、`alt` 字段总长度最多 `256 * 1024`，按 JavaScript `String.length` 计数。图片及链接使用无用户信息的绝对 HTTP(S) URL，单个 URL 最多 8,192 字符，不含空白或控制字符。未知字段不控制样式；未知类型、无效字段、循环结构或超限使本次读取失败，宿主不猜测替代内容。

旧字符串仍使用原来的 `a/b/i/u/s/br/span/img` 解析与有限字体样式，图片仍集中显示在评论末尾；新有序块不会经过这套解析。

### 可选的折叠发布与单条评论操作

未声明的源不显示新控件，原来的四参数发评接口保持兼容。

```javascript
comic = {
    commentOptions: {
        spoiler: {
            label: "默认折叠此评论",       // 发评选项，默认未选中
            collapsedLabel: "展开评论",  // 默认收起态
            expandedLabel: "收起评论"
        }
    },
    sendComment: async (comicId, subId, content, replyTo, options) => {
        // options 只在用户明确勾选时存在，此时为 {spoiler: true}。
        // 将该状态写入站点接口的独立字段；不要只在本机折叠。
        await submitToSite({comicId, subId, content, replyTo,
            collapsed: options?.spoiler === true});
    },
    performCommentAction: async (comicId, subId, commentId, actionId) => {
        await performOnSite(comicId, commentId, actionId);
        return {remove: true, message: "操作完成"};
    }
};

// 按站点权限为每条评论独立提供动作；没有权限时传 [] 或省略 actions。
new Comment({id: "comment-17", userName: "Reader", content: "评论正文",
    actions: [{id: "remove", label: "删除自己的评论", confirmation: "确认删除此评论？"}]});
```

`comic.commentOptions.spoiler` 可以是 `true`，也可以是上述对象；省略或 `false` 不启用发评选项。三个文案字段均可省略，使用 App 的本地化默认文案。需要源的多语言文案时，先用 `this.translate(...)` 生成字符串。

详情评论及其回复沿用 `sendComment`；章节评论及其回复沿用 `sendChapterComment(comicId, epId, content, replyTo, options)`。正文始终是用户输入的字符串。**仅在勾选选项时追加第五个参数 `{spoiler: true}`**，未勾选时仍只传原来的四个参数。成功发布后，独立重新读取评论应能读到站点保存的折叠状态；源需将其映射为 `spoiler` 内容块。App 不分析正文，也不替源判断剧透。

`spoiler` 内容块可另附 `label` / `expandedLabel`，优先于源的 `collapsedLabel` / `expandedLabel`；仍未提供时使用默认文案。标签是纯文本，不解析 HTML，不能展开时提前暴露隐藏正文。源级别标签也用于详情页的紧凑评论预览。

在一句话里只隐藏部分文字时，给对应的 `spoiler` 内容块设置 `inline: true`。例如：

```js
[
  {type: "text", text: "最后出现的是"},
  {type: "spoiler", inline: true, children: [{type: "text", text: "主角的老师"}]},
  {type: "text", text: "。"},
]
```

- `children` 可包含多个相邻的纯文本块。拼接后须为非空白的单段正文。自动折行不受影响；有链接、图片、硬换行或嵌套剧透时，仍按整块折叠。旧版客户端忽略 `inline` 并按整块折叠。
- 用户可逐处点开。未揭开的文字在复制时以 `█` 代替，读屏只读展开提示。提示依次取内容块的 `label`、源的 `collapsedLabel`、应用默认文案。`expandedLabel` 仅用于块级折叠。关键词屏蔽仍检查原文。
- `inline` 省略或为 `null` 时按 `false` 处理。其他非布尔值会导致本次读取失败。

评论配图或 GIF 本身是剧透时，给只含一张图片的 `spoiler` 内容块设置 `mask: true`。例如：

```js
[
  {type: "text", text: "这话的伏笔如图"},
  {type: "spoiler", mask: true, children: [
    {type: "image", url: "https://example.invalid/secret.gif"}
  ]}
]
```

- 原位占位与现有图片框尺寸一致，揭开前后不移动周围内容。点击占位只在原位揭开，不打开预览或链接；揭开后按普通图片展示，再次点击时无 `link` 打开可缩放预览、有 `link` 打开目标链接，不会再次收起。
- 占位期间不请求图片。读屏只读展开提示，不读图片 `alt`；揭开后恢复正常的图片语义与预览。提示依次取内容块的 `label`、源的 `collapsedLabel`、应用默认文案。`expandedLabel` 仅用于块级折叠。
- 符合上述条件的单图剧透在详情页等不显示图片的紧凑预览中直接省略，不保留占位或折叠条。
- 只有「恰好一张图片，其余子项为无链接的空白文本」时才原位显示。以下情况不报错，直接按块级折叠显示：同时设置 `inline: true` 与 `mask: true`；没有图片；两张及以上图片；单图之外还有可见文本或带链接的文本；含 `break`；含嵌套剧透。
- `mask` 省略或为 `null` 时按 `false` 处理。其他非布尔值会使该项回退到普通折叠条（即使同时设置了 `inline`），不影响其余评论。旧版客户端忽略 `mask` 并按块级折叠显示。

每条评论的 `actions` 最多 8 项，列表内 `id` 唯一并匹配 `^[a-zA-Z][a-zA-Z0-9_-]{0,39}$`。`label` 是非空纯文本，最多 120 个 JavaScript 字符；可选 `confirmation` 是非空确认提示，最多 512 字符。所有折叠文案最多 120 字符；内容块上的标签计入评论文本总长度预算。未知动作、越权或站点拒绝应由源抛错，App 不按菜单名称推断权限或破坏性。

| 操作回调 | 对应列表 |
| --- | --- |
| `performCommentAction(comicId, subId, commentId, actionId)` | 详情评论及回复 |
| `performChapterCommentAction(comicId, epId, commentId, actionId)` | 章节评论及回复 |

只有评论有有效 `id`、非空 `actions`，且该列表对应的操作回调存在时，App 才展示「评论操作」入口；点赞、投票和回复入口继续保留。操作回调可以返回 `null` / `undefined`，表示成功后刷新读取；也可返回 `{message?, remove?, comment?}`。`message` 为最多 512 字符的非空纯文本提示，`remove: true` 移除原评论，`comment` 用完整新评论替换原行且必须保留原 `id`。不能同时移除和替换；只提供提示仍会刷新读取。失败保留原行，不会假装操作成功。

折叠发布及自定义评论操作都等待原调用实际结束，**不自动重新登录或重放写入**。连接断开、超时等不确定结果可能已经到达服务端，应先刷新核对，再由用户决定是否重试。菜单和确认框绑定原评论、原源实例及原账号；刷新、换源或换账号后不能操作旧行。

[完整内存示例](../examples/comment_capabilities_source.js)同时演示详情／章节发布、独立读取、折叠标签、本人删除与他人举报。示例不连接真实站点，实际跨客户端效果仍需源按站点服务端协议验证。

## 6. 设置与翻译

```javascript
settings = {
    quality: {
        title: "Image quality",
        type: "select",
        options: [
            { value: "original", text: "Original" },
            { value: "small", text: "Small" }
        ],
        default: "original"
    },
    compact: { title: "Compact list", type: "switch", default: false },
    keyword: { title: "Keyword", type: "input", default: "", validator: null },
    check: {
        title: "Connection",
        type: "callback",
        buttonText: "Check",
        callback: async () => UI.showMessage(this.translate("Done"))
    }
};

translation = {
    zh_CN: { "Image quality": "图片质量", "Done": "完成" },
    zh_TW: { "Image quality": "圖片品質", "Done": "完成" },
    en: {}
};
```

以上字段放在源类中。`input.validator` 为正则字符串或 `null`；`callback` 可异步，等待期间按钮显示加载状态。读取值用 `this.loadSetting("quality")`，不要用 `saveData("setting", ...)` 覆盖设置。

源配置中的标题等由应用翻译；`UI` API 的字符串需自己调用 `this.translate(...)`。词典键使用 `zh_CN`、`zh_TW`、`en`。

`comic.enableTagsTranslate: true` 可启用应用已有的中文标签翻译，适用于使用相应命名空间和标签词汇的源。它与源自己的 `translation` 词典不同；没有匹配词条时保留原标签。

### 原生工具页

在源设置中加一个 `type: "tool"` 项，用户点击后会打开原生页面。仅当 `APP.supportsSourceTools === true` 时返回工具项。旧版可能没有这个属性，兼容时请在同一个设置键下返回 `callback` 按钮。

可直接导入[账号签到与线路测速示例](../examples/source_tools.js)，用模拟数据体验两种更新方式：签到成功后由 App 重新读取状态，测速完成后由源直接返回排好序的列表。实际账号工具请设置 `requiresLogin: true`，每次读取当前账号的数据，不要跨账号复用缓存。

| 设置项 | 用法 |
| --- | --- |
| `title` | 设置入口和页面标题，必填，最多 120 个字符。 |
| `requiresLogin` | 可选，设为 `true` 时只允许已登录的用户打开。 |
| `load()` | 必填，打开或刷新时调用，返回下表的展示数据或 Promise。查询保持只读。 |
| `onAction(id)` | 有按钮时必填。点击时对当前按钮 ID 调用一次，可返回 `{message?, data?}` 或 Promise。返回完整 `data` 可直接替换页面，省略时 App 会单独调用 `load()`。 |

| 展示数据 | 用法 |
| --- | --- |
| `profile: {name, avatar?}` | 账号名称及可选的公开 HTTPS 头像 URL。 |
| `fields: [{label, value, detail?}]` | 最多 12 行文字，例如等级、积分和连续签到天数。 |
| `list: {title, items: [{label, value, detail?}]}` | 最多 60 行，按源返回的顺序展示。 |
| `calendar: {today, days?: [{date, status}]}` | 日期是站点时区下的 `YYYY-MM-DD`。只传本月截至今天已有记录的日期，且日期不得重复。状态为 `checkedIn` 或 `missed`，省略的日期按未知展示。 |
| `actions: [{id, label, enabled?}]` | 最多三个按钮，按返回顺序展示。ID 唯一，以英文字母开头，可包含字母、数字、下划线和短横线，最长 40 字符。 |

展示字段均可省略，文案使用纯文本，源可通过 `this.translate()` 提供翻译。返回可序列化的 JSON 对象，字符串和数组有大小上限。以站点返回的状态更新月历和积分，并在动作失败时抛错。如果提交已确认但无法取得新资料，可以只返回成功文案，让 App 单独刷新。刷新失败或动作结果未知时，App 保留上次资料，要求先刷新状态，重试刷新不会重新执行动作。页面关闭或源更换后，App 丢弃迟到的展示结果。已经发送到站点的操作仍可能完成，源需要按站点状态处理重复请求。

每次回调的 JSON 序列化结果最多 131,072 个 UTF-16 码元。文本不得为空或只有空白，默认上限为 512 个码元；字段、列表行与按钮的 `label` 最多 120 个，头像地址最多 2,048 个。`enabled` 省略时为 `true`。

## 7. 发布脚本与源仓库

单个源可以通过原始 JS 链接或文件安装。仓库则提供 UTF-8 JSON **数组**：

```json
[
  {
    "name": "Example Source",
    "key": "example_source",
    "version": "1.0.0",
    "fileName": "scripts/example.js",
    "description": "Example catalog entry"
  }
]
```

- `name`、`key`、`version` 必填。`key` 与脚本一致，`version` 与脚本同时更新，使用三段数字版本，可带点号或连字符后缀。
- 提供非空 `url` 或 `fileName`；两者都有时非空 `url` 优先。`description` 可选。
- 相对路径以**最终成功响应的列表 URL**为基准。例如 `https://example.invalid/repo/index.json` 中的 `scripts/example.js` 指向 `https://example.invalid/repo/scripts/example.js`。
- 粘贴或导入本地 JSON 时，相对路径需要原始列表地址；全绝对 HTTP(S) 地址不需要。为本地列表补地址只用于解析路径，不会自动把它保存为在线仓库。
- 主分支可预览列表、选择条目，并将通过链接加载的列表保存为在线仓库；仓库关联决定之后的版本检查与更新位置。未关联有效仓库时仍可按脚本 `url` 手动更新。
- 同一 `key` 不会安装多份。仓库中存在多个同 key 的变体时可能需要用户选择来源，发布者宜避免无意重复。
- 主分支跳过无效条目并汇总提示；全部条目无效时拒绝保存。更新脚本若返回不同 `key` 会被拒绝，不能用更新把一个源替换成另一个源。
- 版本比较使用项目自身规则，不是完整 npm SemVer 范围解析器。避免只改变预发布后缀却依赖复杂优先级，发布前验证更新检查。

应用不内置或推荐第三方仓库；请在自己的渠道分发合法的扩展和列表。

## 8. 调试、错误与兼容性检查

漫画源 → 添加来源 → 选择文件或粘贴链接 → 预览安装；源菜单 → 编辑脚本 → 保存并重新加载。完整步骤和版本限制见[本地调试](../development/source_debugging.zh.md)。

在 JS Evaluator 中检查自己安装的模板：

```javascript
(async () => {
    const source = ComicSource.sources.example_source;
    const result = await source.search.load("demo", [], 1);
    return result;
})()
```

发布前至少核对：

- 搜索首尾页和空结果，详情字段类型，无分章/分组章节，以及跨章的真实顺序。
- 正文和封面各自的请求头，失效图片地址、异常 JSON 和网络失败是否给出可理解的错误。
- 加入本地收藏、稍后阅读、追更、下载后重读，以及退出后恢复阅读位置。
- 源升级仍使用相同 key；仓库版本、脚本版本、最低应用版本和实际下载内容一致。
- 取消、失败重试与重新加载时不写入迟到的业务结果；不在加载接口中执行评论、收藏等远端写操作。

只读加载在部分 JSON/网络瞬时失败时最多额外重试两次；不要叠加无限重试。当前主分支显式安装/重载等待 `init()` 最多 15 秒，调试器等待结果最多 30 秒，追更每本最多 45 秒。超时不等于强制杀死 QuickJS，异步子请求的取消也有边界；详见[追更调度与取消边界](../development/source_debugging.zh.md#追更调度与取消边界)。

常见错误：

| 现象 | 检查点 |
|---|---|
| 导入失败 | 是否原始 JS、入口类与 key 是否有效、版本是否有效、最低应用版本是否满足 |
| 搜索入口出现但打不开 | 是否把可选块留下空函数；JS 参数顺序是否写反 |
| `Invalid data` | 详情标签是否对象、列表是否 `{comics, ...}`、章节是否 `{images: string[]}` |
| 封面失败而正文正常 | `onThumbnailLoad` 是否同步，是否补了封面自己的请求头 |
| 追更一直无变化 | `updateTime` 是否可靠且符合日期格式，是否仅在同一天内更新 |
| 章节乱序或跨章错误 | 整数对象键排序、重复章节 ID、分组顺序及图片数组顺序 |
| 收藏操作缺少第四个参数 | 当前 `addOrDelFavorite` 只接收三个参数 |
