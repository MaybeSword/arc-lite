# Theming tests

Palette extraction, contrast and theme resolution are covered by two test targets:

- `ArcLitePaletteTests` (15 tests): `PaletteExtractor` and `Contrast` in the `ArcLitePalette` module.
- `ArcLiteTests/ThemeResolverTests` (7 tests): priority rules and text contrast in `ThemeResolver`.
- `ArcLiteTests/WallpaperWatcherTests` (8 tests) and the opt-in `RealWallpaperTests` (see below).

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

## Real wallpapers

`ArcLiteTests/RealWallpaperTests` runs the extractor and `ThemeResolver` on pictures from
`/System/Library/Desktop Pictures` (read only) and on the current desktop picture. It is opt in:

```
REAL_WALLPAPERS=1 swift test --filter RealWallpaperTests
```

Rows are printed with the prefix `REALROW`. Images are loaded with `WallpaperWatcher.loadImage`, the same path the app uses:
HEIC and PNG through ImageIO, `.madesktop` through its `thumbnailPath`, the Aerial `.mov` through a Quick Look frame.
Default config, `theme = wallpaper`, 3 accents, `min-text-contrast = 4.5`. Each opacity cell is
background, foreground ratio / secondary text ratio, for `window-glass-opacity` 1.0 and 0.6. Results from 2026-10-26 (macOS 26):

| Image | Dominant | Accents | Luminance | Mode | Opacity 1.0 | Opacity 0.6 |
|---|---|---|---|---|---|---|
| Sonoma.heic | #88B827 | #015B24 #7788FF #A5D828 | 0.327 | light | #D8E2CA 13.66 / 4.50 | #BAD191 11.03 / 4.50 |
| iMac Blue.heic | #88B2ED | #6896DA #557BC9 #B7D2F9 | 0.411 | light | #D8E1EF 13.90 / 4.50 | #BACEEE 11.53 / 4.50 |
| iMac Silver.heic | #C5C9DA | #969BB8 #6B76A3 #9565B8 | 0.499 | light | #E5E5EB 14.66 / 4.50 | #D8DAE4 13.21 / 4.50 |
| Mac Pink.heic | #EFA8DB | #FB78D9 #FAC9E8 #EC06A7 | 0.448 | light | #EEDEEB 14.26 / 4.50 | #EEC9E5 12.35 / 4.50 |
| Mac Yellow.heic | #DBDA0F | #67BA02 #E9EB97 #76E3D6 | 0.632 | light | #E9E9C8 14.78 / 4.50 | #E4E28A 13.60 / 4.50 |
| Radial Sky Blue.heic | #021C27 | #023549 #357998 #19546A | 0.122 | dark | #20262A 15.28 / 8.16 | #132229 16.29 / 8.58 |
| The Beach.madesktop | #120B14 | #4B37E6 #9665A6 #D77C8B | 0.147 | dark | #242327 15.64 / 8.31 | #1D1A1F 17.20 / 8.97 |
| Big Sur.madesktop | #162028 | #093648 #46362A #295679 | 0.065 | dark | #25272B 14.97 / 8.02 | #1F242A 15.57 / 8.28 |
| Catalina Evening.madesktop | #171A19 | #473928 #674B2A #896436 | 0.145 | dark | #252627 15.21 / 8.13 | #202122 16.16 / 8.54 |
| Chroma Red.madesktop | #120910 | #680036 #460A0A #872939 | 0.171 | dark | #242226 15.71 / 8.34 | #1D191D 17.37 / 9.04 |
| Pro Black.madesktop | #0D0E0F | #5E5499 #905499 #996954 | 0.015 | dark | #232326 15.63 / 8.31 | #1B1B1D 17.18 / 8.96 |
| Solid Colors/Black.png | #000000 | #998654 #54995F #547099 | 0.000 | dark | #1F1F22 16.36 / 8.62 | #111112 18.87 / 9.63 |
| Solid Colors/Silver.png | #E3E4E5 | #957EE5 #DF7EE5 #E57EA1 | 0.775 | light | #EBEBED 15.44 / 4.50 | #E8E8EA 15.03 / 4.50 |
| Solid Colors/Yellow.png | #FDB813 | #9AFD13 #13FDDD #1374FD | 0.552 | light | #F1E1C8 14.32 / 4.50 | #F6D18B 12.57 / 4.50 |
| Solid Colors/Teal.png | #007973 | #003299 #3C0099 #990088 | 0.149 | dark | #233D3D 11.69 / 6.53 | #185654 8.39 / 4.93 |
| Tahoe Day.mov (Aerial) | #4391C5 | #267D98 #65A399 #68AAD3 | 0.227 | light | #CCDAE7 12.88 / 4.50 | #9ABED9 9.37 / 4.50 |
| current wallpaper (a folder) | #433C53 | #585A77 #697496 #E68C85 | 0.088 | dark | #2F2D35 13.56 / 7.40 | #373342 12.24 / 6.79 |

The foreground passes everywhere (lowest 8.39). Before the fix below, secondary text failed 4.5 on every light
wallpaper (3.61 to 4.26). `.madesktop` files point to downloadable assets; only the installed thumbnail is read.

## WallpaperWatcher edge cases

`ArcLiteTests/WallpaperWatcherTests`:

- Missing file: no image, logged once, not retried until the path or modification date changes.
- Directory (System Settings "rotate through folder" reports the folder): the first image inside by natural name order.
  Which picture is on screen is not public. An empty folder gives no image.
- `.madesktop`: the image at its `thumbnailPath`; none if that file is missing.
- Aerial `.mov`: a Quick Look frame.
- A file with no thumbnail (unknown format): no image.
- Twenty checks of the same file load it once. The watcher is released with its timer running (timer and
  observers are removed in `deinit`).

## Bugs fixed (real-image review)

- Secondary text targeted `max(3, min-text-contrast * 0.7)`, about 3.15, so it failed 4.5 on light wallpapers.
  It now targets `min-text-contrast`. Tests check secondary text in the random sweep and on every wallpaper.
- Quick Look was asked for `.all` representations, so a missing file, a folder or a `.madesktop` file returned
  a generic file icon and the theme came from that icon. The current desktop picture on the test Mac is a folder,
  so this was the live case. Only real thumbnails are used now, folders and `.madesktop` are resolved to an image first.
- Observer tokens were discarded and the timer was never invalidated on release. Both are cleaned up in `deinit`.
