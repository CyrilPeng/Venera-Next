# Comic Source Guide

[中文](comic_source.zh.md) · [JavaScript API](js.en.md) · [Local debugging](../development/source_debugging.en.md) · [README](../../README.en.md#developing-comic-sources)

This guide follows the repository's [JS runtime](../../assets/init.js), [source parser](../../lib/features/comic_source/parser.dart), and [data models](../../lib/features/comic_source/models.dart). Examples use fictional addresses and are not working comic services or source recommendations.

VeneraNext retains Venera's extension interfaces. Management screens and runtime details vary by version: multiple repositories, unified Add source and the new reload workflow shipped in v1.17.0. Use versioned documentation for earlier interfaces.

## Reading path

1. Start with search → details → chapter images.
2. Verify IDs, return types, ordering, and image requests.
3. Add exploration, categories, accounts, network favorites, comments, and settings as needed.
4. Debug locally, then distribute a script URL or catalog.

## 1. Script and minimal example

An extension is a UTF-8 `.js` file with an entry class extending `ComicSource`. Class fields with arrow-function callbacks let callbacks access the source instance through `this`. Do not use `import`, `export`, `require`, or browser-page globals: this is neither Node.js nor a full browser.

| Field | Rule |
|---|---|
| `name` | Nonempty display name |
| `key` | Stable unique identifier matching `^[a-zA-Z_][a-zA-Z0-9_]*$`; keep it unchanged after release |
| `version` | Source version string with three numeric components, such as `1.0.0`; see publishing for suffix comparison rules |
| `minAppVersion` | Explicitly set the lowest app version you have verified, such as `1.16.0`; the base class's empty-string default is not a valid version |
| `url` | Raw HTTP(S) script download URL, or empty when unavailable; not a GitHub file-view page or a catalog URL |
| `init()` | Optional short initialization; do not load an entire site here |

Basic metadata makes a script identifiable. To open and read comics, implement `comic.loadInfo` and `comic.loadEp`, plus an entry through search, exploration, categories, or links. Omit unsupported optional capabilities instead of leaving empty callbacks that advertise support.

Download the complete [minimal_source.js template](../examples/minimal_source.js). It demonstrates requests, search, details, chapters, image headers, and tag navigation with a fictional JSON API. Importing it unchanged only checks script structure; replace domains, paths, and field mappings to load actual content. Its expected API is:

| Request | Example response shape |
|---|---|
| `GET /api/search?q=...&page=1` | `{items: [{id, title, author, cover, tags}], totalPages: 1}` |
| `GET /api/comics/demo` | `{title, author, cover, description, updatedOn: "2026-09-01", chapters: [{id: "1", title: "Chapter 1"}]}` |
| `GET /api/comics/demo/chapters/1` | `{images: ["https://example.invalid/images/1.jpg"]}` |

The essential structure, using static data to illustrate the return contracts:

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

The app registers the instance in `ComicSource.sources`; do not register it yourself.

## 2. Data and chapter rules

### Lists and details

Use `new Comic({...})`, `new ComicDetails({...})`, or plain objects of the same shape. Return string-keyed objects, arrays, and explicit primitive types rather than relying on native JS `Map`/`Set` or arbitrary class instances crossing the bridge.

| Data | Fields |
|---|---|
| `Comic` list item | `id: string`, `title: string`, `cover: string`; optional `subtitle`, `tags: string[]`, `description`, `language`, `stars`, `maxPage`, `favoriteId` |
| `ComicDetails` | Required `title: string`, `cover: string`, and `tags: {namespace: string[]}` (use `{}` when empty); `chapters` may be null; optional `subtitle`, `description`, `updateTime`, `uploadTime`, `url` |
| Additional detail fields | `thumbnails: string[]`, `recommend: Comic[]`, `comments: Comment[]`, `isFavorite`, `isLiked`, `likesCount`, `commentCount`, `subId`, `uploader`, `stars`, `maxPage` |
| Chapter images | `comic.loadEp(comicId, epId)` returns `{images: string[]}`, not a bare array or `{images: [{url: ...}]}` |

List-item tags are an array; detail tags are grouped by namespace. `stars` uses a 0–5 scale, whereas `comic.starRating` receives 0–10. Use `subtitle` consistently: list items and the `new ComicDetails(...)` constructor accept the `subTitle` alias, but plain detail objects do not remap it. The bridge supplies the comic ID and source identifier to details from the call arguments.

Keep IDs consistent across search, details, favorites, downloads, and history. Expiring URL signatures or access tokens must not become comic or chapter IDs.

### Chapters and reading order

For an unchaptered comic, use `chapters: null` and handle `epId == null` in `loadEp`. An empty object or array is an empty directory, not an unchaptered comic.

The host preserves source group order, chapter order, and stable IDs, without inferring order from titles or IDs. A flat directory can use:

```javascript
chapters: [
    { id: "20", title: "Opening" },
    { id: "3", title: "Continuation" }
]
```

Grouped directories use group titles and ordered chapter arrays:

```javascript
chapters: [
    { title: "Main", chapters: [
        { id: "20", title: "Opening" },
        { id: "3", title: "Continuation" }
    ] },
    { title: "Extras", chapters: [
        { id: "extra", title: "Extra" }
    ] }
]
```

- `id` is a nonempty string and `title` is a string. Group titles must be nonempty and unique; chapter IDs must be unique within each group. An ID should always identify the same chapter, independently of directory positions or signed URLs.
- Do not mix flat and grouped entries. Limits are 100,000 total chapters, 10,000 groups, 8,192 characters per ID, and 65,536 per chapter/group title, measured by JavaScript `String.length`. Invalid entries fail the read instead of being silently removed or reordered.
- Local serialization also preserves array order. Integer IDs need no prefix or renumbering. Legacy `{id: title}` and `{group: {id: title}}` objects remain supported, but JavaScript enumerates integer object keys numerically before the host receives them.
- The reader uses source order for previous/next navigation, automatic chapter transitions, and waterfall continuity. Ascending/descending chapter controls reverse presentation only; sources do not need to reverse underlying data for that preference.
- Sources also define image reading order. Return only the requested chapter's images from `loadEp`.
- Requests can run concurrently. Use the supplied `comicId`/`epId`, rather than global “current comic/chapter” variables.

When migrating an existing source to arrays, keep its chapter IDs and check saved history resume and offline downloads. The source chooses the intended reading sequence; the host does not unconditionally reverse service data or renumber chapters from title strings.

Split spreads, night dimming, E-Ink refresh, automatic reading, and recognition from original image proportions are reader responsibilities.

### Update dates and author tags

Update tracking calls `comic.loadInfo` and uses `updateTime`. If absent, it looks at the first tag in `更新`, `最後更新`, `最后更新`, `update`, or `last update`.

Return `YYYY-MM-DD`; a date followed by a space and time is also accepted. Timestamps, relative dates, and ISO strings with a `T` separator are unsuitable. Comparison currently uses the date only, so different times on the same day cannot distinguish updates. Do not substitute the request time for the real update date. Omit an unavailable date; chapter-count changes are not an automatic fallback.

Recognized author namespaces include `author`, `authors`, `artist`, `artists`, `作者`, and `画师`. With `comic.onClickTag`, users can save author/tag searches as shortcuts.

## 3. Search, exploration, and categories

### Pagination contracts

These are **JavaScript callback argument orders**, which can differ from internal Dart signatures.

| Callback | Return value |
|---|---|
| `search.load(keyword, options, page)` | `{comics: Comic[], maxPage: number}` |
| `search.loadNext(keyword, options, next)` | `{comics: Comic[], next: string or null}` |
| `explore[i].load(page)` for `multiPageComicList` | `{comics: Comic[], maxPage: number}` |
| `explore[i].loadNext(next)` for the same type | `{comics: Comic[], next: string or null}` |
| `categoryComics.load(category, param, options, page)` | `{comics: Comic[], maxPage: number}` |
| `categoryComics.ranking.load(option, page)` | `{comics: Comic[], maxPage: number}` |
| `categoryComics.ranking.loadWithNext(option, next)` | `{comics: Comic[], next: string or null}` |

Page numbers start at 1. A cursor is `null` on the first call, and `next: null` ends pagination. Cursor methods return `next`, not `maxPage`. Numbered-page loaders take precedence over cursor loaders in search, paged exploration, and rankings; normally implement one approach.

Each `search.optionList` item uses `{label, type, options, default}`; option strings are `"value-Display label"`. Types are `select`, `multi-select`, and `dropdown`. Multi-select values arrive as JSON array strings; an unselected dropdown can be `null`.

Sources that support their own tag filter can explicitly declare a free-form input:

```javascript
{ label: "Tags", type: "tag-input", field: "tags", default: "" }
```

`field` is a non-empty, stable name unique within the source. Inputs default to the empty string or the declared string `default`. Submitting a single-source search saves the exact text locally by source key and field. Aggregate search and its expanded results start with source defaults. Confirming the filters saves only edited tag fields, including a value the user cleared. Dismissing the dialog or changing other filters leaves saved tags intact. Inputs with a missing label, missing field, or duplicate field are hidden and keep an empty argument slot so later options do not shift.

The app passes the raw input at that option position to `search.load`/`search.loadNext`; it does not ship a built-in tag vocabulary, translate tags, or pretend-filter the currently loaded results. A source without both `tag-input` and `field` does not get a tag input. Separators, namespaces, and matching rules are owned by the source. Tag suggestions remain an independent capability controlled by `search.enableTagsSuggestions` and synchronous `onTagSuggestionSelected(namespace, tag)`.

### Exploration

`explore` is an array with unique page titles:

- `multiPageComicList`: use numbered or cursor pagination above.
- `multiPartPage`: `load()` returns `[{title, comics: Comic[], viewMore}]`; use a navigation target below for `viewMore`.
- `mixed`: `load(index)` starts at 0 and returns `{data: [...], maxPage?}`; items may be comic arrays or `{title, comics}` blocks. The current mixed-page parser does not convert `viewMore` objects into navigation targets, so omit that field; use `multiPartPage` when you need “view more” navigation.
- Legacy `singlePageWithMultiPart` returns `{sectionName: Comic[]}`; prefer `multiPartPage` for new extensions.

### Categories and navigation

`category` has `title`, `parts`, and optional `enableRankingPage`. Example class field:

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

Parts support `fixed`, `random` with `randomNumber`, or `dynamic` with a synchronous `loader()` returning `[{label, target}]`. Legacy string categories with `itemType`, `categoryParams`, or `groupParam` remain supported. Do not return an empty `categories` array for a static part.

Use `categoryComics.optionList` for filters or an asynchronous `optionLoader(category, param)`. Items contain `label`, `options: ["value-Display label"]`, and optional `showWhen`/`notShowWhen` conditions that match the category name. Rankings also need `categoryComics.ranking.options`.

Recommended navigation targets:

```javascript
({ page: "search", attributes: { text: "author:Example", options: [] } });
({ page: "category", attributes: { category: "Adventure", param: "adventure" } });
```

`comic.onClickTag(namespace, tag)` synchronously returns a target object or `null`. Legacy `{action, keyword, param}` remains compatible. For links, provide `comic.link = {domains: ["example.invalid"], linkToId: url => ...}`, with a synchronous ID-or-null result. `comic.idMatch` is an optional regex string.

## 4. Image loading

Each string returned by `loadEp` can be a URL or stable image key resolved by `onImageLoad`. Downloads default to GET. For additional headers or signed URLs, return a plain configuration object inside `comic`:

```javascript
onImageLoad: (imageKey, comicId, epId) => ({
    url: imageKey,
    headers: { "Referer": "https://example.invalid/" }
})
```

Fields include `url`, `method`, `data`, `headers`, `onResponse`, `modifyImage`, and `onLoadFailed`; see [Image processing](js.en.md#image-processing).

- `comic.onImageLoad` may return a Promise; **`comic.onThumbnailLoad` must currently return synchronously**, not from an `async` function.
- Covers/thumbnails do not inherit body-image headers. Configure `onThumbnailLoad` separately.
- `onResponse(bytes)` transforms response bytes; `modifyImage` is a script string executed in a separate image-processing engine.
- `onLoadFailed()` supplies a replacement configuration for bounded body-image and thumbnail recovery. Thumbnails do not support `modifyImage`.
- Each thumbnail download or cover refresh allows at most two additional recovery attempts. A replacement may retain `onLoadFailed`; returning `null` or a non-configuration result stops recovery for that attempt. The hook covers download and `onResponse` failures, not subsequent Flutter decoding. Cancellation, resource cleanup and cache-write failures do not invoke it.
- `comic.loadThumbnails(id, next)` returns `{thumbnails: string[], next}`. It lists thumbnails, while `onThumbnailLoad` configures their requests. Cropped thumbnail references can use `url@x=start-end&y=start-end`.

Let the app download, cache, and preload images. Do not download an entire comic into memory during detail loading.

## 5. Accounts, network favorites, and interaction

### Accounts

The current version waits for the actual Promise returned by `login`, `logout`, and `loginWithWebview.onLoginSuccess`, discarding ordinary return values. Throw or reject to signal failure. Login UI waits for credential persistence; retrying a file save after authentication does not authenticate again. Web login captures cookies/localStorage, persists them and awaits its success callback; save retries reuse that capture. Retired instances cannot modify a replacement source.

Optional members of `account`:

| Member | Contract |
|---|---|
| `login(account, password)` | Async login; throw on failure. Normal return values, including false, do not automatically signal failure |
| `logout()` | Clear the source's login data and cookies |
| `loginWithWebview` | `{url, checkStatus(url, title), onLoginSuccess?}`; status and success callbacks are synchronous |
| `loginWithCookies` | `{fields: string[], validate(values)}`; values follow field order; set cookies before validation and return a boolean or Promise |
| `registerWebsite` | Optional registration URL |

Account/password login takes precedence when both it and cookie login are provided. Store source data with `this.loadData/saveData/deleteData`, and read settings with `this.loadSetting`. Do not embed real credentials or cookies in distributed scripts.

### Network favorites

Local favorites, Read Later, and follow tracking are app features. Implement `favorites` only for a service's account favorites.

| Member | Contract |
|---|---|
| `multiFolder` | Required boolean for multiple network folders |
| `addOrDelFavorite(comicId, folderId, isAdding)` | Add/remove; the current bridge passes only three arguments, not the fourth `favoriteId` mentioned in older documentation |
| `loadComics(page, folder)` | `{comics, maxPage}`; folder may be null for a single-folder service |
| `loadNext(next, folder)` | `{comics, next}`; normally choose cursor or numbered pagination, not both |
| `loadFolders(comicId)` | For multiple folders, `{folders: {id: name}, favorited: string[]}`; identify containing folders when a comic ID is provided |
| `addFolder(name)`, `deleteFolder(folderId)` | Optional async operations; throw on failure |
| `isOldToNewSort`, `singleFolderForSingleComic` | Optional booleans describing sort order and whether a comic belongs to only one folder |

Favorite requests require logged-in state. An error containing `Login expired` makes the app attempt re-login and repeat the relevant operation once; other errors are reported as failures.

### Comments, ratings, and archives

These belong to `comic`. Loaders and submission callbacks may return Promises.

| Callback | Return value or purpose |
|---|---|
| `loadComments(comicId, subId, page, replyTo)` | `{comments: Comment[], maxPage?}` |
| `sendComment(comicId, subId, content, replyTo)` | Submit a comment/reply; throw on failure |
| `loadChapterComments(comicId, epId, page, replyTo)` | `{comments: Comment[], maxPage?}` for the reader |
| `sendChapterComment(comicId, epId, content, replyTo)` | Submit chapter comments/replies |
| `likeComic(id, isLike)`, `likeComment(comicId, subId, commentId, isLike)` | Like/unlike |
| `voteComment(id, subId, commentId, isUp, isCancel)` | Return the new numeric score |
| `starRating(id, rating)` | Receive a 0–10 rating; displayed `stars` uses 0–5 |
| `archive.getArchives(comicId)` | `[{id: string, title: string, description: string}]` |
| `archive.getDownloadUrl(comicId, archiveId)` | Nonempty URL string, not `{url: ...}` |

`Comment` supplies `userName` and `content`, with optional `avatar`, `time`, `id`, `replyCount`, `isLiked`, `score`, and `voteStatus` (1/0/-1). Chapter reply buttons require both `id` and `replyCount`. Send-comment APIs still receive the user's input as a string.

`content` accepts either a legacy string or ordered blocks.

```javascript
new Comment({
    userName: "Reader",
    content: [
        { type: "text", text: "Before the image" },
        { type: "image", url: "https://example.invalid/comment.png", alt: "Comment illustration" },
        { type: "text", text: "After the image" },
        { type: "break" },
        { type: "text", text: "Source", link: "https://example.invalid/book" },
        { type: "spoiler", children: [
            { type: "text", text: "Spoiler content" }
        ] }
    ]
})
```

| Type | Fields and rendering |
| --- | --- |
| `text` | Required string `text`, optional `link`. Text is literal; adjacent text fragments join without automatic HTML or URL parsing. |
| `image` | Required `url`, optional `alt` and `link`. Images appear as blocks at their original positions. A link opens its target; otherwise tapping opens a closable, zoomable image preview. |
| `break` | Inserts a newline; no other fields required. |
| `spoiler` | Required block array `children`; optional booleans `inline` and `mask` (both default `false`). Collapsed initially; text and images are rendered only after the user expands it. With `inline: true` and a single line of non-blank plain-text children, it renders as an inline mask in the paragraph flow; with `mask: true` and a single image (plus optional unlinked blank text), it renders as an in-place masked placeholder (see below). |

Sources define content, order, and link targets. The App controls typography, themes, spacing, image dimensions, and interaction. Compact details previews continue omitting images and keep spoilers collapsed. User keyword filters inspect text, including spoiler text, without treating image URLs as comment text.

Each structured comment allows 1,000 blocks, 64 images, and 8 spoiler nesting levels, including hidden children. The `text`, `url`, `link`, and `alt` fields together allow `256 * 1024` JavaScript `String.length` units. Images and links require absolute HTTP(S) URLs without user information, whitespace, or control characters, at most 8,192 characters per URL. Unknown fields cannot alter styling. Unknown types, invalid fields, cycles, or exceeded limits fail the read instead of guessing replacement content.

Legacy strings retain the existing `a/b/i/u/s/br/span/img` parser, limited font styles, and images at the end. Ordered blocks do not pass through that parser.

### Optional collapsed submissions and per-comment actions

Sources that do not declare them keep the existing UI and four-argument submission contract.

```javascript
comic = {
    commentOptions: {
        spoiler: {
            label: "Post collapsed",           // Unchecked by default
            collapsedLabel: "Expand comment",
            expandedLabel: "Collapse comment"
        }
    },
    sendComment: async (comicId, subId, content, replyTo, options) => {
        // options exists only when explicitly selected: {spoiler: true}.
        // Persist the state in the site's API, rather than folding locally.
        await submitToSite({comicId, subId, content, replyTo,
            collapsed: options?.spoiler === true});
    },
    performCommentAction: async (comicId, subId, commentId, actionId) => {
        await performOnSite(comicId, commentId, actionId);
        return {remove: true, message: "Done"};
    }
};

// Derive each comment's actions from site permissions. Omit or use [] otherwise.
new Comment({id: "comment-17", userName: "Reader", content: "Comment text",
    actions: [{id: "remove", label: "Delete my comment", confirmation: "Delete this comment?"}]});
```

`comic.commentOptions.spoiler` accepts `true` or the object above; omitting it or setting `false` disables the submission option. All three labels are optional and fall back to localized App text. Generate source translations with `this.translate(...)` before returning labels.

Comic comments and their replies use `sendComment`; chapter comments and their replies use `sendChapterComment(comicId, epId, content, replyTo, options)`. Content remains the user's string. **The fifth argument `{spoiler: true}` is appended only when selected**; otherwise exactly the original four arguments are sent. An independent read after successful submission should return the state persisted by the site. Map that state to a `spoiler` content block; the App does not infer spoilers from text.

A `spoiler` block may also specify `label` / `expandedLabel`. Block labels override the source's `collapsedLabel` / `expandedLabel`, followed by App defaults. Labels are plain text, never HTML, and must not reveal the hidden content. Source-wide labels also apply to compact comic comment previews.

To hide part of a sentence, set `inline: true` on the corresponding `spoiler` block. For example:

```js
[
  {type: "text", text: "The last person to arrive was "},
  {type: "spoiler", inline: true, children: [{type: "text", text: "the teacher"}]},
  {type: "text", text: "."},
]
```

- Adjacent plain-text children may form one non-blank paragraph. Soft wrapping is fine. Links, images, hard line breaks or nested spoilers fall back to a collapsed block. Older clients ignore `inline` and collapse the block.
- Each mask can be revealed independently. Copied text replaces hidden characters with `█`. Screen readers receive the reveal prompt: the block's `label`, the source's `collapsedLabel` or the app default, in that order. `expandedLabel` applies only to block folding. Keyword filtering still checks the original text.
- Omitting `inline` or setting it to `null` means `false`. Any other non-boolean value fails the read.

When a comment image or GIF is itself a spoiler, set `mask: true` on a `spoiler` block that contains a single image. For example:

```js
[
  {type: "text", text: "The foreshadowing is pictured below"},
  {type: "spoiler", mask: true, children: [
    {type: "image", url: "https://example.invalid/secret.gif"}
  ]}
]
```

- The in-place placeholder matches the existing image frame size, so surrounding content does not move before or after revealing. Tapping the placeholder reveals the image in place without opening a preview or link. Once revealed, the image behaves normally: a later tap opens a closable, zoomable preview, or the target link when `link` is set, and never hides the image again.
- The image is not requested while masked. Screen readers receive only the reveal prompt and never the image's `alt`; normal image semantics and preview return after revealing. The prompt comes from the block's `label`, the source's `collapsedLabel` or the app default, in that order. `expandedLabel` applies only to block folding.
- Compact previews that omit images, such as the details preview, omit an in-place eligible masked image entirely, leaving neither a placeholder nor a collapsed bar.
- In-place masking applies only when the children are exactly one image plus optional unlinked blank text. These cases fall back to block folding without error: `inline: true` together with `mask: true`; no image; two or more images; visible text or linked text besides the image; a `break` block; a nested spoiler.
- Omitting `mask` or setting it to `null` means `false`. Any other non-boolean value falls back to the collapsed block, even with `inline` set, without failing the read. Older clients ignore `mask` and show the block collapsed.

Each comment accepts at most eight `actions`. IDs must be unique within the list and match `^[a-zA-Z][a-zA-Z0-9_-]{0,39}$`. Each `label` is nonempty plain text of at most 120 JavaScript characters; an optional `confirmation` is nonempty text of at most 512 characters. All folding labels are limited to 120 characters; block labels count toward the comment text budget. Throw on unknown actions, permission failures or site rejection. The App does not infer permissions or destructive behavior from labels.

| Action callback | Corresponding list |
| --- | --- |
| `performCommentAction(comicId, subId, commentId, actionId)` | Comic comments and replies |
| `performChapterCommentAction(comicId, epId, commentId, actionId)` | Chapter comments and replies |

The App shows a comment actions menu only with a valid comment `id`, nonempty `actions`, and the matching callback. Existing like, vote and reply controls remain. Return `null` / `undefined` to refresh after success, or `{message?, remove?, comment?}`. `message` is nonempty plain text limited to 512 characters; `remove: true` removes the original row, while `comment` replaces it with a complete new comment retaining the original ID. Removal and replacement cannot be combined. A message alone still refreshes reads. Failures leave the original row intact.

Collapsed submissions and custom actions wait for the original call to actually finish and **never automatically log in again or replay a write**. A disconnected or timed-out request may have reached the server: refresh first, then let the user decide whether to retry. Menus and confirmations bind to the original comment, source instance and account; stale rows cannot be acted on after refresh, source replacement or account changes.

The [complete in-memory example](../examples/comment_capabilities_source.js) demonstrates comic/chapter submissions, independent reads, folding labels, deleting one's own comments and reporting others. It does not connect to a real site; source authors must validate persistence across clients against their site's server protocol.

## 6. Settings and translations

Place these fields inside the source class:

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

`input.validator` is a regex string or null. Async callback settings show a loading state until completion. Read values with `this.loadSetting("quality")`; do not overwrite settings using `saveData("setting", ...)`.

The app translates configured source labels. Strings passed to `UI` require explicit `this.translate(...)`. Use dictionary keys such as `zh_CN`, `zh_TW`, and `en`.

Set `comic.enableTagsTranslate: true` to use the app's existing Chinese tag translations when the service uses matching namespaces and terms. This is separate from the source's own `translation` dictionary; unmatched tags remain unchanged.

### Native source tools

Add a `type: "tool"` item to source settings to open a native page. Return a tool only when `APP.supportsSourceTools === true`. Older hosts may omit this property. Return a `callback` button under the same key as a fallback.

Import the [check-in and route speed demo](../examples/source_tools.js) to try both update paths with fictional data. The app reads the account state again after check-in. The speed test returns a sorted list directly. For real accounts, set `requiresLogin: true`, read the current account on each load, and keep cached data separate for each account.

| Setting | Use |
| --- | --- |
| `title` | Required label in source settings and title of the page. Up to 120 characters. |
| `requiresLogin` | Optional. Set to `true` to enable the entry only while logged in. |
| `load()` | Required. Returns the display data below or a Promise when the page opens or refreshes. Keep this read-only. |
| `onAction(id)` | Required if the tool provides buttons. Called once with the displayed action ID when pressed. Return `{message?, data?}` or a Promise. Return a complete `data` object to replace the page content or omit it to make the app call `load()` separately. |

| Display data | Use |
| --- | --- |
| `profile: {name, avatar?}` | Account name and optional public HTTPS avatar URL. |
| `fields: [{label, value, detail?}]` | Up to 12 text rows for values such as level, points, and streak. |
| `list: {title, items: [{label, value, detail?}]}` | Up to 60 text rows, in the order returned by the source. |
| `calendar: {today, days?: [{date, status}]}` | Use `YYYY-MM-DD` dates in the site's time zone. Each date in `days` must be unique and in the current month through `today`. Use `checkedIn` or `missed`. Missing dates are shown as unknown. |
| `actions: [{id, label, enabled?}]` | Up to three buttons in the order provided. IDs must be unique and start with an ASCII letter. They can contain ASCII letters, digits, underscores, and hyphens and can be up to 40 characters long. |

Display fields are optional. Use plain text and `this.translate()` for source strings. Return a JSON object with bounded strings and arrays. Use the site's state for points and calendar records, and throw on action failure. If an action succeeded but you could not fetch the new data, return its success message and let the app refresh separately. If refresh fails or an action outcome is unknown, the tool keeps the previous data and requires a fresh read before the user can act again. Retrying that read never invokes the action. Page closure or source replacement discards late display results. An operation already sent to a site may complete, so use the site's state to handle repeated requests.

Each JSON-encoded callback result is limited to 131,072 UTF-16 code units. Text must not be empty or whitespace-only. The default limit is 512 code units, with a limit of 120 for field, row and button labels and 2,048 for avatar URLs. The default for `enabled` is `true`.

## 7. Publishing scripts and repositories

Distribute individual raw JS URLs/files, or a UTF-8 JSON **array** catalog:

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

- `name`, `key`, and `version` are required. Match the script's key and update catalog/script versions together; use three numeric components, optionally followed by a dot or hyphen suffix.
- Supply a nonempty `url` or `fileName`. A nonempty `url` takes precedence. `description` is optional.
- Relative paths resolve against the **final successful response URL**. From `https://example.invalid/repo/index.json`, `scripts/example.js` resolves to `https://example.invalid/repo/scripts/example.js`.
- Pasted/file catalogs with relative paths need the original catalog URL; catalogs containing only absolute HTTP(S) URLs do not. Supplying a base URL for a local list resolves paths but does not automatically save an online repository.
- The main branch previews entries and can save a URL-loaded catalog as an online repository. The linked repository controls version checks and updates. Without a valid linked repository, manual updates can still use the script's `url`.
- One key is installed only once. Multiple catalog variants with the same key can require a user choice; avoid accidental duplicates.
- The main branch skips invalid entries with a summary and rejects catalogs whose entries are all invalid. Updates with a different script key are rejected.
- Version comparison uses project-specific rules, not full npm SemVer range semantics. Avoid relying on complex suffix ordering and verify updates before release.

The app bundles or recommends no third-party repository. Distribute legal scripts and catalogs through your own channels.

## 8. Debugging, errors, and compatibility

Comic Source → Add source → select a file or paste a link → preview and install. To edit an installed source, open its menu → Edit script → Save and reload. See [local debugging](../development/source_debugging.en.md) for details and version limits.

Inspect your installed template in JS Evaluator:

```javascript
(async () => {
    const source = ComicSource.sources.example_source;
    const result = await source.search.load("demo", [], 1);
    return result;
})()
```

Before publishing, verify:

- First/last search pages, empty results, field types, unchaptered/grouped comics, and actual chapter order.
- Separate cover/body headers, expired image URLs, malformed JSON, and understandable request failures.
- Local favorites, Read Later, follow tracking, downloaded reading, and resume after exit.
- Stable keys and matching catalog/script versions, minimum app version, and actual downloaded content.
- Cancellation, retries, and reload do not apply late results. Keep remote writes such as comments/favorites out of read loaders.

Read-only calls can retry twice after certain transient JSON/network errors; do not add unlimited retries. On the current main branch, explicit installation/reload waits up to 15 seconds for `init()`, the evaluator waits up to 30 seconds, and each follow check up to 45 seconds. Timeouts do not forcibly terminate QuickJS, and cancellation of asynchronous child requests has limits. See [follow checks and cancellation limits](../development/source_debugging.en.md#follow-checks-and-cancellation-limits).

| Symptom | Check |
|---|---|
| Import fails | Raw JS content, entry class/key, valid versions, and minimum app version |
| Search appears but fails | Empty optional callbacks or incorrect JS argument order |
| `Invalid data` | Grouped detail tags, `{comics, ...}` list wrappers, and `{images: string[]}` chapter responses |
| Covers fail but body images work | Synchronous `onThumbnailLoad` and separate cover headers |
| Follow checks never detect changes | Valid real update date; changes confined to the same day |
| Wrong chapter order or transitions | Integer-like keys, duplicate chapter IDs, group order, and image order |
| Missing fourth favorite argument | Current `addOrDelFavorite` receives three arguments |
