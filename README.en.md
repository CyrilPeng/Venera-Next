<div align="center">
  <a href="README.md">简体中文</a> | <strong>English</strong> | <a href="README.de.md">Deutsch</a> | <a href="README.ja.md">日本語</a> | <a href="README.ko.md">한국어</a>

  <br>
  <img src="assets/readme_logo.png" alt="VeneraNext" width="200" />

  # VeneraNext

  ![Flutter](https://img.shields.io/badge/Flutter-3.41.4-02569B?logo=flutter&logoColor=white&style=flat-square)
  [![Release](https://img.shields.io/github/v/release/CyrilPeng/venera-next?label=Release&color=10B981&style=flat-square)](https://github.com/CyrilPeng/venera-next/releases/latest)
  ![License](https://img.shields.io/badge/License-GPL--3.0-10B981?style=flat-square)
  <br>
  [![Downloads](https://img.shields.io/github/downloads/CyrilPeng/venera-next/total?style=flat-square&color=2ea44f&logo=github)](https://tooomm.github.io/github-release-stats/?user=CyrilPeng&repo=venera-next)
  [![Afdian](https://img.shields.io/badge/Afdian-Sponsor-ff69b4?style=flat-square)](https://ifdian.net/a/cyril/plan)

  <a href="https://trendshift.io/repositories/140830?utm_source=repository-badge&amp;utm_medium=badge&amp;utm_campaign=badge-repository-140830" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/repositories/140830" alt="VeneraNext repository badge on Trendshift" width="250" height="55" /></a>
  <a href="https://trendshift.io/repositories/140830?utm_source=trendshift-badge&amp;utm_medium=badge&amp;utm_campaign=badge-trendshift-140830" target="_blank" rel="noopener noreferrer"><img src="https://trendshift.io/api/badge/trendshift/repositories/140830/daily?language=Dart" alt="VeneraNext daily Dart ranking on Trendshift" width="250" height="55" /></a>

</div>

<!-- featured-sponsors:start -->
<!-- featured-sponsors:end -->

---

<details>
<summary>Contents</summary>

- [1. Introduction](#introduction)
- [2. Highlights](#highlights)
- [3. Download and installation](#download-and-installation)
  - [3.1 Android phones and tablets](#android-phones-and-tablets)
  - [3.2 Android TV](#android-tv)
  - [3.3 Windows](#windows)
  - [3.4 HarmonyOS](#harmonyos)
  - [3.5 Linux](#linux)
  - [3.6 iOS](#ios)
  - [3.7 macOS](#macos)
- [4. Quick start](#quick-start)
- [5. Usage guide](#usage-guide)
- [6. Developing comic sources](#developing-comic-sources)
- [7. FAQ](#faq)
- [8. Developer resources](#developer-resources)
- [9. Star history](#star-history)
- [10. Statement](#statement)
- [11. Sponsors](#sponsors)
- [12. Acknowledgements](#acknowledgements)
- [13. License](#license)

</details>

<a id="introduction"></a>
## 1. Introduction

[VeneraNext](https://github.com/CyrilPeng/venera-next) continues development of [Venera](https://github.com/venera-app/venera), a Flutter comic reader for **Android, Android TV, Windows, Linux, iOS, macOS, and HarmonyOS**.

> [!WARNING]
> **`veneranext.click` has no affiliation with VeneraNext. Do not download the app from that site or any other unverified source.**
>
> The project's only official website is [cyrilpeng.github.io/Venera-Next/](https://cyrilpeng.github.io/Venera-Next/en/), hosted on GitHub Pages. Download official builds from [GitHub Releases](https://github.com/CyrilPeng/Venera-Next/releases/latest).

This fork focuses on fewer interruptions and more reading: Waterfall mode scrolls across chapters without leaving the reader, long-pressing Favorite skips the folder picker, and nighttime and E-Ink devices get their own reading adjustments. Local import, offline downloads, reading statistics, and multi-device sync make finding comics, reading them, and following ongoing series easier.

The app supports Venera-compatible JavaScript extensions, local reading, search, categories, favorites, and downloads. Login, comments, and ratings depend on the comic source.

The interface supports Simplified Chinese, Traditional Chinese, English, German, Japanese and Korean. Choose a language in **Settings → App → Language**.

**Quick links:** [Project homepage](https://cyrilpeng.github.io/Venera-Next/en/) · [Install](#download-and-installation) · [Usage](#usage-guide) · [Write a source](doc/api/comic_source.en.md) · [JavaScript API](doc/api/js.en.md) · [Changelog](CHANGELOG.md) · [Comic subtitles](#comic-subtitles)

> [!IMPORTANT]
> This project maintains the reader, extension runtime and a separate subtitle editor. It does not provide, bundle, host or recommend comic sources. Configure legal extensions yourself; content and availability depend on each extension and service.

<div align="center">
  <a href="https://github.com/CyrilPeng/Venera-Next">
    <img alt="GitHub main repository" src="https://img.shields.io/badge/GitHub-Main_repository-181717?style=for-the-badge&logo=github&logoColor=white" />
  </a>
  <a href="https://gitee.com/CyrilPeng/venera-next">
    <img alt="Gitee China mirror" src="https://img.shields.io/badge/Gitee-China_mirror-C71D23?style=for-the-badge&logo=gitee&logoColor=white" />
  </a>
</div>

---

<a id="screenshots"></a>
### 1.1 Screenshots

| Home: history, Read Later, and update tracking | Comic details |
|---|---|
| <a href="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Home.jpg"><img src="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Home.jpg" alt="VeneraNext home page with reading history, Read Later, and update tracking" width="100%" /></a> | <a href="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Details.jpg"><img src="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Details.jpg" alt="VeneraNext comic details page with reading actions, comic information, and chapters" width="100%" /></a> |

---

<a id="highlights"></a>
## 2. Highlights

<a id="track-updates-with-one-long-press"></a>
### 2.1 Track updates with one long-press

With the default settings, **long-press Favorite** on a comic's details page to add it straight to the Follow Updates folder, without opening the folder picker. The app checks for updates automatically and shows update counts and comic covers on Home. Tap a cover to open the details page, then choose Read or Continue to start reading.

A fresh install creates this folder automatically (named "追更" by default). To change the quick-favorite or update-tracking folder, see [Favorites, Read Later, and update tracking](#favorites-read-later-and-update-tracking).

<a id="reading-experience"></a>
### 2.2 Reading experience

- **Waterfall reading across chapters (non-TV default)**: finish a chapter and keep going — the next chapter loads automatically near the end, and you can scroll back to a previously loaded chapter. Progress is recorded where you actually stopped.
- **Android TV and boxes**: a separate TV package with a landscape launcher, directional remote navigation, visible focus, and single-page low-memory reading by default. It can coexist with the mobile app.
- In vertical Continuous or Waterfall mode, turn on **Split dual pages** to stack the two halves of a wide spread. The right page appears on top by default. Swap the order to start with the left page.
- **Night dimming**: dim the comic inside the reader for nighttime reading, without changing the system brightness.
- **E-Ink refresh**: Gallery mode can flash the screen at a page-turn interval to help reduce ghosting, with adjustable intervals and styles.
- **A handier details page**: Download and Read/Continue are easier to find, chapter progress and update indicators are visible at a glance, and your last chapter sort choice is remembered.

<a id="discovery-favorites-and-data"></a>
### 2.3 Discovery, favorites, and data

- **Read Later**: keep comics you plan to read in their own list, ready to find on Home.
- **Local library**: import image folders, CBZ/ZIP/7Z/CB7, PDF, and image-based EPUB and read them right away, with chapter subfolders and natural sorting; local comics can also be exported as CBZ.
- **[Local comic subtitles (experimental)](#comic-subtitles)** Read translations offline and search dialogue across chapters in either language.
- **WebDAV: sync, backup, and NAS reading**: sync settings, favorites, and reading progress across devices, back up local comics, or read NAS image folders online. Each feature is configured separately.
- **Reading statistics**: track the time you spend reading; History shows total time, comics read, and time rankings.
- **Favorites gallery and search shortcuts**: switch favorites to a cover gallery, save frequent author/tag searches as shortcuts, and browse saved images per comic.

<a id="core-venera-capabilities-retained"></a>
### 2.4 Core features

- **Extensible sources:** use JavaScript to provide search, aggregate search, exploration pages, categories, rankings, and tag translation.
- **Reading controls** support Gallery pagination, scrolling within a chapter, zoom and multi-image layouts. Use touch or a keyboard, or turn pages with the volume keys on Android.
- **Favorites and offline access:** local and network favorites, history, saved images, and a download queue; read downloaded chapters offline.
- **Source-dependent interaction:** accounts, cookies, comments and replies, likes, and ratings where implemented by the extension.
- **Multiple devices:** WebDAV app-data synchronization, import/export, and [headless commands](doc/user/headless.en.md) for scripting.

---

<a id="download-and-installation"></a>
## 3. Download and installation

**Already using VeneraNext?** Check for updates in the app to download a compatible package. After verification, confirm installation on Android or TV. The Windows installer opens after the app exits. For other formats, follow the prompts to open or save the package and complete the upgrade. If only **Open release page** is available, download the package there.

<a id="android-phones-and-tablets"></a>
### 3.1 Android phones and tablets

Download an APK from the [latest stable release](https://github.com/CyrilPeng/Venera-Next/releases/latest):

| File | Description | Recommended for |
|---|---|---|
| `VeneraNext-xxx-android.apk` | Universal build | Most Android devices |
| `VeneraNext-xxx-android-arm64-v8a.apk` | ARM64 build | Android devices that support ARM64 apps |
| `VeneraNext-xxx-android-armeabi-v7a.apk` | ARM32 build | Older 32-bit devices |
| `VeneraNext-xxx-android-x86_64.apk` | x86_64 build | x86_64 devices or emulators |

When in doubt, use the universal `VeneraNext-xxx-android.apk` package.

<a id="android-tv"></a>
### 3.2 Android TV

Download a TV APK from the [latest stable release](https://github.com/CyrilPeng/venera-next/releases/latest):

| File | Description | Recommended for |
|---|---|---|
| `VeneraNext-xxx-android-tv.apk` | Universal TV build | Most Android TVs or boxes |
| `VeneraNext-xxx-android-tv-arm64-v8a.apk` | TV ARM64 build | TVs or boxes that support ARM64 apps |
| `VeneraNext-xxx-android-tv-armeabi-v7a.apk` | TV ARM32 build | TVs or boxes with a 32-bit OS |
| `VeneraNext-xxx-android-tv-x86_64.apk` | TV x86_64 build | x86_64 devices or emulators |

When in doubt, use the universal `VeneraNext-xxx-android-tv.apk` package.

Transfer the APK to the TV and sideload it. Its launcher name is **VeneraNext TV**; it can coexist with the mobile app and keeps its data separate.

See [TV remote controls and low-memory reading](#tv-remote-controls-and-low-memory-reading) for usage and [Android TV Distribution](doc/distribution/android_tv.en.md) for installation and upgrade details.

<a id="windows"></a>
### 3.3 Windows

winget is recommended because the same package ID can be used for future upgrades:

```powershell
winget install --id CyrilPeng.VeneraNext --exact
winget upgrade --id CyrilPeng.VeneraNext --exact
```

You can also download `VeneraNext-xxx-windows-installer.exe` or the portable ZIP from the [latest stable release](https://github.com/CyrilPeng/Venera-Next/releases/latest). Portable builds are not managed by winget and must be updated manually. New winget versions may appear later than GitHub Releases because Microsoft reviews manifest updates; run `winget source update` before checking again.

See [Windows Distribution](doc/distribution/windows.en.md) for installer, portable build, and winget maintenance details.

<a id="harmonyos-beta"></a>
<a id="harmonyos"></a>
### 3.4 HarmonyOS

Download the HAP package from Assets on the [latest stable release](https://github.com/CyrilPeng/Venera-Next/releases/latest).

| File | Description | Recommended for |
|---|---|---|
| `VeneraNext-xxx-harmonyos-arm64-unsigned.hap` | Unsigned ARM64 package | HarmonyOS phones and tablets meeting API 26 requirements |

Verify the HAP against `harmonyos-manifest.json` and `harmonyos-SHA256SUMS` on the same release. For upgrades, you can also download, verify and save the unsigned HAP in the app. Sign it with your existing key before installing. See the [HarmonyOS installation guide](doc/distribution/harmonyos-reader.en.md).

<a id="linux"></a>
### 3.5 Linux

Download the package matching your distribution and architecture from the [latest stable release](https://github.com/CyrilPeng/venera-next/releases/latest):

| Distribution / format | Install or run |
|---|---|
| Debian / Ubuntu (DEB) | `sudo apt install ./venera-next_xxx_amd64.deb` (use `arm64` on ARM64) |
| Fedora and other distributions providing the required dependencies (RPM) | `sudo dnf install ./venera-next-xxx.x86_64.rpm` (use `aarch64` on ARM64) |
| Arch Linux (x86_64) | `sudo pacman -U ./venera-next-xxx-x86_64.pkg.tar.zst` |
| AppImage (x86_64 / ARM64) | Run `chmod +x VeneraNext-xxx-x86_64.AppImage`, then `./VeneraNext-xxx-x86_64.AppImage` (use the `aarch64` file on ARM64) |

Replace `xxx` with the actual version in the downloaded filename. RPM and AppImage packages are available for both x86_64 and ARM64. Use `uname -m` to check your architecture.

Linux packages are built on Ubuntu 22.04 and require glibc 2.35 or newer. The AppImage bundles GTK 3 and WebKitGTK 4.1 and requires compatible OpenGL/EGL graphics drivers. See [Linux Installation and Distribution](doc/distribution/linux.en.md) for dependencies, FUSE troubleshooting, and distribution compatibility.

<a id="ios"></a>
### 3.6 iOS

Download the IPA from the [latest stable release](https://github.com/CyrilPeng/Venera-Next/releases/latest) and sideload it with AltStore. You can also copy the [official AltStore source URL](https://raw.githubusercontent.com/CyrilPeng/Venera-Next/main/alt_store.json) and add it in AltStore.

<a id="macos"></a>
### 3.7 macOS

Download `VeneraNext-xxx.dmg` from the [latest stable release](https://github.com/CyrilPeng/Venera-Next/releases/latest).

---

<a id="quick-start"></a>
## 4. Quick start

1. **Install** the build for your platform from the [latest stable release](https://github.com/CyrilPeng/venera-next/releases/latest); on a TV, choose the separate package described under [Android TV](#android-tv).
2. **Add content** (any one of these is enough to get started): existing comic files → Local → Import; network series → install an extension in Comic Source management; a NAS folder → Settings → APP → WebDAV Comic Library.
3. **Start reading**: phones and desktops default to Waterfall reading across chapters, while TV defaults to single-page low-memory reading. When you find a series to follow, try long-pressing the Favorite button on its details page. Reading mode, split spreads, night dimming, and more can be adjusted anytime in Settings → Reading or inside the reader.

<a id="usage-guide"></a>
## 5. Usage guide

<a id="reading-modes-and-progress"></a>
### 5.1 Reading modes and progress

| Mode | Directions | Best for |
|---|---|---|
| Waterfall (non-TV default) | Top to bottom | Continuous reading across chapters; adjacent chapters load near boundaries |
| Gallery | L→R / R→L / T→B | Page-by-page reading with configurable multi-image layouts |
| Continuous | L→R / R→L / T→B | Scrolling inside the current chapter with explicit boundaries |

- **Preloading:** adjust the image preload count in Settings → Reading to prepare upcoming images and reduce waits. Loading more images also uses more data and memory. In the reader toolbar, open Settings to change preloading for the current source or turn off automatic retries. You can still retry manually or refresh.
- **Resume:** progress stores the chapter and page, and Waterfall records the chapter you are actually reading. Ascending/descending on the details page only changes the list display.
- **Separate reader settings:** enable device-specific or per-comic settings so you do not have to readjust them each time.
- Lock the reader menu from its toolbar and tap the small lock to unlock. Hold and drag the lock to snap it to any edge; portrait and landscape positions are remembered separately, and its background fades when idle. Reader settings offer quick placement. Page turns, scrolling, and zoom remain available. See [reader menu lock](doc/user/reader_menu_lock.en.md). In vertical Continuous and Waterfall, set the left and right crop for each comic, or turn cropping off to restore the full page. See [side margins and cropping](doc/user/reader_width.en.md).

| Spread before splitting | Pages stacked after splitting |
|---|---|
| <a href="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Single%20Page%20View.jpg"><img src="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Single%20Page%20View.jpg" alt="A wide page before splitting" width="100%" /></a> | <a href="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Double%20Page%20View.jpg"><img src="https://git-pictures.cyrilworkshop.dpdns.org/veneranext/Double%20Page%20View.jpg" alt="The same spread with double-page splitting enabled" width="100%" /></a> |

<a id="tv-remote-controls-and-low-memory-reading"></a>
### 5.2 TV remote controls and low-memory reading

- **Main UI:** use direction keys to move focus and Select / gamepad A to activate; Back / gamepad B returns. Remotes with a menu key can open context menus on supported controls.
- **Reading surface:** direction keys turn pages or scroll; Select opens the reader menu. While the menu is open, direction keys navigate controls without turning pages in the background. Back closes the menu first, then saves progress and exits the reader.
- **Low-memory defaults:** single-page reading, one-page preloading, a 64 MiB decoded-image cache, and an approximately 2.07-megapixel decode budget. Disable Settings → Reading → TV low-memory mode to restore previous settings and use modes such as Waterfall. This switch is device-local and excluded from backups and synchronization.
- **Usage notes:** low-memory mode leaves originals unchanged, but long strips and zoomed details may look softer. Web login, CAPTCHA, file pickers, and similar flows may need an input method or companion device.

<a id="nighttime-and-e-ink-reading"></a>
### 5.3 Nighttime and E-Ink reading

- **Night dimming:** turn it on inside the reader (reader settings or the bottom quick panel) and dim from 20% to 100%; it affects only the in-app image. Choose the app's light/dark/system theme in Settings → Appearance.
- **E-Ink:** enable E-Ink refresh in Gallery mode and choose a flash every 1–10 page turns, a duration of 100–1500 ms, and a black, white, or white-then-black style. Continuous and Waterfall do not trigger it.

<a id="favorites-read-later-and-update-tracking"></a>
### 5.4 Favorites, Read Later, and update tracking

To select comics, use the toolbar on wide screens or the More menu on narrow screens. You can also sort subfolders. Select All, Invert Selection, and Deselect appear in the toolbar when space permits. Press Escape on desktop to exit selection or search. The comic-detail favorite panel uses the full available height and keeps New Folder on the right of its fixed toolbar. See [favorite folders and bulk actions](doc/user/favorite_folders.en.md).

- **Favorites:** tap Favorite on the details page to open the panel and pick a local folder or the source account (extension-dependent). The favorites page supports list and cover-gallery layouts (auto or 2–6 columns).
- **Quick Favorite:** long-press Favorite on the details page to add the comic directly to the selected local folder, which defaults to the Follow Updates folder. Change the target in Settings → Local Favorites → Quick Favorite.
- **Update tracking settings:** open Follow Updates from Home to choose which folder to track, or select Check Now to refresh manually.
- **Read Later:** add or remove a title from comic details or the local-comic menu and open the full list from Home; opening a comic does not remove it.
- **Reading statistics:** History shows total reading time, comics read, and time rankings; history can be cleaned by retention period.
- **History gallery:** switch between a list and a cover gallery with its own column count. Select multiple comics to add them to a local favorites folder.
- **Search shortcuts:** save frequent author/tag searches as shortcuts and reuse them from the search page.

<a id="local-comics-and-offline-downloads"></a>
### 5.5 Local comics and offline downloads

| Content | Import and reading behavior |
|---|---|
| Image folders | Single or batch imports, including chapter subfolders; optional covers and natural filename ordering |
| CBZ / ZIP / 7Z / CB7 | Extract into the local library, including archives with a top-level folder and chapter subfolders |
| PDF | Sequential multi-file import with progress and cancellation; render pages to local JPEGs and use the first page as the cover |
| Image-based EPUB | Import comic images in the EPUB's reading order, keeping title, author, cover, and chapter navigation where available |
| Source downloads | Store downloaded chapters in the local library for offline reading, later export, and archival |

CBZ export, scanning to recover downloads, chapter deletion, and storage migration are available. PDF/EPUB imports consume additional storage; text-only EPUB, directly drawn SVG pages, encrypted PDF, and MOBI/AZW/AZW3 are not supported. See [local import, CBZ, and WebDAV library rules](doc/user/import_comic.en.md) for folder examples, archive compatibility, and metadata templates.

<a id="comic-subtitles"></a>
#### Local comic subtitles (experimental)

Enable **Settings → Reading → External comic subtitles (experimental)**. Open an imported comic, then choose **Chapter subtitles** in the toolbar to load ACBF subtitles. Show translations on the page or tap markers to read dialogue. Search covers chapters of this book for which you have loaded subtitles.

To try *Mountain Path*, import the CBZ, select **Chapter subtitles → Manage subtitles → Load archived subtitles**, check the matches and save. Select English and search for “Mountain foot” or “山の下” to find the same line.

[Download the three-page sample](https://raw.githubusercontent.com/CyrilPeng/Venera-Next/main/spec/comic-subtitles/fixtures/mountain-path-0.1.cbz) · [Load and export subtitles](doc/user/comic_subtitles.en.md) · [Windows subtitle editor](tool/comic_subtitles/README.md#english-quick-start)

**Creating subtitles:** The separate Windows editor runs OCR and proofreading locally and can use a translation service you configure. It requires Python 3.11 with Tk and additional dependencies. Neither the installer nor the portable reader includes the editor. Reading existing subtitles needs no extra tools; the reader does not run OCR or translate pages.

<a id="network-comic-extensions"></a>
### 5.6 Network comic extensions

User-installed JavaScript extensions provide network content. Search, exploration, categories, accounts, favorites, and comment capabilities vary by extension. A source may mark a single image or GIF in a comment as a spoiler. The image loads only when you reveal it.

Add a compatible script link or file in Comic Source management. To write an extension, start with [Developing comic sources](#developing-comic-sources).

<a id="webdav-data-sync-archives-and-online-library"></a>
### 5.7 WebDAV data sync, archives, and online library

These are configured separately:

| Capability | Entry in Settings → APP | Purpose |
|---|---|---|
| App-data synchronization | Data Sync | Synchronize settings, favorites, history, cookies, and source files; local comic images are excluded |
| Comic archives | Comic Archive Backup | Upload local comics as CBZ archives or download archives into the local library |
| Online library | WebDAV Comic Library | Load remote image folders on demand and cache directory information and images |

The online library accepts image folders, chapter subfolders, and extracted CBZ exports from VeneraNext. A `metadata.json` file can add title, author, tags, and chapter information. The shelf shows cached comics first, then checks for new or changed content on the server. You can sync manually or set an automatic update interval.

Remote CBZ/ZIP/7Z/CB7 archives must be extracted on the server or restored locally before reading. See [folder and metadata rules](doc/user/import_comic.en.md#webdav-online-library).

<a id="keyword-blocking"></a>
### 5.8 Keyword blocking

Manage comic and comment keywords separately in **Settings → Explore**. Choose **Contains text**, **Whole word**, or **Exact tag**, and set case sensitivity for each rule. Try sample text before saving, or click a comic list's hidden count to view reasons and edit a rule. Choose **Whole word** for short abbreviations such as `BL` to avoid matching `black`.

See [keyword blocking and match reasons](doc/user/keyword_blocking.en.md) for examples and backup compatibility.

<a id="developing-comic-sources"></a>
## 6. Developing comic sources

**Start here when writing a third-party extension:**

| Document | Contents |
|---|---|
| [Comic Source Guide](doc/api/comic_source.en.md) | Minimal example, search/details/chapter contracts, image requests, and optional capabilities |
| [Minimal source template](doc/examples/minimal_source.js) | Copyable JS file demonstrating the full loading flow with a fictional API |
| [JavaScript API](doc/api/js.en.md) | Network, HTML parsing, source storage, UI, image processing, and runtime limits |
| [Local Source Debugging](doc/development/source_debugging.en.md) | Import, edit, JS Evaluator, and logs |

Chinese editions: [漫画源编写指南](doc/api/comic_source.zh.md) · [JavaScript API](doc/api/js.zh.md) · [本地调试](doc/development/source_debugging.zh.md).

The extension API is compatible with Venera. The reader handles Waterfall mode, split spreads, and night dimming. For all reading modes, extensions supply stable comic and chapter IDs, correctly ordered chapters and images, and valid update dates.

<a id="faq"></a>
## 7. FAQ

<a id="does-veneranext-include-comic-sources"></a>
### 7.1 Does VeneraNext include comic sources?

No source or recommended catalog is bundled. Import local comics or configure a legal compatible extension or WebDAV library.

<a id="why-are-search-results-or-images-missing"></a>
### 7.2 Why are search results or images missing?

Check the comic source extension, login status (cookies), service availability, and network first. Contact the relevant extension maintainer for site and content issues. Reader or extension-runtime problems reproducible independently of a particular site can be reported under the [contribution guidelines](CONTRIBUTING.en.md).

<a id="how-often-are-updates-checked-and-why-are-some-updates-not-flagged"></a>
### 7.3 How often are updates checked, and why are some updates not flagged?

- **Automatic checks:** while the app is running, checks run every 10 minutes and skip comics successfully checked within the past 24 hours. Select Check Now on the Follow Updates page to refresh immediately.
- **Update detection:** a comic is flagged when the extension returns a changed, valid update time. A new chapter without a changed update time may not be flagged.
- **Update indicators:** Settings → Explore → Show update status on comic tile controls indicators on comic thumbnails, not update checking or the count on the Home card.

<a id="how-do-i-shrink-strip-comics-on-a-tablet"></a>
### 7.4 How do I shrink strip comics on a tablet?

Select vertical continuous or waterfall reading in reader settings, then adjust **Shrink strip comics (margin per side)**. At 20% per side, image width becomes 60% of its original size, with proportional height and the same reading progress. See [strip comic size and side margins](doc/user/reader_width.en.md).

<a id="how-do-i-update-on-windows"></a>
### 7.5 How do I update on Windows?

Run `winget upgrade --id CyrilPeng.VeneraNext --exact`. Public-source availability may lag behind GitHub Release; try `winget source update` first. Portable installations require downloading and applying an update manually.

<a id="developer-resources"></a>
## 8. Developer resources

- [Build and Development](doc/development/build.en.md): Flutter/Rust, locked dependencies, tests, and releases.
- [HarmonyOS Builds and Releases](doc/development/harmonyos_releases.en.md) covers the build environment, HAP verification, and release process.
- [Contributing](CONTRIBUTING.en.md) · [Dependency Governance](doc/development/dependencies.en.md).
- [Windows Distribution](doc/distribution/windows.en.md) · [Headless Mode](doc/user/headless.en.md).
- [Security Policy](SECURITY.md) · [Code of Conduct](CODE_OF_CONDUCT.md) · [Documentation Index](doc/README.en.md).

---

<a id="star-history"></a>
## 9. Star history

<a href="https://www.star-history.com/?repos=CyrilPeng%2Fvenera-next&type=date&legend=top-left">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=CyrilPeng/venera-next&type=date&theme=dark&legend=top-left&sealed_token=2JdfPV5RItrAVJNxNXhSHVr6mVbj9H_y_YMHJio2smj8uoRHGQKgrtY9k0PmbxUf6q0P-dR90ZWZSKlDDaygMd90LT7F0xI-2Bbtiq5muew1iXUSEFJzfouyqu70BiWT-hUeD9BKbFsdVr1knEJDWBqAArkJYIJcJCOYLZ5rUdpFdQ2aBIhT8wTQnOED" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=CyrilPeng/venera-next&type=date&legend=top-left&sealed_token=2JdfPV5RItrAVJNxNXhSHVr6mVbj9H_y_YMHJio2smj8uoRHGQKgrtY9k0PmbxUf6q0P-dR90ZWZSKlDDaygMd90LT7F0xI-2Bbtiq5muew1iXUSEFJzfouyqu70BiWT-hUeD9BKbFsdVr1knEJDWBqAArkJYIJcJCOYLZ5rUdpFdQ2aBIhT8wTQnOED" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=CyrilPeng/venera-next&type=date&legend=top-left&sealed_token=2JdfPV5RItrAVJNxNXhSHVr6mVbj9H_y_YMHJio2smj8uoRHGQKgrtY9k0PmbxUf6q0P-dR90ZWZSKlDDaygMd90LT7F0xI-2Bbtiq5muew1iXUSEFJzfouyqu70BiWT-hUeD9BKbFsdVr1knEJDWBqAArkJYIJcJCOYLZ5rUdpFdQ2aBIhT8wTQnOED" />
 </picture>
</a>

---

<a id="statement"></a>
## 10. Statement

This project maintains VeneraNext, its extension runtime and a separate subtitle editor. It **does not provide, bundle, host or recommend comic sources or manage source-site content**.

Network reading uses extensions compatible with the JavaScript API. Users are responsible for configuring legal extensions. Search results, chapter loading, image availability, and content copyright depend on the corresponding source site and extension implementation.

**Do not submit issues about comic sources, source-site content, specific title availability, or copyright. Such reports will be closed.**

---

<a id="sponsors"></a>
## 11. Sponsors

[![Sponsor VeneraNext on Ko-fi](https://img.shields.io/badge/Ko--fi-Sponsor-FF5E5B?style=for-the-badge&logo=kofi&logoColor=white)](https://ko-fi.com/cyrilpeng)
[![Sponsor VeneraNext on Afdian](https://img.shields.io/badge/Afdian-Sponsor-ff69b4?style=for-the-badge)](https://ifdian.net/a/cyril)

VeneraNext is free and open source, and voluntary donations support ongoing maintenance.

[Individual and collective thanks](https://cyrilpeng.github.io/Venera-Next/en/sponsors/) · [Acknowledgement policy](SPONSORS.md) (in Chinese)

---

<a id="acknowledgements"></a>
## 12. Acknowledgements

Thank you to everyone who contributes code, translates the app, tests builds, shares feedback or sponsors the project.

| Project or organization | Contribution |
|---|---|
| [Venera](https://github.com/venera-app/venera) | The foundation for the reader and comic source extensions |
| [EhTagTranslation](https://github.com/EhTagTranslation/Database) | Chinese tag translations |
| [SignPath Foundation](https://signpath.org/) | Free Windows code signing certificates for open source projects |
| [LINUX DO](https://linux.do/) | Community discussions and user feedback |

<a id="license"></a>
## 13. License

This project is licensed under GPL-3.0.
