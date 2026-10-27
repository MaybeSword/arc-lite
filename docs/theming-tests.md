# Theming tests

Palette extraction, contrast and theme resolution are covered by two test targets:

- `ArcLitePaletteTests` (15 tests): `PaletteExtractor` and `Contrast` in the `ArcLitePalette` module.
- `ArcLiteTests/ThemeResolverTests` (7 tests): priority rules and text contrast in `ThemeResolver`.

The synthetic wallpapers live in `Tests/PaletteTestSupport` and are drawn with `CGContext` at 256x256.

## Results per wallpaper

Default config with `theme = wallpaper`, 3 accents, `min-text-contrast = 4.5`.
Background is the approximated sidebar color (material base plus tint at 0.22). Text ratio is foreground vs that background.
Produced by `testSyntheticWallpaperResults` (lines prefixed `THEMEROW` in `swift test` output).

| Image | Dominant | Accents | Luminance | Mode | Background | Text | Text ratio |
|---|---|---|---|---|---|---|---|
| very dark | #0C0E13 | #725499 #99545D #997D54 | 0.004 | dark | #232326 | #FFFFFF | 15.62 |
| very bright | #F7F5F1 | #C6F788 #88F7E9 #88B4F7 | 0.912 | light | #EFEFF0 | #141414 | 15.97 |
| low contrast grey | #7D7D7D | #7B9954 #549991 #547099 | 0.205 | light | #D6D6D8 | #141414 | 12.67 |
| mostly one color | #1E5AA8 | #F28C28 #C7F228 #35F228 | 0.128 | dark | #27344B | #FFFFFF | 12.46 |
| black and white | #000000 | #998654 #54995F #547099 | 0.500 | light | #C2C2C5 | #141414 | 10.37 |
| gradient | #3D4E76 | #C86C66 #985C6D #FC7D5F | 0.134 | dark | #2D313E | #FFFFFF | 12.90 |
| multi-color stripes | #43A047 | #1E88E5 #FB8C00 #8E24AA | 0.294 | light | #CCDDCF | #141414 | 12.93 |
| noisy photo-like | #406F32 | #77A6DB #F7D778 #53855D | 0.233 | light | #CCD3CC | #141414 | 12.06 |

Images with no saturated colors (very dark, very bright, grey, black and white) get accents derived by rotating the hue.
Black and white is exactly half white, so the dominant color is a tie; black wins the tie-break.

## What is asserted

- Dominant color is within a small OKLab distance of an expected region color (any point along the gradient).
- Exactly n accents for n in 0...4 (negative n gives 0).
- Accents are at least 0.08 apart in OKLab from each other and from the dominant color.
- Stripe accents are real stripe colors; the minority orange in "mostly one color" is found.
- Light or dark classification matches the table above.
- Solid images give the exact color and luminance.
- `Contrast.ensure` property test: 20,000 random backgrounds, colors and targets in 1...21. The target is always met when black or white could meet it; otherwise the best extreme is returned. Ratio 21 is reached only on pure black or white.
- Every background allows at least about 4.58:1, so WCAG AA (4.5) is always reachable.
- ThemeResolver: config key > theme file > wallpaper > system for accent-color, window-tint-color, foreground-color and light/dark mode. A Space's `#color` beats every accent. Foreground reaches min-text-contrast (and accents reach min(min-text-contrast, 3)) over 2,000 random wallpapers, tints, glass opacities and targets.
- Timing: extraction of a 256px noisy image averages about 3 ms in debug and 0.1 ms in release. The test fails above 20 ms (the budget is 50 ms).

## Dark threshold

ThemeResolver used `luminance < 0.18`. That is right: 0.179 is where white and black text have equal WCAG contrast
(sqrt(1.05 * 0.05) - 0.05). It is now `Palette.darkLuminanceThreshold`, derived from that formula, and a test checks it.

## Bugs fixed

- `Contrast.ensure` moved toward white whenever the background luminance was 0.5 or less. Between 0.18 and 0.5
  white tops out below 4.5:1 (about 3:1 at 0.3), so text failed min-text-contrast. It now picks the direction that
  reaches the target with the least change, using a binary search, and keeps alpha.
- Accent distinctness compared raw hue and brightness. Greys have hue 0, so they collided with reds. It now uses OKLab distance.
- Dominant color was the single fullest 4-bit bucket, so noise split a region across many buckets. It now uses the
  bucket with the most pixels in its 3x3x3 neighbourhood and averages that neighbourhood.
- Hue-rotation fallback could produce accents close to already picked ones. It now skips collisions.
- Luminance used the 0.03928 sRGB cutoff and allocated an NSColor per pixel. It now uses 0.04045 and a lookup table.
