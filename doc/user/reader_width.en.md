# Shrinking strip comics with side margins

中文：[条漫左右边距](reader_width.zh.md)

If strip comics look too large on a tablet, increase their side margins to shrink the images. In Settings → Reader or the reader's settings panel, select Continuous (Top to Bottom) or Waterfall (Top to Bottom) and adjust **Shrink strip comics (margin per side)**. The setting also appears when automatic reader mode preferences include either vertical flow mode. Earlier versions call it **Side margins (each side)**.

Each side supports 0%–30%, with a default of 0%. At 20%, each side takes 20% of the original content width, leaving centered images at 60% width with proportional height. This setting applies only to vertical continuous and waterfall reading.

| Margin per side | Image width |
|---|---|
| 0% | 100% of the original |
| 10% | 80% of the original |
| 20% | 60% of the original |
| 30% | 40% of the original |

If **Limit image width** is enabled, that limit is applied first, then the side margins. Percentages therefore refer to the limited content width, which may be narrower than the screen.

Both margins and the width limit follow comic-specific, device-specific, then global settings in priority order. Adjusting margins during reading updates the layout immediately. Set the value back to 0% to remove the extra margins; the existing width limit still applies.

The current chapter and page are retained. Pinch zoom remains available for temporarily viewing details; use side margins for a persistent smaller strip layout.

In Continuous or Waterfall reading, right-clicking the blank side margins of a visible image row can also save or copy that original image. When several images are visible, selection follows the row under the pointer and retains the image's actual chapter. Chapter dividers and areas outside the reader do not select an image.

## Crop white side borders

In vertical Continuous or Waterfall mode, open **Crop white side borders** in the reader settings and choose **Off**, **Auto**, or **Manual** for the current comic. The crop switch in the app settings sets the default for automatic cropping. A comic's own choice takes priority.

In **Manual**, drag either edge on the original page preview or adjust its slider. Use the page arrows to check nearby images in the current chapter, then save the crop for this comic. Each page uses the saved percentages of its original width, up to 45% per side. **Restore full page** resets both edges. **Off** also displays the full page.

**Auto** displays each image first, then checks whole near-white columns in the background and leaves a buffer at the crop edge. Edge text, faint artwork, JPEG artifacts, and scan marks can limit the crop. Tiny margins and margins wider than a quarter of the original width on either side stay visible. Blank pages, animated images, and images above the detection memory limit retain the full display.

**Split dual pages** uses the spread's original midpoint and displays both halves at the same scale. The right page goes first by default. The reading settings can swap the order. Cropping works with side margins and the width limit. Downloads, saved images, and exports use the full original.
