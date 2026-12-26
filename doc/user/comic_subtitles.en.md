# Local comic subtitles (experimental)

[简体中文](comic_subtitles.zh.md) · [Import a comic](import_comic.en.md)

Read translations over the artwork, or show only markers and select one to read the dialogue. The reader uses existing subtitles offline. It does not edit images, run OCR or translate pages. This feature is off by default and works only with comics imported into your local library.

## Try the three-page sample

1. Download [Mountain Path](../../spec/comic-subtitles/fixtures/mountain-path-0.1.cbz) using **Download raw file** on GitHub. Import the CBZ into your local library.
2. Turn on **Settings → Reading → External comic subtitles (experimental)**. You can also do this from the reading settings of a local comic.
3. Open the sample. In the reader toolbar, select **Chapter subtitles → Manage subtitles → Load archived subtitles**. Check the page matches and select **Save**. Importing a CBZ alone does not activate its subtitles.
4. Choose Chinese in **Chapter subtitles**. Search for **山の下** and **脚下** to find the same dialogue on page one. **日出** takes you near the bottom of page three. Switch to English and search for **Mountain foot**. Search covers the chapters of this book for which you have saved subtitles.

## Load your own subtitles

- **Single-chapter CBZ:** Place `book.acbf` and its matching `book.pages.json` alongside the original images at the archive root. Import the CBZ and load its subtitles as above.
- **Separate files:** Open the matching chapter, then choose **Manage subtitles → Select ACBF**. If you also have the corresponding `book.pages.json`, choose **Add page manifest**.
- **Missing or duplicate pages:** Use **Choose original page** if the images repeat or page checksums are unavailable. If you see **Page not found**, check the chapter and whether the images have been recompressed or replaced. Unmatched pages will not show subtitles.

Turn off **Show subtitles** to hide them temporarily. **Detach subtitles** removes the association with this chapter. Neither action edits your images or original subtitle files.

## Share a chapter or change devices

Chapter associations are stored in your local library and are not included in WebDAV app data sync. Keep the source files before removing a book. A regular CBZ export does not include the subtitles. With a page manifest and every subtitle page matched, select **Manage subtitles → Export chapter with subtitles**. Import the resulting CBZ on the other device, then load and save its subtitles there.

## Create subtitles

The [desktop authoring tool](../../tool/comic_subtitles/README.md) (instructions in Chinese) is installed separately. It uses PP-OCRv6 locally. Translation is optional and requires an external service that you configure. You can preview the text and context before sending them. The tool does not send images to the translation service. Export your reviewed work as separate files or a single-chapter CBZ. See the [examples and experimental format](../../spec/comic-subtitles/README.md) for details.
