# Comic cover updates

[简体中文](comic_covers.zh.md)

Online comic covers can change on the source website. The app displays the existing cover first and validates only covers currently on screen. Successful validation replaces the image. The default interval is 24 hours, with at most two concurrent updates. Scrolling away, hiding the page or backgrounding the app stops presentation-related updates for that cover. Failed attempts retain the old image and can retry after five minutes while visible.

Discover, category, and search lists display the covers supplied for those lists. When you open a comic from one of these lists, the details page and enlarged cover use the same list cover. Details opened from a direct link can get the cover from the comic details.

Opening details, refreshing comic information or checking for updates records the new cover URL supplied for the comic details. The app checks that image when a cover using the details URL is visible or refreshed manually. The URL in existing favorites and history changes only after the image can be decoded and cached. If the check fails, the old image remains available, including covers cached before the upgrade. Cover updates preserve favorite order, timestamps, tags and reading progress.

Choose **Refresh cover** from the menu at the top right of the comic details page. When the details page uses a list cover, the app downloads the image again from the list URL. For covers supplied by the details page, it fetches the current URL and image. The menu button shows progress and the app reports the result. A failed attempt leaves the previous cover available.

Automatic validation uses HTTP `ETag` or `Last-Modified` when supported. An unchanged response keeps the existing image. Changed image content at the same URL is also detected during validation or an explicit refresh. Source headers, signed URLs and image transformation hooks remain in effect.

Imported comics and local covers of downloaded comics retain their original files and do not automatically access the network. Online favorites and history can continue updating their online covers.
